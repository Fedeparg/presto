import Engine
import Foundation
import MusicAPI
import PrestoUI
import Store
import Testing

@testable import AppCore
@testable import EngineTestSupport

@Suite("De filas de la interfaz a pistas reproducibles")
struct PlayableMapperTests {
    private func row(_ id: String, playable: Bool = true, artwork: ArtworkSpec? = nil) -> TrackRow {
        TrackRow(id: id, title: "Título \(id)", artist: "Artista", album: "Álbum", durationMs: 185_500, artwork: artwork, isPlayable: playable)
    }

    @Test("Una canción de catálogo se pide como «songs»")
    func catalogSong() throws {
        let track = try #require(PlayableMapper.track(row("1440857781")))
        #expect(track.kind == .song)
        #expect(track.id == "1440857781")
        #expect(track.isPlayable)
        #expect(track.duration == 185.5)
        #expect(track.title == "Título 1440857781")
        #expect(track.album == "Álbum")
    }

    @Test("Una canción de playlist que no está en la biblioteca se pide por su número de catálogo")
    func playlistOnlySong() throws {
        let track = try #require(PlayableMapper.track(row("a.1440857781")))
        #expect(track.kind == .song)
        #expect(track.id == "1440857781")
        #expect(track.playParams == .init(id: "1440857781", kind: "song"))
        #expect(track.isPlayable)
        // La fila de la playlist se sigue marcando como «sonando».
        #expect(PlayableMapper.rowIDs(of: track) == ["1440857781", "a.1440857781"])
        // Lo que no tiene exactamente esa forma no se toca.
        #expect(PlayableMapper.track(row("a.12x"))?.id == "a.12x")
    }

    @Test("La cola de una playlist empieza por la fila pulsada aunque su identificador sea `a.`")
    func playlistQueueStart() {
        let rows = [row("i.aaa"), row("a.200"), row("a.300")]
        let queue = PlayableMapper.queue(startingAt: rows[1], in: .tracks(title: "Playlist", rows))
        #expect(queue.tracks.map(\.id) == ["i.aaa", "200", "300"])
        #expect(queue.start == 1)
    }

    @Test("La cola de un artista de la biblioteca sigue con sus otros álbumes")
    func libraryArtistQueue() {
        let rows = [row("i.a"), row("i.b"), row("i.c")]
        let artist = SavedArtist(card: MediaCard(id: "r.1", title: "Artista"), albums: [.init(card: MediaCard(id: "l.1", title: "Uno"), tracks: Array(rows.prefix(2))), .init(card: MediaCard(id: "l.2", title: "Dos"), tracks: [rows[2]])])
        let queue = PlayableMapper.queue(startingAt: rows[1], in: .libraryArtist(artist))
        #expect(queue.tracks.map(\.id) == ["i.a", "i.b", "i.c"])
        #expect(queue.start == 1)
    }

    @Test("Una canción de la biblioteca se reconoce por su identificador")
    func librarySong() throws {
        let track = try #require(PlayableMapper.track(row("i.abc123")))
        #expect(track.kind == .librarySong)
        #expect(track.kind.isLibrary)
        #expect(track.isPlayable)
    }

    @Test("Una fila no reproducible no da pista")
    func unplayable() {
        #expect(PlayableMapper.track(row("1", playable: false)) == nil)
    }

    @Test("Dentro de un álbum, la carátula es la de la página")
    func albumArtwork() throws {
        let cover = ArtworkSpec(urlTemplate: "https://example.com/{w}x{h}.jpg")
        let own = ArtworkSpec(urlTemplate: "https://example.com/own/{w}x{h}.jpg")
        #expect(PlayableMapper.track(row("1"), fallbackArtwork: cover)?.artworkTemplate == cover.urlTemplate)
        #expect(PlayableMapper.track(row("1", artwork: own), fallbackArtwork: cover)?.artworkTemplate == own.urlTemplate)
        #expect(PlayableMapper.track(row("1"))?.artworkTemplate == nil)
    }

    @Test("La cola es la página entera y empieza en la fila pulsada")
    func queueFromList() {
        let rows = (1...5).map { row("\($0)") }
        let queue = PlayableMapper.queue(startingAt: rows[2], in: .tracks(title: "Canciones", rows))
        #expect(queue.tracks.map(\.id) == ["1", "2", "3", "4", "5"])
        #expect(queue.start == 2)
    }

    @Test("Las no reproducibles se saltan sin descolocar el inicio")
    func queueSkipsUnplayable() {
        let rows = [row("1"), row("2", playable: false), row("3"), row("4")]
        let queue = PlayableMapper.queue(startingAt: rows[2], in: .tracks(title: "Canciones", rows))
        #expect(queue.tracks.map(\.id) == ["1", "3", "4"])
        #expect(queue.start == 1)
    }

    @Test("En un álbum, todas las pistas llevan la carátula de la cabecera")
    func queueFromDetail() {
        let cover = ArtworkSpec(urlTemplate: "https://example.com/{w}x{h}.jpg")
        let rows = [row("i.1"), row("i.2")]
        let content = PageContent.detail(DetailHeader(title: "Álbum", artwork: cover), tracks: rows, more: [])
        let queue = PlayableMapper.queue(startingAt: rows[1], in: content)
        #expect(queue.start == 1)
        #expect(queue.tracks.allSatisfy { $0.artworkTemplate == cover.urlTemplate && $0.kind == .librarySong })
    }

    @Test("Si la fila no está en la página, suena ella sola")
    func queueWithoutPage() {
        let lonely = row("9")
        #expect(PlayableMapper.queue(startingAt: lonely, in: nil).tracks.map(\.id) == ["9"])
        #expect(PlayableMapper.queue(startingAt: lonely, in: .grid(title: "Álbumes", [])).tracks.map(\.id) == ["9"])
        #expect(PlayableMapper.queue(startingAt: row("9", playable: false), in: nil).tracks.isEmpty)
    }

    @Test("Una canción repetida en la lista empieza donde se ha pulsado", arguments: 0..<5)
    func queueWithDuplicates(index: Int) {
        let rows = [row("1"), row("2"), row("1"), row("3", playable: false), row("1")].countingRepeats()
        #expect(rows.map(\.occurrence) == [0, 0, 1, 0, 2])
        let queue = PlayableMapper.queue(startingAt: rows[index], in: .tracks(title: "Lista", rows))
        guard rows[index].isPlayable else { return #expect(queue.tracks.isEmpty) }
        #expect(queue.tracks.count == 4)
        #expect(queue.start == min(index, 3))
        // La lista ha cambiado y esa repetición ya no está: la primera.
        #expect(PlayableMapper.queue(startingAt: rows[index], in: .tracks(title: "Lista", [rows[0], rows[1]])).start == rows.firstIndex { $0.id == rows[index].id })
    }

    @Test("Las playlists numeran sus canciones repetidas, sean de la biblioteca o del catálogo")
    func playlistsCountRepeats() async throws {
        func song(_ id: String) -> [String: Any] { ["id": id, "type": "songs", "attributes": ["name": id, "artistName": "Ana"]] }
        let json = try JSONSerialization.data(withJSONObject: ["data": ["1", "2", "1"].map(song)])
        let tracks = try MusicAPIDecoder.decode(Page<Resource>.self, from: json).data
        let playlist: [String: Any] = ["data": [["id": "pl.1", "type": "playlists", "attributes": ["name": "Lista"]]]]
        let head = try #require(MusicAPIDecoder.decode(Page<Playlist>.self, from: JSONSerialization.data(withJSONObject: playlist)).data.first)
        #expect(PlayableMapper.rows(in: DisplayMapper.playlist(head, tracks: tracks)).rows.map(\.occurrence) == [0, 0, 1])

        let library = LocalStore.inMemory().library
        try await library.write { transaction in
            let songs = ["i.1", "i.2", "i.1"].map { LibrarySongRecord(id: $0, title: $0, artist: "Ana") }
            _ = try transaction.save([LibraryPlaylistRecord(id: "p.1", name: "Lista", catalogID: nil)])
            _ = try transaction.replaceTracks(ofPlaylist: "p.1", with: songs)
        }
        let saved = LibraryMapper.playlist(try #require(try library.playlist(id: "p.1")), tracks: try library.tracks(ofPlaylist: "p.1"))
        #expect(PlayableMapper.rows(in: saved).rows.map(\.occurrence) == [0, 0, 1])
    }

    private func loaded(_ ids: [String], startingAt index: Int = 0, kind: PlayableTrack.Kind = .song) -> PlaybackQueue {
        var queue = PlaybackQueue()
        var rng = SystemRandomNumberGenerator()
        let tracks = ids.map { PlayableTrack(id: $0, kind: kind, playParams: .init(id: $0, kind: "song"), title: "Título \($0)", artist: "Artista", album: "Álbum", duration: 185.5, artworkTemplate: "https://example.com/{w}x{h}.jpg") }
        queue.load(tracks, startingAt: index, using: &rng)
        return queue
    }

    @Test("Lo que suena, tal como lo pinta la barra")
    func nowPlaying() throws {
        let item = try #require(loaded(["1"]).current)
        let playing = PlayableMapper.nowPlaying(item, stationTitle: nil, isShuffled: true, repeatMode: .one)
        #expect(playing.id == PlayableMapper.entryID(item.id))
        #expect(playing.trackIDs == ["1", "a.1"])
        #expect(playing.title == "Título 1")
        #expect(playing.artist == "Artista")
        #expect(playing.album == "Álbum")
        #expect(playing.artwork?.urlTemplate == "https://example.com/{w}x{h}.jpg")
        #expect(playing.duration == 185.5)
        #expect(!playing.isLive)
        #expect(playing.isShuffled)
        #expect(playing.repeatMode == .one)
    }

    @Test("Una emisora va en directo: sin duración y con lo que suena en la segunda línea")
    func stationNowPlaying() throws {
        var queue = PlaybackQueue()
        var rng = SystemRandomNumberGenerator()
        queue.load([radio(isLive: true)], startingAt: 0, using: &rng)
        let item = try #require(queue.current)
        let station = PlayableMapper.nowPlaying(item, stationTitle: "Programa en directo", isShuffled: false, repeatMode: .off)
        #expect(station.artist == "Programa en directo")
        #expect(station.duration == nil)
        #expect(station.isLive && station.isStation && !station.hasSong && !station.hasNeighbors)
    }

    @Test("Una canción de biblioteca se marca también con su identificador de catálogo")
    func libraryTrackIDs() throws {
        var queue = PlaybackQueue()
        var rng = SystemRandomNumberGenerator()
        queue.load([PlayableTrack(id: "i.abc", kind: .librarySong, playParams: .init(id: "i.abc", kind: "song", catalogID: "123", isLibrary: true), title: "T")], startingAt: 0, using: &rng)
        let item = try #require(queue.current)
        #expect(PlayableMapper.nowPlaying(item, stationTitle: nil, isShuffled: false, repeatMode: .off).trackIDs == ["i.abc", "123"])
    }

    @Test("La tarjeta de una emisora se reproduce como emisora; las demás, no")
    func stationCard() throws {
        let card = MediaCard(id: "c", title: "Radio", subtitle: "Emisora", route: .station(id: "ra.42"))
        let station = try #require(PlayableMapper.station(card))
        #expect(station.kind == .station)
        #expect(station.id == "ra.42")
        #expect(station.isPlayable)
        #expect(station.isLive == nil, "esta tarjeta no lo dice")
        for isLive in [true, false] {
            #expect(PlayableMapper.station(MediaCard(id: "c", title: "Radio", playable: .station(id: "ra.42", isLive: isLive)))?.isLive == isLive)
        }
        #expect(PlayableMapper.station(MediaCard(id: "a", title: "Álbum", route: .album(id: "1", library: false))) == nil)
    }

    @Test("La cola del motor, tal como la enseña el panel")
    func queueForPanel() {
        let queue = loaded(["1", "2", "3", "4"], startingAt: 1)
        let shown = PlayableMapper.queue(queue, sourceTitle: "Álbum", explicit: ["3"])
        #expect(shown.history.map(\.title) == ["Título 1"])
        #expect(shown.current?.title == "Título 2")
        #expect(shown.upcoming.map(\.title) == ["Título 3", "Título 4"])
        #expect(shown.upcoming.map(\.isExplicit) == [true, false])
        #expect(shown.sourceTitle == "Álbum")
        #expect(shown.current?.durationMs == 185_500)
        // Cada entrada tiene su propio nombre, aunque la canción se repita.
        let repeated = PlayableMapper.queue(loaded(["1", "1", "1"]), sourceTitle: nil, explicit: [])
        #expect(Set(([repeated.current].compactMap(\.self) + repeated.upcoming).map(\.id)).count == 3)
    }

    @Test("Con la lista acabada se enseña como quedará al volver a reproducir")
    func finishedQueue() {
        var queue = loaded(["1", "2", "3"], startingAt: 2)
        queue.finish()
        #expect(queue.current == nil)
        let shown = PlayableMapper.queue(queue, sourceTitle: nil, explicit: [])
        #expect(shown.history.isEmpty)
        #expect(shown.current?.title == "Título 1")
        #expect(shown.upcoming.map(\.title) == ["Título 2", "Título 3"])
        // Si se añadió algo después de acabar, se sigue por ahí.
        queue.append([PlayableTrack(id: "9", kind: .song, playParams: .init(id: "9", kind: "song"), title: "Nueva")])
        let extended = PlayableMapper.queue(queue, sourceTitle: nil, explicit: [])
        #expect(extended.current?.title == "Nueva")
        #expect(extended.history.count == 3)
    }

    @Test("Una cola vacía no enseña nada")
    func emptyQueue() {
        let shown = PlayableMapper.queue(PlaybackQueue(), sourceTitle: nil, explicit: [])
        #expect(shown.current == nil && shown.history.isEmpty && shown.upcoming.isEmpty)
    }
}
