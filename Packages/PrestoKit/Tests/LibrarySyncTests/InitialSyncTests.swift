import Foundation
import LibraryTestSupport
import MusicAPI
import Store
import Testing
@testable import LibrarySync

private let offline = MusicAPIError.transport(URLError(.notConnectedToInternet))

@Suite struct InitialSyncTests {
    @Test func readsAWholeRealSizedLibrary() async throws {
        let fixture = SyncFixture(.realSize, delay: .milliseconds(1))
        let log = EventLog(fixture.sync)
        let summary = try await fixture.sync.sync()
        try fixture.checkMatchesServer()

        let requests = fixture.server.takeRequests()
        #expect(Set(requests).count == requests.count, "ninguna petición repetida")
        func count(_ prefix: String) -> Int { requests.count { $0.hasPrefix("/v1/me/library/" + prefix) } }
        #expect(count("albums?") == 8 && count("songs?") == 31 && count("artists?") == 5 && count("playlists?") == 1 && count("playlist-folders/") == 1)
        #expect(count("playlists/") == 83)
        #expect(requests.count == 129)
        #expect(fixture.server.maximumActive <= 4)

        // Los enlaces, los colores y los datos del catálogo llegan a su sitio.
        let library = fixture.library
        let song = try #require(try library.songs(by: .dateAdded, limit: 1).first)
        #expect(song.albumID == "l.a0" && song.artistID == "r.0" && song.genre == "Pop" && song.isInLibrary)
        #expect(song.artwork?.backgroundHex == "102030")
        #expect(song.playParameters == .init(id: song.id, kind: "song", isLibrary: true, catalogID: song.catalogID))
        let album = try #require(try library.album(id: "l.a0"))
        #expect(album.catalogID == "90" && album.isExplicit && album.artwork?.backgroundHex == "102030" && album.dateAdded == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(try library.tracks(ofAlbum: "l.a0").map(\.trackNumber) == [1, 2, 3, 4])
        #expect(try library.artist(id: "r.5")?.artwork?.backgroundHex == "a0b0c0")
        let playlist = try #require(try library.playlist(id: "p.101"))
        #expect(playlist.artwork != nil && playlist.description == "Descripción de Playlist 1" && playlist.catalogID == "pl.u-p.101")
        #expect(try library.tracks(ofPlaylist: "p.101").count { $0.song.playParameters?.kind == "musicVideo" } == 8)
        #expect(try library.playlistTree().map(\.id) == fixture.server.content.playlists.map(\.id))

        // Los avisos permiten enseñar «sincronizando 1.200 de 3.031».
        #expect(summary.isInitial)
        #expect(summary.changes.isSuperset(of: [.albums, .songs, .artists, .playlists, .playlist(id: "p.100")]))
        #expect(try await log.changes() == summary.changes)
        let events = try await log.all()
        guard case .started(isInitial: true) = events.first, case .finished(summary) = events.last else { Issue.record("faltan el principio o el final"); return }
        let songProgress = events.compactMap { if case .progress(let progress) = $0, progress.phase == .songs { progress } else { nil } }
        #expect(songProgress.count == 31 && songProgress.allSatisfy { $0.total == 3_031 })
        #expect(songProgress.map(\.completed) == songProgress.map(\.completed).sorted() && songProgress.last?.completed == 3_031)
        let last = events.compactMap { if case .progress(let progress) = $0 { progress } else { nil } }.last
        #expect(last == .init(phase: .playlistTracks, completed: 30, total: 30))
        #expect(fixture.sync.progress == nil)
    }

    @Test func pagesAreReadableAsTheyArrive() async throws {
        let fixture = SyncFixture(.small())
        let library = fixture.library
        let seen = SharedCounts()
        fixture.server.intercept { request, _ in
            if request.contains("library/songs?") { seen.add(try library.count(of: .songs(.title))) }
            return nil
        }
        try await fixture.sync.sync()
        // La primera página se pide sola; al pedir las demás ya se podía leer.
        #expect(seen.values.first == 0 && seen.values.dropFirst().allSatisfy { $0 >= 100 })
    }

    @Test func emptyLibrary() async throws {
        let fixture = SyncFixture(.init())
        #expect(try await fixture.sync.sync().isInitial)
        #expect(fixture.server.takeRequests().count == 5)
        let second = try await fixture.sync.sync()
        #expect(!second.isInitial && second.changes.isEmpty)
        try fixture.checkMatchesServer()
    }

    @Test func fullModeOnAnEmptyDatabaseReadsOnce() async throws {
        let fixture = SyncFixture(.realSize)
        try await fixture.sync.sync(.full)
        #expect(fixture.server.requestCount == 129)
        try fixture.checkMatchesServer()
    }

    // MARK: Interrumpir y continuar

    /// Se corta la red en distintos momentos. Al volver a abrir la app sigue donde estaba.
    @Test(arguments: [0, 3, 9, 12, 16, 20, 25, 40, 47, 90])
    func resumesAfterFailing(_ failingRequest: Int) async throws {
        let fixture = SyncFixture(.realSize)
        let log = EventLog(fixture.sync)
        fixture.server.intercept { _, index in if index >= failingRequest { throw offline } else { nil } }
        await #expect { try await fixture.sync.sync() } throws: { if case MusicAPIError.transport(let error) = $0 { error.code == .notConnectedToInternet } else { false } }
        guard case .failed = try await log.all().last else { Issue.record("no avisa del fallo"); return }
        let first = fixture.server.takeRequests()
        let saved = try fixture.library.count(of: .songs(.title))

        fixture.relaunch()
        #expect(try fixture.library.count(of: .songs(.title)) == saved)
        fixture.server.intercept(nil)
        let summary = try await fixture.sync.sync()
        // También cuando solo faltaban pistas de playlists: la primera lectura no había terminado.
        #expect(summary.isInitial)
        try fixture.checkMatchesServer()
        // Se repiten, como mucho, las cuatro que estaban en el aire, la que da el total y las
        // comprobaciones de lo que ya estaba completo. Las pistas se guardan por playlists enteras: si
        // se corta en la más larga, se repiten también sus 29 páginas.
        let total = first.count + fixture.server.takeRequests().count
        #expect(total <= 129 + 4 + 4 + (failingRequest > 46 ? 29 : 0), "\(total) peticiones")
    }

    @Test func resumesAfterCancelling() async throws {
        let fixture = SyncFixture(.realSize, delay: .milliseconds(2))
        let log = EventLog(fixture.sync)
        let task = Task { [sync = fixture.sync] in try await sync.sync() }
        while try fixture.library.count(of: .songs(.title)) < 800 { try await Task.sleep(for: .milliseconds(1)) }
        #expect(fixture.sync.progress?.phase == .songs)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        guard case .cancelled = try await log.all().last else { Issue.record("no avisa de la cancelación"); return }
        #expect(try fixture.library.count(of: .songs(.title)) < 3_031)
        #expect(fixture.sync.progress == nil)

        fixture.relaunch()
        let resumed = EventLog(fixture.sync)
        try await fixture.sync.sync()
        try fixture.checkMatchesServer()
        // El avance continúa: no vuelve a empezar de cero.
        let progress = try await resumed.all().compactMap { if case .progress(let progress) = $0, progress.phase == .songs { progress.completed } else { nil } }
        #expect(try #require(progress.first) >= 800)
    }

    /// Entre una sesión y la siguiente, la biblioteca cambia.
    @Test(arguments: ["altas", "bajas", "altas y bajas"], [13, 18, 22])
    func resumesOverAChangedLibrary(_ change: String, _ failingRequest: Int) async throws {
        let fixture = SyncFixture(.small(songs: 1_430, albums: 410, artists: 130))
        // Las páginas llegan desordenadas: la segunda de canciones se retrasa hasta después del corte.
        fixture.server.intercept { request, index in
            if index >= failingRequest { throw offline }
            if request.contains("songs?"), request.contains("offset=100&") { try await Task.sleep(for: .seconds(30)) }
            return nil
        }
        await #expect(throws: (any Error).self) { try await fixture.sync.sync() }
        fixture.relaunch()
        fixture.server.intercept(nil)
        fixture.server.change {
            if change.contains("bajas") {
                $0.songs.removeSubrange(40..<55)
                $0.songs.remove(at: 900)
                $0.albums.remove(at: 5)
                $0.artists.remove(at: 7)
            }
            if change.contains("altas") { for number in 0..<3 { $0.addAlbum(2_000 + number, songs: 30) } }
        }
        try await fixture.sync.sync()
        try fixture.checkMatchesServer()
        // Y queda en paz: la siguiente no encuentra nada que hacer.
        #expect(try await fixture.sync.sync().changes.isEmpty)
    }

    /// Alguien añade y quita cosas mientras se está leyendo.
    @Test(arguments: [2, 8, 14, 17, 22])
    func libraryChangesDuringTheRead(_ moment: Int) async throws {
        let fixture = SyncFixture(.small(songs: 1_430, albums: 410, artists: 130))
        fixture.server.intercept { [server = fixture.server] _, index in
            if index == moment { server.change { $0.addAlbum(3_000, songs: 13) } }
            if index == moment + 3 { server.change { $0.songs.remove(at: 600); $0.albums.remove(at: 200) } }
            return nil
        }
        try await fixture.sync.sync()
        fixture.server.intercept(nil)
        // Lo que cambió después de leer su parte lo recoge la comprobación siguiente.
        try await fixture.sync.sync()
        try fixture.checkMatchesServer()
    }

    // MARK: Datos raros

    @Test func undecodableItemsDoNotCauseEndlessRereads() async throws {
        let fixture = SyncFixture(.small())
        fixture.server.change { $0.songTotalError = 2 }
        try await fixture.sync.sync()
        #expect(try fixture.library.count(of: .songs(.title)) == 250)
        _ = fixture.server.takeRequests()
        // El total del servidor dice dos más de las que da. Una vez comprobado, no se vuelve a leer.
        #expect(try await fixture.sync.sync().changes.isEmpty)
        #expect(fixture.server.takeRequests().count == 4)
        fixture.server.change { $0.addAlbum(2_000, songs: 2) }
        try await fixture.sync.sync()
        try fixture.checkMatchesServer()
    }

    @Test func listWithoutTotalIsAnError() async throws {
        let fixture = SyncFixture(.small())
        fixture.server.intercept { request, _ in request.contains("albums?") ? Data(#"{"data":[]}"#.utf8) : nil }
        await #expect(throws: MusicAPIError.self) { try await fixture.sync.sync() }
    }

    @Test func foldersAreNested() async throws {
        var content = FakeAppleMusic.Content.small()
        content.folders = [
            // La carpeta f.2 contiene a la que la contiene.
            "p.playlistsroot": [.playlist("p.2"), .folder("f.1", "Viajes")], "f.1": [.folder("f.2", "Playa"), .playlist("p.1")], "f.2": [.folder("f.1", "Bucle")],
        ]
        let fixture = SyncFixture(content)
        try await fixture.sync.sync()
        #expect(outline(try fixture.library.playlistTree()) == "p.2 f.1(f.2() p.1) p.3")
        #expect(fixture.server.takeRequests().count { $0.contains("playlist-folders/") } == 3)
    }
}

func outline(_ nodes: [LibraryPlaylistNode]) -> String {
    nodes.map { if case .folder(let id, _, let children) = $0 { "\(id)(\(outline(children)))" } else { $0.id } }.joined(separator: " ")
}
