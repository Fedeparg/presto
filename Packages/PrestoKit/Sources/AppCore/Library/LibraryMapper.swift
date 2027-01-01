import Foundation
import PrestoUI
import Store

/// Traduce lo guardado en la biblioteca local a lo que pinta la interfaz.
enum LibraryMapper {
    // MARK: Piezas

    /// Lo recién añadido desde Presto aún no tiene identificador de biblioteca (empieza por
    /// `local.`): hasta que la sincronización lo traiga, su página es la del catálogo.
    private static func albumRoute(_ id: String, catalogID: String?) -> Route {
        if id.hasPrefix(MusicID.local), let catalogID { return .album(id: catalogID, library: false) }
        return .album(id: id, library: true)
    }

    private static func playlistRoute(_ id: String, catalogID: String?) -> Route {
        if id.hasPrefix(MusicID.local), let catalogID { return .playlist(id: catalogID, library: false) }
        return .playlist(id: id, library: true)
    }

    static func artwork(_ artwork: LibraryArtwork?) -> ArtworkSpec? {
        artwork.map { ArtworkSpec(urlTemplate: $0.urlTemplate, width: $0.width, height: $0.height, backgroundHex: $0.backgroundHex) }
    }

    /// Sin carátula en movimiento: la de un álbum solo se mueve al abrirlo.
    static func card(_ album: LibraryAlbum) -> MediaCard {
        MediaCard(id: album.id, title: album.title, subtitle: album.artist.nilIfEmpty, artwork: artwork(album.artwork), isExplicit: album.isExplicit, route: albumRoute(album.id, catalogID: album.catalogID))
    }

    static func card(_ artist: LibraryArtist) -> MediaCard {
        MediaCard(id: artist.id, title: artist.name, artwork: artwork(artist.artwork), shape: .circle, route: .artist(id: artist.id, library: true))
    }

    static func card(_ playlist: LibraryPlaylist) -> MediaCard {
        MediaCard(id: playlist.id, title: playlist.name, subtitle: playlist.curator?.nilIfEmpty, artwork: artwork(playlist.artwork), route: playlistRoute(playlist.id, catalogID: playlist.catalogID), motion: MotionSource(.playlist, catalogID: playlist.catalogID))
    }

    /// `showsArtwork` es `false` dentro de un álbum, donde todas comparten carátula.
    static func track(_ song: LibrarySong, showsArtwork: Bool, showsNumber: Bool) -> TrackRow {
        TrackRow(
            id: song.id, number: showsNumber ? song.trackNumber : nil, title: song.title, artist: song.artist, album: song.album,
            durationMs: song.durationInMillis, artwork: showsArtwork ? artwork(song.artwork) : nil, isExplicit: song.isExplicit, isPlayable: song.isPlayable,
            isVideo: song.playParameters?.kind == "musicVideo", place: AlbumPlace(disc: song.discNumber, track: song.trackNumber), genre: song.genre?.nilIfEmpty
        )
    }

    // MARK: Páginas

    /// Quién firma un álbum o una canción. La biblioteca lo guarda solo por su nombre, así que se busca entre los
    /// artistas de sus canciones. Vacío si no es ninguno de ellos, como en las recopilaciones.
    ///
    /// - Parameters:
    ///   - artists: los de las canciones del álbum, o los de la canción.
    ///   - known: los de la biblioteca que se llaman como la firma o como una parte de ella.
    static func artists(signing signature: String, among artists: [LibraryArtist], known: [LibraryArtist]) -> [LibraryArtist] {
        guard let whole = artists.first(where: { isSame($0.name, signature) }) else {
            return artists.filter { signature.range(ofName: $0.name) != nil }
        }
        // En la biblioteca, «A y B» es un artista más, con el número de catálogo de A. Solo se separa
        // si A está también suelto con ese mismo número: si no, puede ser el nombre de un grupo.
        let parts = known.filter { !isSame($0.name, signature) && $0.catalogID != nil && signature.range(ofName: $0.name) != nil }
        guard let main = parts.first(where: { $0.catalogID == whole.catalogID }) else { return [whole] }
        return [main] + parts.filter { $0.id != main.id && $0.catalogID != main.catalogID }
    }

    /// Lo mismo, buscando en la biblioteca los que se llaman como cada parte de la firma.
    static func artists(signing signature: String, among artists: [LibraryArtist], in library: LibraryStore) throws -> [ArtistLink] {
        let names = names(in: signature)
        let known = names.count > 1 ? try library.artists(named: names) : []
        return self.artists(signing: signature, among: artists, known: known).map { ArtistLink(name: $0.name, route: route($0)) }
    }

    private static func isSame(_ name: String, _ other: String) -> Bool {
        !name.isEmpty && name.localizedCaseInsensitiveCompare(other) == .orderedSame
    }

    /// Los nombres que puede haber en una firma: «A, B y C» son tres.
    static func names(in signature: String) -> [String] {
        [", ", " & ", " y ", " and ", " e "].reduce([signature]) { pieces, separator in
            pieces.flatMap { $0.components(separatedBy: separator) }
        }
    }

    /// Página de un artista desde un álbum de la biblioteca: la del catálogo si se sabe cuál es, y
    /// si no la de sus álbumes guardados.
    static func route(_ artist: LibraryArtist) -> Route {
        artist.catalogID.map { .artist(id: $0, library: false) } ?? .artist(id: artist.id, library: true)
    }

    static func album(_ album: LibraryAlbum, artists: [ArtistLink] = [], notes: String?, tracks: [LibrarySong]) -> PageContent {
        let rows = tracks.map { track($0, showsArtwork: false, showsNumber: true) }
        let header = DetailHeader(
            title: album.title,
            subtitle: album.artist.nilIfEmpty,
            artists: artists,
            caption: caption(album),
            artwork: artwork(album.artwork),
            description: DisplayMapper.plainText(notes),
            footnote: DisplayMapper.footnote(rows),
            motion: MotionSource(.album, catalogID: album.catalogID),
            hasAllTracks: rows.count >= album.trackCount ?? 0
        )
        return .detail(header, tracks: rows, more: [])
    }

    /// Sus álbumes, lo último primero, con sus canciones. De un álbum suyo salen todas, también en las que solo
    /// toca otro; de uno ajeno, como un recopilatorio, las suyas.
    static func artist(_ artist: LibraryArtist, in library: LibraryStore) throws -> SavedArtist {
        let songs = try library.songs(ofArtist: artist.id), byAlbum = Dictionary(grouping: songs) { $0.albumID ?? "" }
        let saved = try library.albums(ofArtist: artist.id)
        var albums = try saved.map { album in
            let tracks = isSame(album.artist, artist.name) ? try library.tracks(ofAlbum: album.id) : byAlbum[album.id] ?? []
            return SavedArtist.Album(card: card(album), caption: caption(album), tracks: rows(tracks))
        }
        // Las que Apple da sin decir de qué álbum son: contarlas y no enseñarlas sería peor.
        let known = Set(saved.map(\.id)), loose = songs.filter { !known.contains($0.albumID ?? "") }
        let titles = loose.map { $0.album ?? "" }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        for title in titles {
            let tracks = loose.filter { ($0.album ?? "") == title }
            let card = MediaCard(id: "sin-album:" + title, title: title.nilIfEmpty ?? Strings.text("artist.otherSongs"), artwork: artwork(tracks.first?.artwork))
            albums.append(.init(card: card, tracks: rows(tracks)))
        }
        // Con la página del catálogo, el menú sabe ir a ella, compartirla y marcarlo como favorito.
        let shown = MediaCard(id: artist.catalogID ?? artist.id, title: artist.name, artwork: artwork(artist.artwork), shape: .circle, route: route(artist))
        return SavedArtist(card: shown, summary: summary(albums), albums: albums)
    }

    private static func rows(_ songs: [LibrarySong]) -> [TrackRow] { songs.map { track($0, showsArtwork: true, showsNumber: true) } }

    /// «19 álbumes, 207 canciones». Sin las canciones, que pueden no haber llegado, solo los álbumes. Las canciones
    /// sueltas van en un grupo sin página: cuentan como canciones, pero el grupo no es un álbum.
    static func summary(_ groups: [SavedArtist.Album]) -> String {
        let songs = groups.reduce(0) { $0 + $1.tracks.count }, albums = groups.count { $0.card.route != nil }
        return [albums == 0 && songs > 0 ? nil : Strings.count("count.albums", albums), songs == 0 ? nil : Strings.count("count.songs", songs)].compactMap(\.self).joined(separator: ", ")
    }

    private static func caption(_ album: LibraryAlbum) -> String? {
        [album.genre, album.releaseYear.map(String.init)].compactMap(\.self).joined(separator: " · ").nilIfEmpty
    }

    static func playlist(_ playlist: LibraryPlaylist, tracks: [LibraryPlaylistTrack]) -> PageContent {
        let rows = tracks.map { track($0.song, showsArtwork: true, showsNumber: false) }.countingRepeats()
        let header = DetailHeader(
            title: playlist.name,
            subtitle: playlist.curator?.nilIfEmpty,
            artwork: artwork(playlist.artwork),
            description: DisplayMapper.plainText(playlist.description),
            // Con solo las primeras pistas, el total y la duración serían falsos.
            footnote: rows.count == playlist.trackCount ? DisplayMapper.footnote(rows) : nil,
            motion: MotionSource(.playlist, catalogID: playlist.catalogID),
            hasAllTracks: rows.count == playlist.trackCount
        )
        return .detail(header, tracks: rows, more: [])
    }

    /// Álbumes y playlists mezclados, lo último añadido primero, como la lista que da Apple.
    static func recentlyAdded(albums: [LibraryAlbum], playlists: [LibraryPlaylist], limit: Int) -> [MediaCard] {
        let all = albums.map { (date: $0.dateAdded, card: card($0)) } + playlists.map { (date: $0.dateAdded, card: card($0)) }
        // Los empates conservan el orden de llegada: `sorted` es estable.
        return all.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }.prefix(limit).map(\.card)
    }

    /// Saca de su sitio la playlist de favoritas y la pone la primera, con su marca.
    static func favoritesFirst(_ playlists: [SidebarPlaylist], ids: Set<String>) -> [SidebarPlaylist] {
        guard !ids.isEmpty else { return playlists }
        var favorites: [SidebarPlaylist] = []
        func rest(of playlists: [SidebarPlaylist]) -> [SidebarPlaylist] {
            playlists.compactMap { playlist in
                var playlist = playlist
                if ids.contains(playlist.id) {
                    playlist.isFavorites = true
                    favorites.append(playlist)
                    return nil
                }
                playlist.children = rest(of: playlist.children)
                return playlist
            }
        }
        let others = rest(of: playlists)
        return favorites + others
    }

    /// Todas las playlists en el orden de la barra lateral. Las de una carpeta van donde esté la carpeta.
    static func cards(_ nodes: [LibraryPlaylistNode]) -> [MediaCard] {
        nodes.flatMap { node in
            switch node {
            case .playlist(let playlist): [card(playlist)]
            case .folder(_, _, let children): cards(children)
            }
        }
    }

    /// Algo que se acaba de fijar, mientras no lo manda Apple.
    static func pin(_ pin: LibraryPinRecord) -> SidebarPin? {
        let card = card(pin)
        guard let route = card.route ?? pin.albumID.map({ .album(id: $0, library: true) }) else { return nil }
        var track: TrackRow?
        if case .track(let row) = card.playable { track = row }
        return SidebarPin(id: pin.id, title: pin.title, artwork: card.artwork, shape: card.shape, route: route, track: track)
    }

    static func card(_ pin: LibraryPinRecord) -> MediaCard {
        let route: Route? = switch pin.kind {
        case .song: nil
        case .album: .album(id: pin.id, library: true)
        case .playlist: .playlist(id: pin.id, library: true)
        case .artist: .artist(id: pin.id, library: true)
        }
        let artwork = artwork(pin.artwork)
        let track = TrackRow(id: pin.id, title: pin.title, artist: pin.subtitle ?? "", artwork: artwork, albumRoute: pin.albumID.map { .album(id: $0, library: true) })
        return MediaCard(id: pin.id, title: pin.title, subtitle: pin.subtitle, artwork: artwork, shape: pin.kind == .artist ? .circle : .square, route: route, playable: pin.kind == .song ? .track(track) : nil)
    }

    static func sidebar(_ nodes: [LibraryPlaylistNode]) -> [SidebarPlaylist] {
        nodes.map { node in
            switch node {
            case .playlist(let playlist): SidebarPlaylist(id: playlist.id, name: playlist.name, route: playlistRoute(playlist.id, catalogID: playlist.catalogID), artwork: artwork(playlist.artwork), canEdit: playlist.canEdit)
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
