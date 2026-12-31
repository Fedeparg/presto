import Engine
import Foundation
import MusicAPI
import PrestoUI

/// Convierte lo que pinta la interfaz en lo que entiende el motor del reproductor, y al revés.
enum PlayableMapper {
    /// Pista reproducible a partir de una fila. No hace falta guardar nada más que la fila:
    /// en las 399 canciones de las respuestas reales revisadas, el identificador de reproducción
    /// coincide con el de la canción, y el sistema convierte por su cuenta los de biblioteca.
    ///
    /// - Parameter fallbackArtwork: carátula de la página, para las filas de un álbum (no llevan la suya).
    static func track(_ row: TrackRow, fallbackArtwork: ArtworkSpec? = nil) -> PlayableTrack? {
        // Los vídeos van en su ventana: la cola aún no los mezcla con las canciones.
        guard row.isPlayable, !row.isVideo else { return nil }
        let isLibrary = row.id.hasPrefix("i.")
        // Una canción de una playlist que no está en la biblioteca llega como `a.` más su número
        // de catálogo (más de la mitad de las canciones de playlists de la cuenta de prueba). Se pide
        // por ese número, que es el camino ya probado de las canciones de catálogo.
        let id = catalogID(fromPlaylistID: row.id) ?? row.id
        return PlayableTrack(
            id: id,
            kind: isLibrary ? .librarySong : .song,
            playParams: .init(id: id, kind: "song", isLibrary: isLibrary),
            title: row.title,
            artist: row.artist,
            album: row.album ?? "",
            duration: row.durationMs.map { Double($0) / 1000 },
            artworkTemplate: (row.artwork ?? fallbackArtwork)?.urlTemplate
        )
    }

    /// Número de catálogo de un identificador `a.<número>`. `nil` si no tiene esa forma.
    static func catalogID(fromPlaylistID id: String) -> String? {
        guard id.hasPrefix("a.") else { return nil }
        let number = id.dropFirst(2)
        return !number.isEmpty && number.allSatisfy(\.isASCII) && number.allSatisfy(\.isNumber) ? String(number) : nil
    }

    /// Emisora a partir de su tarjeta. `nil` si la tarjeta no es de una emisora.
    static func station(_ card: MediaCard) -> PlayableTrack? {
        let id: String
        if case .station(let playableID, _) = card.playable {
            id = playableID
        } else if case .station(let routeID) = card.route {
            id = routeID
        } else {
            return nil
        }
        return PlayableTrack(
            id: id,
            kind: .station,
            playParams: .init(id: id, kind: "radioStation"),
            title: card.title,
            artist: card.subtitle ?? "",
            artworkTemplate: card.artwork?.urlTemplate
        )
    }

    /// Lo reproducible de una página, en el orden en que se ve.
    struct PageTracks {
        var rows: [TrackRow] = []
        /// Carátula común (álbum o playlist), para las filas que no traen la suya.
        var artwork: ArtworkSpec?
        /// Nombre de la página: es el «De …» de la cola.
        var title: String?
    }

    static func rows(in content: PageContent?) -> PageTracks {
        switch content {
        case .tracks(let title, let rows): PageTracks(rows: rows, title: title.isEmpty ? nil : title)
        case .detail(let header, let rows, _): PageTracks(rows: rows, artwork: header.artwork, title: header.title)
        // Los resultados del catálogo: la cola de una de sus canciones son las demás de esa fila.
        case .shelves(let title, let shelves): PageTracks(rows: songs(in: shelves), title: title)
        // Las canciones populares de un artista.
        case .artist(let header, _): PageTracks(rows: header.highlights?.songs ?? [], title: header.name)
        default: PageTracks()
        }
    }

    /// Las canciones de la fila «songs», la de los resultados de una búsqueda.
    private static func songs(in shelves: [Shelf]) -> [TrackRow] {
        let items = shelves.first { $0.id == ResourceType.songs.rawValue }?.items ?? []
        return items.compactMap { if case .track(let row) = $0.playable { row } else { nil } }
    }

    /// Todas las reproducibles de una página.
    static func tracks(in content: PageContent?) -> [PlayableTrack] {
        let page = rows(in: content)
        return page.rows.compactMap { track($0, fallbackArtwork: page.artwork) }
    }

    /// Cola para reproducir `row` dentro de su página: todas las reproducibles de la página,
    /// empezando por la pulsada, que en una playlist puede no ser la primera vez que sale esa canción.
    /// Si la fila no está en la página, suena ella sola.
    static func queue(startingAt row: TrackRow, in content: PageContent?) -> (tracks: [PlayableTrack], start: Int) {
        let page = rows(in: content)
        var tracks: [PlayableTrack] = []
        var start: Int?
        tracks.reserveCapacity(page.rows.count)
        for candidate in page.rows {
            guard let track = track(candidate, fallbackArtwork: page.artwork) else { continue }
            if candidate.id == row.id, start == nil || row.occurrence > 0 && candidate.occurrence == row.occurrence { start = tracks.count }
            tracks.append(track)
        }
        if let start { return (tracks, start) }
        return (track(row, fallbackArtwork: page.artwork).map { [$0] } ?? [], 0)
    }

    // MARK: Del motor a la interfaz

    /// Nombre de una entrada de la cola para la interfaz. La misma canción puede estar varias
    /// veces en la cola: por eso no vale el identificador de la canción.
    static func entryID(_ id: QueueItem.ID) -> String { String(id.rawValue) }

    static func entry(_ item: QueueItem, explicit: Set<String>) -> QueueEntry {
        QueueEntry(
            id: entryID(item.id),
            title: item.track.title,
            artist: item.track.artist,
            album: item.track.album.isEmpty ? nil : item.track.album,
            artwork: item.track.artworkTemplate.map { ArtworkSpec(urlTemplate: $0) },
            durationMs: item.track.duration.map { Int(($0 * 1000).rounded()) },
            isExplicit: explicit.contains(item.track.id)
        )
    }

    /// La cola del motor tal como la enseña el panel. Lo que hay antes de la actual en la lista
    /// va arriba (es adonde lleva «anterior»), haya sonado o no.
    ///
    /// Con la lista acabada el motor no tiene pista actual: se enseña como quedará al volver a
    /// darle a reproducir, con la primera lista para sonar.
    static func queue(_ queue: Engine.PlaybackQueue, sourceTitle: String?, explicit: Set<String>) -> PrestoUI.PlaybackQueue {
        let shown = displayed(queue)
        return PrestoUI.PlaybackQueue(
            history: shown.previous.map { entry($0, explicit: explicit) },
            current: shown.current.map { entry($0, explicit: explicit) },
            upcoming: shown.upcoming.map { entry($0, explicit: explicit) },
            sourceTitle: sourceTitle
        )
    }

    /// Pista que se enseña como actual: la del motor o, con la lista acabada, la primera.
    static func displayed(_ queue: Engine.PlaybackQueue) -> (previous: ArraySlice<QueueItem>, current: QueueItem?, upcoming: ArraySlice<QueueItem>) {
        if let current = queue.current { return (queue.previous[...], current, queue.upcoming[...]) }
        // Si se añadió algo después de acabar la lista, al reanudar se sigue por ahí.
        if let next = queue.upcoming.first { return (queue.previous[...], next, queue.upcoming.dropFirst()) }
        guard let first = queue.previous.first else { return ([], nil, []) }
        return ([], first, queue.previous.dropFirst() + queue.upcoming)
    }

    static func repeatMode(_ mode: Engine.RepeatMode) -> NowPlaying.RepeatMode {
        switch mode {
        case .off: .off
        case .all: .all
        case .one: .one
        }
    }

    /// Identificadores con los que la pista puede salir en una página: el suyo; si es de la
    /// biblioteca, también el del catálogo; y si es del catálogo, el `a.<número>` de las playlists.
    static func rowIDs(of track: PlayableTrack) -> [String] {
        var ids = [track.id]
        if let catalogID = track.playParams?.catalogID, catalogID != track.id { ids.append(catalogID) }
        if track.kind == .song, track.id.allSatisfy(\.isNumber) { ids.append("a." + track.id) }
        return ids
    }

    /// Lo que enseña la barra de una entrada de la cola. La posición se pone aparte.
    static func nowPlaying(_ item: QueueItem, stationTitle: String?, isShuffled: Bool, repeatMode: Engine.RepeatMode) -> NowPlaying {
        let track = item.track
        let isStation = track.kind == .station
        return NowPlaying(
            id: entryID(item.id),
            // Con qué identificadores puede salir en una página: el suyo y, si es de la
            // biblioteca, también el del catálogo.
            trackIDs: rowIDs(of: track),
            title: track.title,
            // En una emisora, lo que suena ahora va en la segunda línea.
            artist: stationTitle ?? track.artist,
            album: track.album.isEmpty ? nil : track.album,
            artwork: track.artworkTemplate.map { ArtworkSpec(urlTemplate: $0) },
            isPlaying: false,
            duration: isStation ? nil : track.duration,
            isLive: isStation,
            isShuffled: isShuffled,
            repeatMode: Self.repeatMode(repeatMode)
        )
    }
}
