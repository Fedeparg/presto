import Engine
import Foundation
import PrestoUI

/// Convierte lo que pinta la interfaz en lo que entiende el motor del reproductor.
enum PlayableMapper {
    /// Pista reproducible a partir de una fila. No hace falta guardar nada más que la fila:
    /// en las 399 canciones de las respuestas reales revisadas, el identificador de reproducción
    /// coincide con el de la canción, y el sistema convierte por su cuenta los de biblioteca.
    ///
    /// - Parameter fallbackArtwork: carátula de la página, para las filas de un álbum (no llevan la suya).
    static func track(_ row: TrackRow, fallbackArtwork: ArtworkSpec? = nil) -> PlayableTrack? {
        guard row.isPlayable else { return nil }
        let isLibrary = row.id.hasPrefix("i.")
        return PlayableTrack(
            id: row.id,
            kind: isLibrary ? .librarySong : .song,
            playParams: .init(id: row.id, kind: "song", isLibrary: isLibrary),
            title: row.title,
            artist: row.artist,
            album: row.album ?? "",
            duration: row.durationMs.map { Double($0) / 1000 },
            artworkTemplate: (row.artwork ?? fallbackArtwork)?.urlTemplate
        )
    }

    /// Las canciones de una página, en el orden en que se ven, y su carátula común si la hay.
    static func rows(in content: PageContent?) -> (rows: [TrackRow], artwork: ArtworkSpec?) {
        switch content {
        case .tracks(_, let rows): (rows, nil)
        case .detail(let header, let rows, _): (rows, header.artwork)
        default: ([], nil)
        }
    }

    /// Cola para reproducir `row` dentro de su página: todas las reproducibles de la página,
    /// empezando por la pulsada. Si la fila no está en la página, suena ella sola.
    static func queue(startingAt row: TrackRow, in content: PageContent?) -> (tracks: [PlayableTrack], start: Int) {
        let page = rows(in: content)
        var tracks: [PlayableTrack] = []
        var start: Int?
        tracks.reserveCapacity(page.rows.count)
        for candidate in page.rows {
            guard let track = track(candidate, fallbackArtwork: page.artwork) else { continue }
            if start == nil, candidate.id == row.id { start = tracks.count }
            tracks.append(track)
        }
        if let start { return (tracks, start) }
        return (track(row, fallbackArtwork: page.artwork).map { [$0] } ?? [], 0)
    }

    static func nowPlaying(_ track: PlayableTrack, stationTitle: String?, isPlaying: Bool, position: TimeInterval, duration: TimeInterval?, isShuffled: Bool, repeatMode: Engine.RepeatMode) -> NowPlaying {
        let mode: NowPlaying.RepeatMode = switch repeatMode {
        case .off: .off
        case .all: .all
        case .one: .one
        }
        return NowPlaying(
            id: track.id,
            title: track.title,
            // En una emisora, lo que suena ahora va en la segunda línea.
            artist: stationTitle ?? track.artist,
            album: track.album.isEmpty ? nil : track.album,
            artwork: track.artworkTemplate.map { ArtworkSpec(urlTemplate: $0) },
            isPlaying: isPlaying,
            position: position,
            positionDate: .now,
            duration: duration,
            isShuffled: isShuffled,
            repeatMode: mode
        )
    }
}
