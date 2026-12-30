import PrestoUI
import Store

/// Traduce lo guardado en la biblioteca local a lo que pinta la interfaz.
enum LibraryMapper {
    // MARK: Piezas

    /// Lo recién añadido desde Presto aún no tiene identificador de biblioteca (empieza por
    /// `local.`): hasta que la sincronización lo traiga, su página es la del catálogo.
    private static func albumRoute(_ id: String, catalogID: String?) -> Route {
        if id.hasPrefix(LibraryEditor.localPrefix), let catalogID { return .album(id: catalogID, library: false) }
        return .album(id: id, library: true)
    }

    private static func playlistRoute(_ id: String, catalogID: String?) -> Route {
        if id.hasPrefix(LibraryEditor.localPrefix), let catalogID { return .playlist(id: catalogID, library: false) }
        return .playlist(id: id, library: true)
    }

    static func artwork(_ artwork: LibraryArtwork?) -> ArtworkSpec? {
        artwork.map { ArtworkSpec(urlTemplate: $0.urlTemplate, width: $0.width, height: $0.height, backgroundHex: $0.backgroundHex) }
    }

    static func card(_ album: LibraryAlbum) -> MediaCard {
        MediaCard(id: album.id, title: album.title, subtitle: album.artist.nilIfEmpty, artwork: artwork(album.artwork), isExplicit: album.isExplicit, route: albumRoute(album.id, catalogID: album.catalogID))
    }

    static func card(_ artist: LibraryArtist) -> MediaCard {
        MediaCard(id: artist.id, title: artist.name, artwork: artwork(artist.artwork), shape: .circle, route: .artist(id: artist.id, library: true))
    }

    static func card(_ playlist: LibraryPlaylist) -> MediaCard {
        MediaCard(id: playlist.id, title: playlist.name, subtitle: playlist.curator?.nilIfEmpty, artwork: artwork(playlist.artwork), route: playlistRoute(playlist.id, catalogID: playlist.catalogID))
    }

    /// `showsArtwork` es `false` dentro de un álbum, donde todas comparten carátula.
    static func track(_ song: LibrarySong, showsArtwork: Bool, showsNumber: Bool) -> TrackRow {
        TrackRow(
            id: song.id, number: showsNumber ? song.trackNumber : nil, title: song.title, artist: song.artist, album: song.album,
            durationMs: song.durationInMillis, artwork: showsArtwork ? artwork(song.artwork) : nil, isExplicit: song.isExplicit, isPlayable: song.isPlayable
        )
    }

    // MARK: Páginas

    /// Quién firma el álbum, entre los artistas de sus canciones: la biblioteca guarda el del álbum
    /// solo por su nombre. `nil` si no es ninguno de ellos, como en las recopilaciones.
    static func artist(of album: LibraryAlbum, among artists: [LibraryArtist]) -> LibraryArtist? {
        mainArtist(in: album.artist, among: artists.map(\.name)).map { artists[$0] }
    }

    /// Cuál de estos nombres es el de la firma; en «A y B», el que sale antes, que es el principal.
    static func mainArtist(in signature: String, among names: [String]) -> Int? {
        if let exact = names.firstIndex(where: { !$0.isEmpty && $0.localizedCaseInsensitiveCompare(signature) == .orderedSame }) { return exact }
        func isWordEdge(_ character: Character?) -> Bool { character.map { !$0.isLetter && !$0.isNumber } ?? true }
        return names.indices.compactMap { index -> (index: Int, start: String.Index, length: Int)? in
            guard !names[index].isEmpty, let range = signature.range(of: names[index], options: .caseInsensitive),
                  // «Air» no firma un disco de «Fairground».
                  isWordEdge(signature[..<range.lowerBound].last), isWordEdge(signature[range.upperBound...].first)
            else { return nil }
            return (index, range.lowerBound, names[index].count)
        }
        .min { ($0.start, -$0.length) < ($1.start, -$1.length) }?.index
    }

    /// Página de un artista desde un álbum de la biblioteca: la del catálogo si se sabe cuál es, y
    /// si no la de sus álbumes guardados.
    static func route(_ artist: LibraryArtist) -> Route {
        artist.catalogID.map { .artist(id: $0, library: false) } ?? .artist(id: artist.id, library: true)
    }

    /// - Parameter artist: el del álbum, si se conoce.
    static func album(_ album: LibraryAlbum, artist: LibraryArtist? = nil, notes: String?, tracks: [LibrarySong]) -> PageContent {
        let rows = tracks.map { track($0, showsArtwork: false, showsNumber: true) }
        let header = DetailHeader(
            title: album.title,
            subtitle: album.artist.nilIfEmpty,
            subtitleRoute: artist.map(route),
            caption: [album.genre, album.releaseYear.map(String.init)].compactMap(\.self).joined(separator: " · ").nilIfEmpty,
            artwork: artwork(album.artwork),
            description: DisplayMapper.plainText(notes),
            footnote: DisplayMapper.footnote(rows)
        )
        return .detail(header, tracks: rows, more: [])
    }

    static func playlist(_ playlist: LibraryPlaylist, tracks: [LibraryPlaylistTrack]) -> PageContent {
        let rows = tracks.map { track($0.song, showsArtwork: true, showsNumber: false) }
        let header = DetailHeader(
            title: playlist.name,
            subtitle: playlist.curator?.nilIfEmpty,
            artwork: artwork(playlist.artwork),
            description: DisplayMapper.plainText(playlist.description),
            // Con solo las primeras pistas, el total y la duración serían falsos.
            footnote: rows.count == playlist.trackCount ? DisplayMapper.footnote(rows) : nil
        )
        return .detail(header, tracks: rows, more: [])
    }

    /// Álbumes y playlists mezclados, lo último añadido primero, como la lista que da Apple.
    static func recentlyAdded(albums: [LibraryAlbum], playlists: [LibraryPlaylist], limit: Int) -> [MediaCard] {
        let all = albums.map { (date: $0.dateAdded, card: card($0)) } + playlists.map { (date: $0.dateAdded, card: card($0)) }
        // Los empates conservan el orden de llegada: `sorted` es estable.
        return all.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }.prefix(limit).map(\.card)
    }

    static func sidebar(_ nodes: [LibraryPlaylistNode]) -> [SidebarPlaylist] {
        nodes.map { node in
            switch node {
            case .playlist(let playlist): SidebarPlaylist(id: playlist.id, name: playlist.name, route: playlistRoute(playlist.id, catalogID: playlist.catalogID))
            case .folder(let id, let name, let children): SidebarPlaylist(id: id, name: name, children: sidebar(children))
            }
        }
    }
}

extension LibrarySearchContent {
    init(_ results: LibrarySearchResults) {
        self.init(
            songs: results.songs.map { LibraryMapper.track($0, showsArtwork: true, showsNumber: false) },
            albums: results.albums.map(LibraryMapper.card),
            artists: results.artists.map(LibraryMapper.card),
            playlists: results.playlists.map(LibraryMapper.card)
        )
    }
}
