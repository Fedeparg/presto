import Foundation
import MusicAPI
import Store
import Synchronization
import Testing
@testable import LibrarySync

/// Biblioteca de mentira en el servidor, con las mismas reglas que se han medido en la API: máximo
/// 100 por página, total en `meta`, orden por fecha solo en álbumes y canciones, carátula de
/// playlist distinta en cada petición y relaciones solo si se piden. Todos los datos son inventados.
final class FakeAppleMusic: LibraryTransport {
    struct Song: Sendable, Equatable {
        var id: String
        var title: String
        var artist: String
        var album: String
        var albumID: String
        var artistIDs: [String]
        var track = 1
        var isVideo = false
    }

    struct Album: Sendable { var id: String, title: String, artist: String, added = 0 }
    struct Artist: Sendable { var id: String, name: String }
    struct Playlist: Sendable { var id: String, name: String, modified: String, tracks: [Song] }
    enum Node: Sendable { case playlist(String), folder(String, String) }

    struct Content: Sendable {
        /// Lo más reciente, primero.
        var songs: [Song] = []
        var albums: [Album] = []
        var artists: [Artist] = []
        var playlists: [Playlist] = []
        /// Contenido de cada carpeta. Si falta la raíz, son todas las playlists.
        var folders: [String: [Node]] = [:]
        /// Se suma al total de canciones que dice el servidor.
        var songTotalError = 0

        mutating func edit(playlist id: String, modified: String? = nil, _ change: (inout Playlist) -> Void) {
            let index = playlists.firstIndex { $0.id == id }!
            change(&playlists[index])
            if let modified { playlists[index].modified = modified }
        }
    }

    private struct State {
        var content: Content
        var requests: [String] = []
        var active = 0
        var maximumActive = 0
        var intercept: (@Sendable (_ request: String, _ index: Int) async throws -> Data?)?
    }

    private let state: Mutex<State>
    private let delay: Duration?

    init(_ content: Content = Content(), delay: Duration? = nil) {
        state = Mutex(State(content: content))
        self.delay = delay
    }

    var content: Content { state.withLock { $0.content } }
    func change(_ body: (inout Content) -> Void) { state.withLock { body(&$0.content) } }

    /// Peticiones recibidas desde la última vez que se preguntó.
    func takeRequests() -> [String] { state.withLock { state in defer { state.requests = [] }; return state.requests } }
    var requestCount: Int { state.withLock { $0.requests.count } }
    var maximumActive: Int { state.withLock { $0.maximumActive } }

    /// Se llama antes de contestar, con la petición y cuántas hubo antes. Puede lanzar un error,
    /// cambiar el contenido o dar otra respuesta.
    func intercept(_ body: (@Sendable (_ request: String, _ index: Int) async throws -> Data?)?) { state.withLock { $0.intercept = body } }

    func data<Response>(for request: APIRequest<Response>) async throws -> Data {
        // Un `cacheKey` codifica los corchetes: se comparan las peticiones ya legibles.
        let name = request.cacheKey.removingPercentEncoding!
        let (index, intercept) = state.withLock { state in
            defer { state.requests.append(name) }
            state.active += 1
            state.maximumActive = max(state.maximumActive, state.active)
            return (state.requests.count, state.intercept)
        }
        defer { state.withLock { $0.active -= 1 } }
        if let delay { try await Task.sleep(for: delay) }
        if let data = try await intercept?(name, index) { return data }
        try Task.checkCancellation()
        return try reply(path: request.path) { request[$0] }
    }

    // MARK: Respuestas

    private static let library = "/v1/me/library/"

    private func reply(path: String, _ parameter: (String) -> String?) throws -> Data {
        let content = content
        let limit = parameter("limit").flatMap(Int.init) ?? 25, offset = parameter("offset").flatMap(Int.init) ?? 0
        let sort = parameter("sort"), include = Set((parameter("include") ?? "").split(separator: ",").map(String.init))
        guard limit <= 100 else { throw MusicAPIError.http(status: 400, detail: nil) }

        func page(_ items: [some Any], total: Int? = nil, _ json: (Int) -> [String: Any]) throws -> Data {
            let range = min(offset, items.count)..<min(offset + limit, items.count)
            var page: [String: Any] = ["data": range.map(json), "meta": ["total": total ?? items.count]]
            if range.upperBound < items.count { page["next"] = "\(path)?offset=\(range.upperBound)" }
            return try JSONSerialization.data(withJSONObject: page)
        }

        let parts = path.dropFirst(Self.library.count).split(separator: "/").map(String.init)
        switch (parts.first, parts.count) {
        case ("songs", 1):
            guard sort == "-dateAdded" else { throw MusicAPIError.http(status: 400, detail: nil) }
            return try page(content.songs, total: content.songs.count + content.songTotalError) { Self.json(content.songs[$0], include: include) }
        case ("albums", 1):
            guard sort == "-dateAdded" else { throw MusicAPIError.http(status: 400, detail: nil) }
            return try page(content.albums) { Self.json(content.albums[$0], includeCatalog: include.contains("catalog")) }
        case ("artists", 1):
            guard sort == nil || sort == "name" else { throw MusicAPIError.http(status: 400, detail: nil) }
            return try page(content.artists) { Self.json(content.artists[$0], includeCatalog: include.contains("catalog")) }
        case ("playlists", 1):
            let isLight = parameter("fields[library-playlists]") != nil
            return try page(content.playlists) { Self.json(content.playlists[$0], isLight: isLight) }
        case ("playlists", 2):
            guard let playlist = content.playlists.first(where: { $0.id == parts[1] }) else { throw MusicAPIError.http(status: 404, detail: nil) }
            var json = Self.json(playlist, isLight: false)
            if include.contains("tracks") {
                var tracks: [String: Any] = ["data": playlist.tracks.prefix(100).map { Self.json($0, include: []) }, "meta": ["total": playlist.tracks.count]]
                if playlist.tracks.count > 100 { tracks["next"] = "\(path)/tracks?offset=100" }
                json["relationships"] = ["tracks": tracks]
            }
            return try JSONSerialization.data(withJSONObject: ["data": [json]])
        case ("playlists", 3):
            guard let playlist = content.playlists.first(where: { $0.id == parts[1] }), !playlist.tracks.isEmpty else { throw MusicAPIError.http(status: 404, detail: nil) }
            return try page(playlist.tracks) { Self.json(playlist.tracks[$0], include: []) }
        case ("playlist-folders", 3):
            let isRoot = parts[1] == "p.playlistsroot"
            guard let nodes = content.folders[parts[1]] ?? (isRoot ? content.playlists.map { .playlist($0.id) } : nil) else { throw MusicAPIError.http(status: 404, detail: nil) }
            return try page(nodes) { index in
                switch nodes[index] {
                case .playlist(let id): Self.json(content.playlists.first { $0.id == id }!, isLight: false)
                case .folder(let id, let name): ["id": id, "type": "library-playlist-folders", "attributes": ["name": name]]
                }
            }
        default:
            throw MusicAPIError.http(status: 404, detail: nil)
        }
    }

    private static func artwork(_ name: String, color: String? = nil) -> [String: Any] {
        var artwork: [String: Any] = ["url": "https://example.com/image/thumb/Music125/v4/ab/cd/ef/00000000-0000-0000-0000-\(name)/00000000000000.rgb.jpg/{w}x{h}bb.jpg", "width": 1200, "height": 1200]
        artwork["bgColor"] = color
        return artwork
    }

    private static func json(_ song: Song, include: Set<String>) -> [String: Any] {
        let number = catalogID(song.id)
        var json: [String: Any] = ["id": song.id, "type": song.isVideo ? "library-music-videos" : "library-songs", "attributes": [
            "name": song.title, "artistName": song.artist, "albumName": song.album, "artwork": artwork(song.albumID), "discNumber": 1, "trackNumber": song.track,
            "durationInMillis": 200_000 + song.track, "genreNames": ["Música", "Pop"], "hasLyrics": true, "releaseDate": "2020-01-01",
            "playParams": ["id": song.id, "kind": song.isVideo ? "musicVideo" : "song", "isLibrary": true, "catalogId": number, "reporting": true, "reportingId": number],
        ] as [String: Any]]
        var relationships: [String: Any] = [:]
        if include.contains("albums") { relationships["albums"] = ["data": [["id": song.albumID, "type": "library-albums", "attributes": ["name": song.album]]]] }
        if include.contains("artists") { relationships["artists"] = ["data": song.artistIDs.map { ["id": $0, "type": "library-artists", "attributes": ["name": song.artist]] as [String: Any] }] }
        if !relationships.isEmpty { json["relationships"] = relationships }
        return json
    }

    private static func json(_ album: Album, includeCatalog: Bool) -> [String: Any] {
        var json: [String: Any] = ["id": album.id, "type": "library-albums", "attributes": [
            "name": album.title, "artistName": album.artist, "artwork": artwork(album.id), "genreNames": ["Pop", "Música"], "trackCount": 12, "releaseDate": "2020-01-01",
            "dateAdded": Date(timeIntervalSince1970: 1_700_000_000 + Double(album.added)).formatted(.iso8601), "playParams": ["id": album.id, "kind": "album", "isLibrary": true],
        ] as [String: Any]]
        if includeCatalog {
            json["relationships"] = ["catalog": ["data": [["id": catalogID(album.id), "type": "albums", "attributes": ["artwork": artwork("catalogo", color: "102030"), "contentRating": "explicit"]] as [String: Any]]]]
        }
        return json
    }

    private static func json(_ artist: Artist, includeCatalog: Bool) -> [String: Any] {
        var json: [String: Any] = ["id": artist.id, "type": "library-artists", "attributes": ["name": artist.name]]
        if includeCatalog { json["relationships"] = ["catalog": ["data": [["id": catalogID(artist.id), "type": "artists", "attributes": ["artwork": artwork(artist.id, color: "a0b0c0")]] as [String: Any]]]] }
        return json
    }

    private static func json(_ playlist: Playlist, isLight: Bool) -> [String: Any] {
        var attributes: [String: Any] = [
            "name": playlist.name, "lastModifiedDate": playlist.modified, "dateAdded": "2023-01-02T03:04:05Z", "canEdit": true,
            "playParams": ["id": playlist.id, "kind": "playlist", "isLibrary": true, "globalId": "pl.u-\(playlist.id)"],
        ]
        if !isLight {
            attributes["description"] = ["standard": "Descripción de \(playlist.name)"]
            attributes["artwork"] = ["url": "https://example.com/fija?vkey=\(UUID().uuidString)", "width": 600, "height": 600]
        }
        return ["id": playlist.id, "type": "library-playlists", "attributes": attributes]
    }

    private static func catalogID(_ id: String) -> String { "9" + id.filter(\.isNumber) }
}

extension FakeAppleMusic.Content {
    static func song(_ index: Int, album: Int, artist: Int, prefix: String = "s", track: Int = 1) -> FakeAppleMusic.Song {
        .init(id: "i.\(prefix)\(1_000_000 + index)", title: "Canción inventada \(prefix)\(index)", artist: "Artista \(artist)", album: "Álbum \(album)", albumID: "l.a\(album)", artistIDs: ["r.\(artist)"], track: track)
    }

    /// Del tamaño de la biblioteca real: 3.031 canciones, 780 álbumes, 426 artistas y 30 playlists
    /// con 6.715 pistas, de las que 8 son vídeos y muchas no están en la biblioteca.
    static let realSize: Self = {
        var content = Self()
        content.songs = (0..<3_031).map { song($0, album: $0 % 780, artist: $0 % 780 % 426, track: $0 / 780 + 1) }
        content.albums = (0..<780).map { .init(id: "l.a\($0)", title: "Álbum \($0)", artist: "Artista \($0 % 426)", added: -$0 * 60) }
        content.artists = (0..<426).map { .init(id: "r.\($0)", name: "Artista \($0)") }
        let others = (0..<2_926).map { song($0, album: 5_000 + $0 % 900, artist: 600 + $0 % 300, prefix: "p") }
        // Son 83 peticiones de pistas; en la biblioteca real, 79.
        let sizes = [2_852, 500, 450, 420, 380, 350, 250, 200, 200, 180, 170, 163] + Array(repeating: 33, count: 17) + [39]
        precondition(sizes.reduce(0, +) == 6_715 && sizes.count == 30)
        var next = 0
        content.playlists = sizes.enumerated().map { index, size in
            let tracks = (0..<size).map { _ in
                defer { next += 1 }
                return next < others.count ? others[next] : content.songs[next * 37 % 3_031]
            }
            return .init(id: "p.\(100 + index)", name: "Playlist \(index)", modified: "2026-01-01T00:00:00Z", tracks: tracks)
        }
        for index in 0..<8 {
            var video = song(index, album: 0, artist: 0, prefix: "v")
            video.isVideo = true
            content.playlists[1].tracks[index * 50] = video
        }
        return content
    }()

    /// Pequeña, para lo que no depende del tamaño.
    static func small(songs: Int = 250, albums: Int = 120, artists: Int = 30) -> Self {
        var content = Self()
        content.songs = (0..<songs).map { song($0, album: $0 % albums, artist: $0 % albums % artists) }
        content.albums = (0..<albums).map { .init(id: "l.a\($0)", title: "Álbum \($0)", artist: "Artista \($0 % artists)", added: -$0 * 60) }
        content.artists = (0..<artists).map { .init(id: "r.\($0)", name: "Artista \($0)") }
        content.playlists = [
            .init(id: "p.1", name: "Corta", modified: "1", tracks: Array(content.songs[..<3]) + [content.songs[0]]),
            .init(id: "p.2", name: "Larga", modified: "1", tracks: (0..<230).map { song($0, album: 900, artist: 900, prefix: "p") }),
            .init(id: "p.3", name: "Vacía", modified: "1", tracks: []),
        ]
        return content
    }

    /// Añade un álbum nuevo con sus canciones y un artista nuevo.
    mutating func addAlbum(_ number: Int, songs count: Int) {
        albums.insert(.init(id: "l.a\(number)", title: "Álbum \(number)", artist: "Artista \(number)", added: number), at: 0)
        songs.insert(contentsOf: (0..<count).map { Self.song(number * 1_000 + $0, album: number, artist: number, prefix: "n", track: $0 + 1) }, at: 0)
        artists.append(.init(id: "r.\(number)", name: "Artista \(number)"))
    }
}

// MARK: - Comprobaciones

/// Almacén en una carpeta temporal, que se puede cerrar y volver a abrir.
final class SyncFixture {
    let server: FakeAppleMusic
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LibrarySyncTests-\(UUID().uuidString)")
    private(set) var store: LocalStore
    private(set) var sync: LibrarySynchronizer

    var library: LibraryStore { store.library }
    var databaseURL: URL { folder.appendingPathComponent("presto.sqlite") }

    init(_ content: FakeAppleMusic.Content, delay: Duration? = nil) {
        server = FakeAppleMusic(content, delay: delay)
        store = LocalStore.open(at: folder.appendingPathComponent("presto.sqlite"))
        sync = LibrarySynchronizer(library: store.library, transport: server)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Como cerrar la app y volver a abrirla.
    func relaunch() {
        store = LocalStore.open(at: databaseURL)
        sync = LibrarySynchronizer(library: store.library, transport: server)
        #expect(store.opening == .existing)
    }

    /// Lo guardado es exactamente lo que hay en el servidor.
    func checkMatchesServer(tracks: Bool = true, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let content = server.content
        let songs = try library.songs(by: .dateAdded)
        #expect(songs.map(\.id) == content.songs.map(\.id), sourceLocation: sourceLocation)
        #expect(songs.map(\.title) == content.songs.map(\.title), sourceLocation: sourceLocation)
        #expect(songs.map(\.albumID) == content.songs.map(\.albumID), sourceLocation: sourceLocation)
        #expect(Set(try library.albums().map(\.id)) == Set(content.albums.map(\.id)), sourceLocation: sourceLocation)
        #expect(try library.count(of: .albums(.title)) == content.albums.count, sourceLocation: sourceLocation)
        #expect(Set(try library.artists().map(\.id)) == Set(content.artists.map(\.id)), sourceLocation: sourceLocation)
        #expect(try library.playlistSyncStates().count == content.playlists.count, sourceLocation: sourceLocation)
        for playlist in content.playlists {
            let saved = try #require(try library.playlist(id: playlist.id), sourceLocation: sourceLocation)
            #expect(saved.name == playlist.name, sourceLocation: sourceLocation)
            guard tracks else { continue }
            #expect(saved.trackCount == playlist.tracks.count, sourceLocation: sourceLocation)
            #expect(try library.tracks(ofPlaylist: playlist.id).map(\.song.id) == playlist.tracks.map(\.id), sourceLocation: sourceLocation)
        }
    }
}

/// Recoge los avisos de una sincronización.
final class EventLog: Sendable {
    private let events = Mutex<[LibrarySyncEvent]>([])
    private let task: Mutex<Task<Void, Never>?> = Mutex(nil)

    init(_ sync: LibrarySynchronizer) {
        let stream = sync.events()
        task.withLock { $0 = Task { [weak self] in for await event in stream { self?.events.withLock { $0.append(event) } } } }
    }

    deinit { task.withLock { $0?.cancel() } }

    /// Espera a que llegue el aviso final, que se manda antes de que `sync()` vuelva.
    func all() async throws -> [LibrarySyncEvent] {
        for _ in 0..<500 {
            let events = events.withLock { $0 }
            switch events.last {
            case .finished, .failed, .cancelled: return events
            default: try await Task.sleep(for: .milliseconds(2))
            }
        }
        return events.withLock { $0 }
    }

    func changes() async throws -> Set<LibraryChange> {
        try await all().reduce(into: []) { if case .changed(let changes) = $1 { $0.formUnion(changes) } }
    }
}

final class SharedCounts: Sendable {
    private let storage = Mutex<[Int]>([])
    var values: [Int] { storage.withLock { $0 } }
    func add(_ value: Int) { storage.withLock { $0.append(value) } }
}
