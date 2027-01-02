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
    /// Lo que enseña, si es una sola cosa. Se puede quitar de la biblioteca con la página abierta.
    var item: Item?
    /// `nil` si no está en la biblioteca. El segundo parámetro es el máximo de elementos.
    let read: @Sendable (LibraryStore, Int?) throws -> PageContent?
    /// The beginning of the list in another order. The library has an index for each of these, so only what is shown is read.
    private var readSorted: (@Sendable (LibraryStore, ListSort, Int) throws -> PageContent?)?

    enum Item: Sendable {
        case album(String), artist(String), playlist(String)

        /// La página ya no sale de la biblioteca porque se ha quitado de ella, y no porque falte por leer.
        func isGone(from library: LibraryStore) throws -> Bool {
            switch self {
            case .album, .artist: try library.isComplete([.albums, .artists, .songs])
            case .playlist(let id): try library.isComplete([.playlists]) && library.playlist(id: id) == nil
            }
        }

        /// Lo mismo en el catálogo. Una playlist propia, al borrarla, desaparece también de ahí.
        func catalogRoute(in library: LibraryStore) throws -> Route? {
            switch self {
            case .album(let id): try library.album(id: id)?.catalogID.map { .album(id: $0, library: false) }
            case .artist(let id): try library.artist(id: id)?.catalogID.map { .artist(id: $0, library: false) }
            case .playlist(let id):
                try library.playlist(id: id).flatMap { $0.canEdit ? nil : $0.catalogID }.map { .playlist(id: $0, library: false) }
            }
        }
    }

    /// Playlist cuyas pistas hay que comprobar con Apple al abrirla.
    var playlistID: String? { if case .playlist(let id) = item { id } else { nil } }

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
            readSorted = { library, sort, limit in
                try Self.first(limit, of: .albums(.title), by: sort, in: library, byArtist: { try library.albums(by: .artist, reversed: $0, limit: limit) }, byTitle: { try library.albums(offset: $0, limit: limit) })
                    .map { .grid(title: title, $0.map(LibraryMapper.card)) }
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
            readSorted = { library, sort, limit in
                try Self.first(limit, of: .songs(.title), by: sort, in: library, byArtist: { try library.songs(by: .artist, reversed: $0, limit: limit) }, byTitle: { try library.songs(offset: $0, limit: limit) })
                    .map { .tracks(title: title, $0.map { LibraryMapper.track($0, showsArtwork: true, showsNumber: false) }) }
            }
        case .libraryPlaylists:
            let title = Strings.text("page.allPlaylists")
            self.init(requires: [.playlists], dependsOn: [.playlists]) { library, _ in
                .grid(title: title, LibraryMapper.cards(try library.playlistTree()))
            }
        case .album(let id, library: true):
            // Las canciones llegan después que los álbumes: sin pistas todavía, se piden a la API.
            self.init(requires: [.songs], dependsOn: [.albums, .songs], item: .album(id)) { library, _ in
                guard let album = try library.album(id: id) else { return nil }
                let tracks = try library.tracks(ofAlbum: id)
                guard !tracks.isEmpty else { return nil }
                let artists = try Set(tracks.compactMap(\.artistID)).sorted().compactMap { try library.artist(id: $0) }
                return LibraryMapper.album(album, artists: try LibraryMapper.artists(signing: album.artist, among: artists, in: library), notes: try library.notes(ofAlbum: id), tracks: tracks)
            }
        case .playlist(let id, library: true):
            self.init(requires: [], dependsOn: [.playlists, .playlist(id: id)], firstLimit: 100, item: .playlist(id)) { library, limit in
                guard let playlist = try library.playlist(id: id), playlist.trackCount != nil else { return nil }
                return LibraryMapper.playlist(playlist, tracks: try library.tracks(ofPlaylist: id, limit: limit))
            }
        case .artist(let id, library: true):
            self.init(requires: [.artists, .albums, .songs], dependsOn: [.artists, .albums, .songs], item: .artist(id)) { library, _ in
                guard let artist = try library.artist(id: id) else { return nil }
                // Al quitar lo último suyo, Apple deja de darlo; aquí sigue guardado hasta que se relean los artistas.
                let content = try LibraryMapper.artist(artist, in: library)
                return content.albums.isEmpty ? nil : .libraryArtist(content)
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

    /// Only the orders that come out row for row as the page sorts them: with any other, such as the length, where the library and the page
    /// do not put equals in the same order, some would change places when the rest arrived.
    private static func first<Element>(
        _ limit: Int, of list: LibraryList, by sort: ListSort, in library: LibraryStore, byArtist: (_ isReversed: Bool) throws -> [Element], byTitle: (_ offset: Int) throws -> [Element]
    ) throws -> [Element]? {
        switch sort.field {
        case .artist: try byArtist(sort.isReversed)
        // The page turns the list round, equals included: it is its end.
        case .title: sort.isReversed ? try byTitle(max(0, library.count(of: list) - limit)).reversed() : try byTitle(0)
        case .album, .genre, .time, .favorite, .plays: nil
        }
    }

    /// Las tarjetas de un tipo que casan con lo buscado.
    private init(foundIn changes: Set<LibraryChange>, title: String, term: Substring, cards: @escaping @Sendable (LibrarySearchResults) -> [MediaCard]) {
        let term = String(term)
        self.init(requires: [], dependsOn: changes) { library, _ in
            .grid(title: title, cards(try library.search(term, limitPerKind: Self.searchLimit)))
        }
    }

    init(
        requires: Set<LibraryKind>, dependsOn: Set<LibraryChange>, firstLimit: Int? = nil, item: Item? = nil,
        read: @escaping @Sendable (LibraryStore, Int?) throws -> PageContent?
    ) {
        self.requires = requires
        self.dependsOn = dependsOn
        self.firstLimit = firstLimit
        self.item = item
        self.read = read
    }

    /// Lo que se puede enseñar ya. `nil` si falta por leer de Apple o no está en la biblioteca.
    func content(from library: LibraryStore, limit: Int? = nil) throws -> PageContent? {
        try library.isComplete(requires) ? try read(library, limit) : nil
    }

    func firstRows(from library: LibraryStore, by sort: ListSort) throws -> PageContent? {
        guard let readSorted, let firstLimit, try library.isComplete(requires) else { return nil }
        return try readSorted(library, sort, firstLimit)
    }
}
