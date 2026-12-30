import Foundation

// Peticiones conocidas. Para añadir una: una función estática en la extensión cuyo
// `Response` tenga la forma de la respuesta.

private func query(_ values: [String: String?]) -> [String: String] { values.compactMapValues { $0 } }

private func list(_ values: [String]) -> String? { values.isEmpty ? nil : values.joined(separator: ",") }

private func list(_ types: [ResourceType]) -> String? { list(types.map(\.rawValue)) }

private func page(limit: Int?, offset: Int?, include: [String] = []) -> [String: String] {
    query(["limit": limit.map(String.init), "offset": offset.map(String.init), "include": list(include)])
}

// MARK: - Cuenta e Inicio

extension APIRequest where Response == Page<Storefront> {
    /// Tienda del usuario.
    public static var userStorefront: Self { Self(path: "/v1/me/storefront") }
}

extension APIRequest where Response == Account {
    /// Cuenta con el estado de la suscripción.
    public static var account: Self { Self(path: "/v1/me/account", parameters: ["meta": "subscription"]) }
}

extension APIRequest where Response == Page<Recommendation> {
    /// Filas de Inicio.
    public static func recommendations(limit: Int? = nil) -> Self {
        Self(path: "/v1/me/recommendations", parameters: page(limit: limit, offset: nil))
    }
}

// MARK: - Listas de recursos variados

extension APIRequest where Response == Page<Resource> {
    /// Álbumes, playlists y emisoras escuchados recientemente.
    public static func recentlyPlayed(limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: "/v1/me/recent/played", parameters: page(limit: limit, offset: offset))
    }

    /// Canciones escuchadas recientemente.
    public static func recentlyPlayedTracks(limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: "/v1/me/recent/played/tracks", parameters: page(limit: limit, offset: offset))
    }

    /// Álbumes, playlists y demás añadidos recientemente a la biblioteca.
    public static func libraryRecentlyAdded(limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: APIPath.library("recently-added"), parameters: page(limit: limit, offset: offset))
    }

    /// Playlists y carpetas que hay dentro de una carpeta. Por defecto, la raíz.
    public static func libraryPlaylistFolderChildren(id: String = "p.playlistsroot", limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: APIPath.library("playlist-folders", id, "children"), parameters: page(limit: limit, offset: offset))
    }

    public static func libraryAlbumTracks(id: String, limit: Int? = nil, offset: Int? = nil, include: [String] = []) -> Self {
        Self(path: APIPath.library("albums", id, "tracks"), parameters: page(limit: limit, offset: offset, include: include))
    }

    public static func libraryPlaylistTracks(id: String, limit: Int? = nil, offset: Int? = nil, include: [String] = []) -> Self {
        Self(path: APIPath.library("playlists", id, "tracks"), parameters: page(limit: limit, offset: offset, include: include))
    }

    public static func catalogPlaylistTracks(id: String, limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: APIPath.catalog("playlists", id, "tracks"), parameters: page(limit: limit, offset: offset))
    }

    /// Una sección de la página de un artista, para «Ver todo»: `top-songs`, `singles`…
    public static func catalogArtistView(id: String, view: String, limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: APIPath.catalog("artists", id, "view", view), parameters: page(limit: limit, offset: offset))
    }
}

extension APIRequest where Response == Page<Station> {
    /// Emisoras escuchadas recientemente.
    public static func recentRadioStations(limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: "/v1/me/recent/radio-stations", parameters: page(limit: limit, offset: offset))
    }

    public static func catalogStation(id: String) -> Self {
        Self(path: APIPath.catalog("stations", id))
    }
}

// MARK: - Álbumes

extension APIRequest where Response == Page<Album> {
    public static func libraryAlbums(limit: Int? = nil, offset: Int? = nil, include: [String] = []) -> Self {
        Self(path: APIPath.library("albums"), parameters: page(limit: limit, offset: offset, include: include))
    }

    /// Detalle de un álbum de la biblioteca, con sus canciones.
    public static func libraryAlbum(id: String, include: [String] = ["tracks", "artists", "catalog"]) -> Self {
        Self(path: APIPath.library("albums", id), parameters: query(["include": list(include)]))
    }

    /// Detalle de un álbum del catálogo. Las canciones vienen siempre.
    public static func catalogAlbum(id: String, include: [String] = ["artists"], views: [String] = []) -> Self {
        Self(path: APIPath.catalog("albums", id), parameters: query(["include": list(include), "views": list(views)]))
    }

    /// Todos los álbumes de un artista del catálogo.
    public static func catalogArtistAlbums(id: String, limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: APIPath.catalog("artists", id, "albums"), parameters: page(limit: limit, offset: offset))
    }
}

// MARK: - Canciones

extension APIRequest where Response == Page<Song> {
    public static func librarySongs(limit: Int? = nil, offset: Int? = nil, include: [String] = []) -> Self {
        Self(path: APIPath.library("songs"), parameters: page(limit: limit, offset: offset, include: include))
    }

    public static func catalogSong(id: String, include: [String] = ["albums", "artists"]) -> Self {
        Self(path: APIPath.catalog("songs", id), parameters: query(["include": list(include)]))
    }

    /// Varias canciones del catálogo en una sola petición, en el orden pedido.
    public static func catalogSongs(ids: [String]) -> Self {
        Self(path: APIPath.catalog("songs"), parameters: query(["ids": list(ids)]))
    }
}

// MARK: - Artistas

extension APIRequest where Response == Page<Artist> {
    /// Artistas de la biblioteca. Con `include: ["catalog"]` llegan también sus fotos.
    public static func libraryArtists(limit: Int? = nil, offset: Int? = nil, include: [String] = []) -> Self {
        Self(path: APIPath.library("artists"), parameters: page(limit: limit, offset: offset, include: include))
    }

    public static func catalogArtist(
        id: String,
        views: [String] = ["latest-release", "top-songs", "full-albums", "singles", "featured-playlists", "similar-artists"]
    ) -> Self {
        Self(path: APIPath.catalog("artists", id), parameters: query(["views": list(views)]))
    }
}

// MARK: - Playlists

extension APIRequest where Response == Page<Playlist> {
    public static func libraryPlaylists(limit: Int? = nil, offset: Int? = nil) -> Self {
        Self(path: APIPath.library("playlists"), parameters: page(limit: limit, offset: offset))
    }

    /// Detalle de una playlist de la biblioteca, con su primera página de canciones.
    public static func libraryPlaylist(id: String, include: [String] = ["tracks", "catalog"]) -> Self {
        Self(path: APIPath.library("playlists", id), parameters: query(["include": list(include)]))
    }

    /// Detalle de una playlist del catálogo. Las canciones vienen siempre.
    public static func catalogPlaylist(id: String, include: [String] = ["curator"]) -> Self {
        Self(path: APIPath.catalog("playlists", id), parameters: query(["include": list(include)]))
    }
}

// MARK: - Búsqueda y listas de éxitos

extension APIRequest where Response == SearchResults {
    /// Búsqueda en la biblioteca.
    public static func librarySearch(
        term: String,
        types: [ResourceType] = [.librarySongs, .libraryAlbums, .libraryArtists, .libraryPlaylists],
        limit: Int? = nil,
        offset: Int? = nil
    ) -> Self {
        Self(path: APIPath.library("search"), parameters: page(limit: limit, offset: offset).merging(query(["term": term, "types": list(types)])) { $1 })
    }

    /// Búsqueda en el catálogo, por defecto con los mejores resultados mezclados aparte.
    public static func catalogSearch(
        term: String,
        types: [ResourceType] = [.songs, .albums, .artists, .playlists, .stations],
        limit: Int? = nil,
        offset: Int? = nil,
        topResults: Bool = true
    ) -> Self {
        let extra = query(["term": term, "types": list(types), "with": topResults ? "topResults" : nil])
        return Self(path: APIPath.catalog("search"), parameters: page(limit: limit, offset: offset).merging(extra) { $1 })
    }
}

extension APIRequest where Response == Charts {
    /// Listas de éxitos de la tienda, opcionalmente de un género.
    public static func catalogCharts(
        types: [ResourceType] = [.songs, .albums, .playlists],
        genre: String? = nil,
        limit: Int? = nil,
        offset: Int? = nil
    ) -> Self {
        Self(path: APIPath.catalog("charts"), parameters: page(limit: limit, offset: offset).merging(query(["types": list(types), "genre": genre])) { $1 })
    }
}
