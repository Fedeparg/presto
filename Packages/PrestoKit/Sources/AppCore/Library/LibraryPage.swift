import LibrarySync
import PrestoUI
import Store

/// Cómo se monta una pantalla con lo guardado en la biblioteca local. Es a SQLite lo que
/// `PageRecipe` es a la API.
struct LibraryPage: Sendable {
    /// Listas que tienen que estar enteras. Mientras dura la lectura inicial la pantalla sale de la
    /// API: una lista a medias, por orden alfabético, daría un salto con cada página que llega.
    let requires: Set<LibraryKind>
    /// Cambios de la biblioteca que obligan a leerla otra vez.
    let dependsOn: Set<LibraryChange>
    /// Cuántos elementos bastan para el primer fotograma. `nil`: se lee entera de una vez.
    var firstLimit: Int?
    /// Playlist cuyas pistas hay que comprobar con Apple al abrirla.
    var playlistID: String?
    /// `nil` si no está en la biblioteca. El segundo parámetro es el máximo de elementos.
    let read: @Sendable (LibraryStore, Int?) throws -> PageContent?

    private static let recentlyAddedLimit = 100
    private static let searchPrefix = "library-search:"
    private static let searchAlbumsPrefix = "library-search-albums:"
    private static let searchArtistsPrefix = "library-search-artists:"
    private static let searchPlaylistsPrefix = "library-search-playlists:"
    /// Elementos como mucho en las páginas de lo encontrado.
    static let searchLimit = 500

    /// Todas las canciones de la biblioteca que casan con lo buscado. Es la cola de las que se
    /// reproducen desde el buscador y su «Ver todo».
    static func searchRoute(term: String) -> Route { .shelf(id: searchPrefix + term, title: term) }
    /// «Ver todo» de los demás tipos.
    static func searchAlbumsRoute(term: String) -> Route { .shelf(id: searchAlbumsPrefix + term, title: term) }
    static func searchArtistsRoute(term: String) -> Route { .shelf(id: searchArtistsPrefix + term, title: term) }
    static func searchPlaylistsRoute(term: String) -> Route { .shelf(id: searchPlaylistsPrefix + term, title: term) }

    /// `nil` si la ruta no es de la biblioteca.
    init?(_ route: Route) {
        switch route {
        case .recentlyAdded:
            let title = Strings.text("page.recentlyAdded"), limit = Self.recentlyAddedLimit
            self.init(requires: [.albums, .playlists], dependsOn: [.albums, .songs, .playlists]) { library, _ in
                .grid(title: title, LibraryMapper.recentlyAdded(albums: try library.recentlyAddedAlbums(limit: limit), playlists: try library.recentlyAddedPlaylists(limit: limit), limit: limit))
            }
        case .libraryAlbums:
            let title = Strings.text("page.albums")
            // Un álbum sin canciones no sale: también depende de ellas.
            self.init(requires: [.albums], dependsOn: [.albums, .songs], firstLimit: 100) { library, limit in
                .grid(title: title, try library.albums(limit: limit).map(LibraryMapper.card))
            }
        case .libraryArtists:
            let title = Strings.text("page.artists")
            // Un artista sin nada suyo en la biblioteca no sale: también depende de lo que haya.
            self.init(requires: [.artists], dependsOn: [.artists, .albums, .songs]) { library, _ in
                .grid(title: title, try library.artists().map(LibraryMapper.card))
            }
        case .librarySongs:
            let title = Strings.text("page.songs")
            // Leer y traducir unas 3.000 cuesta unos 10 ms; las 100 primeras, menos de uno.
            self.init(requires: [.songs], dependsOn: [.songs], firstLimit: 100) { library, limit in
                .tracks(title: title, try library.songs(limit: limit).map { LibraryMapper.track($0, showsArtwork: true, showsNumber: false) })
            }
        case .libraryPlaylists:
            let title = Strings.text("page.allPlaylists")
            self.init(requires: [.playlists], dependsOn: [.playlists]) { library, _ in
                .grid(title: title, LibraryMapper.cards(try library.playlistTree()))
            }
        case .album(let id, library: true):
            // Las canciones llegan después que los álbumes: sin pistas todavía, se piden a la API.
            self.init(requires: [.songs], dependsOn: [.albums, .songs]) { library, _ in
                guard let album = try library.album(id: id) else { return nil }
                let tracks = try library.tracks(ofAlbum: id)
                guard !tracks.isEmpty else { return nil }
                let artists = try Set(tracks.compactMap(\.artistID)).sorted().compactMap { try library.artist(id: $0) }
                return LibraryMapper.album(album, artists: try LibraryMapper.artists(signing: album.artist, among: artists, in: library), notes: try library.notes(ofAlbum: id), tracks: tracks)
            }
        case .playlist(let id, library: true):
            self.init(requires: [], dependsOn: [.playlists, .playlist(id: id)], firstLimit: 100, playlistID: id) { library, limit in
                guard let playlist = try library.playlist(id: id), playlist.trackCount != nil else { return nil }
                return LibraryMapper.playlist(playlist, tracks: try library.tracks(ofPlaylist: id, limit: limit))
            }
        case .artist(let id, library: true):
            self.init(requires: [.artists, .albums, .songs], dependsOn: [.artists, .albums, .songs]) { library, _ in
                guard let artist = try library.artist(id: id) else { return nil }
                return .grid(title: artist.name, try library.albums(ofArtist: id).map(LibraryMapper.card))
            }
        case .shelf(let id, let title) where id.hasPrefix(Self.searchPrefix):
            let term = String(id.dropFirst(Self.searchPrefix.count))
            // Sin requisitos: como el buscador, enseña lo que haya guardado, aunque falte por leer.
            self.init(requires: [], dependsOn: [.songs]) { library, _ in
                .tracks(title: title, try library.search(term, limitPerKind: Self.searchLimit).songs.map { LibraryMapper.track($0, showsArtwork: true, showsNumber: false) })
            }
        case .shelf(let id, let title) where id.hasPrefix(Self.searchAlbumsPrefix):
            self.init(foundIn: [.albums, .songs], title: title, term: id.dropFirst(Self.searchAlbumsPrefix.count)) { $0.albums.map(LibraryMapper.card) }
        case .shelf(let id, let title) where id.hasPrefix(Self.searchArtistsPrefix):
            self.init(foundIn: [.artists, .albums, .songs], title: title, term: id.dropFirst(Self.searchArtistsPrefix.count)) { $0.artists.map(LibraryMapper.card) }
        case .shelf(let id, let title) where id.hasPrefix(Self.searchPlaylistsPrefix):
            self.init(foundIn: [.playlists], title: title, term: id.dropFirst(Self.searchPlaylistsPrefix.count)) { $0.playlists.map(LibraryMapper.card) }
        default:
            return nil
        }
    }

    /// Las tarjetas de un tipo que casan con lo buscado.
    private init(foundIn changes: Set<LibraryChange>, title: String, term: Substring, cards: @escaping @Sendable (LibrarySearchResults) -> [MediaCard]) {
        let term = String(term)
        self.init(requires: [], dependsOn: changes) { library, _ in
            .grid(title: title, cards(try library.search(term, limitPerKind: Self.searchLimit)))
        }
    }

    private init(
        requires: Set<LibraryKind>, dependsOn: Set<LibraryChange>, firstLimit: Int? = nil, playlistID: String? = nil,
        read: @escaping @Sendable (LibraryStore, Int?) throws -> PageContent?
    ) {
        self.requires = requires
        self.dependsOn = dependsOn
        self.firstLimit = firstLimit
        self.playlistID = playlistID
        self.read = read
    }

    /// Lo que se puede enseñar ya. `nil` si falta por leer de Apple o no está en la biblioteca.
    func content(from library: LibraryStore, limit: Int? = nil) throws -> PageContent? {
        try library.isComplete(requires) ? try read(library, limit) : nil
    }
}
