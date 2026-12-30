import Engine
import Foundation
import PrestoUI
import Testing

@testable import AppCore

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

    @Test("Una canción repetida en la lista empieza en su primera aparición")
    func queueWithDuplicates() {
        let rows = [row("1"), row("2"), row("1")]
        let queue = PlayableMapper.queue(startingAt: rows[2], in: .tracks(title: "Lista", rows))
        #expect(queue.tracks.count == 3)
        #expect(queue.start == 0)
    }

    @Test("Lo que suena, tal como lo pinta la barra")
    func nowPlaying() throws {
        let track = try #require(PlayableMapper.track(row("1"), fallbackArtwork: ArtworkSpec(urlTemplate: "https://example.com/{w}x{h}.jpg")))
        let playing = PlayableMapper.nowPlaying(track, stationTitle: nil, isPlaying: true, position: 12, duration: 185.5, isShuffled: true, repeatMode: .one)
        #expect(playing.title == "Título 1")
        #expect(playing.artist == "Artista")
        #expect(playing.album == "Álbum")
        #expect(playing.artwork?.urlTemplate == "https://example.com/{w}x{h}.jpg")
        #expect(playing.isPlaying)
        #expect(playing.position == 12)
        #expect(playing.duration == 185.5)
        #expect(playing.isShuffled)
        #expect(playing.repeatMode == .one)

        let station = PlayableMapper.nowPlaying(track, stationTitle: "Programa en directo", isPlaying: true, position: 0, duration: nil, isShuffled: false, repeatMode: .off)
        #expect(station.artist == "Programa en directo")
        #expect(station.duration == nil)
    }
}
