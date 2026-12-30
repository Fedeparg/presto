import Foundation

// Peticiones de la sincronización de la biblioteca. Las listas van de lo más reciente a lo más
// antiguo: es el único orden que coloca lo nuevo en un sitio conocido.

public enum LibrarySyncLimits {
    /// Con 101 elementos por página, Apple responde HTTP 400.
    public static let pageSize = 100
}

private func window(limit: Int, offset: Int, _ extra: [String: String]) -> [String: String] {
    extra.merging(["limit": String(limit), "offset": String(offset)]) { $1 }
}

extension APIRequest where Response == Page<Album> {
    /// Página de álbumes. Del catálogo solo interesan el identificador, que viene siempre, y lo que
    /// la biblioteca no da: el color de fondo de la carátula, la marca de explícito y la reseña.
    public static func librarySyncAlbums(limit: Int = LibrarySyncLimits.pageSize, offset: Int = 0) -> Self {
        Self(path: APIPath.library("albums"), parameters: window(limit: limit, offset: offset, [
            "sort": "-dateAdded", "include": "catalog", "fields[albums]": "artwork,contentRating,editorialNotes,releaseDate",
        ]))
    }

    /// Total y álbum más reciente, para saber si hay cambios.
    public static var libraryNewestAlbum: Self {
        Self(path: APIPath.library("albums"), parameters: ["sort": "-dateAdded", "limit": "1"])
    }
}

extension APIRequest where Response == Page<Song> {
    /// Página de canciones con los identificadores de su álbum y sus artistas de la biblioteca.
    public static func librarySyncSongs(limit: Int = LibrarySyncLimits.pageSize, offset: Int = 0) -> Self {
        Self(path: APIPath.library("songs"), parameters: window(limit: limit, offset: offset, [
            "sort": "-dateAdded", "include": "albums,artists", "fields[library-albums]": "name", "fields[library-artists]": "name",
        ]))
    }

    /// Total y canción más reciente, para saber si hay cambios.
    public static var libraryNewestSong: Self {
        Self(path: APIPath.library("songs"), parameters: ["sort": "-dateAdded", "limit": "1"])
    }
}

extension APIRequest where Response == Page<Artist> {
    /// Página de artistas con su foto, que está en el catálogo. No admiten orden por fecha.
    ///
    /// Sin `omit`, cada artista del catálogo trae la lista de todos sus álbumes: 282 KB por página y
    /// 955 ms, frente a 71 KB y 421 ms.
    public static func librarySyncArtists(limit: Int = LibrarySyncLimits.pageSize, offset: Int = 0) -> Self {
        Self(path: APIPath.library("artists"), parameters: window(limit: limit, offset: offset, [
            "sort": "name", "include": "catalog", "fields[artists]": "artwork", "omit[resource:artists]": "relationships",
        ]))
    }

    /// Un artista de la biblioteca con sus álbumes de la biblioteca.
    public static func libraryArtist(id: String) -> Self {
        Self(path: APIPath.library("artists", id), parameters: ["include": "albums"])
    }
}

extension APIRequest where Response == Page<Recommendation> {
    /// Las recomendaciones en su versión más corta (36 KB en vez de 233), que basta para encontrar la
    /// emisora personal: su identificador, `ra.u-…`, es distinto en cada cuenta.
    public static var personalStationHint: Self {
        Self(path: "/v1/me/recommendations", parameters: [
            "fields[personal-recommendation]": "kind", "fields[stations]": "name", "fields[albums]": "name", "fields[playlists]": "name",
        ])
    }
}

extension Page where Element == Recommendation {
    /// Identificador de la emisora personal, si está entre las recomendaciones.
    public var personalStationID: String? {
        data.lazy.flatMap { $0.contents?.data ?? [] }.compactMap { resource in
            if case .station(let station) = resource, station.id.hasPrefix("ra.u-") { station.id } else { nil }
        }.first
    }
}

extension APIRequest where Response == Page<Playlist> {
    /// Playlists sin carátula ni descripción: lo justo para ver si alguna ha cambiado. Con carátula,
    /// la respuesta es distinta cada vez.
    public static func libraryPlaylistRevisions(limit: Int = LibrarySyncLimits.pageSize, offset: Int = 0) -> Self {
        Self(path: APIPath.library("playlists"), parameters: window(limit: limit, offset: offset, [
            "fields[library-playlists]": "name,lastModifiedDate,dateAdded,canEdit,playParams",
        ]))
    }

    /// Solo las marcas de cada playlist, para saber cuál es la de favoritas (`Playlist.isFavorites`).
    /// Sin `extend`, Apple no las manda.
    public static func libraryPlaylistTags(limit: Int = LibrarySyncLimits.pageSize) -> Self {
        Self(path: APIPath.library("playlists"), parameters: [
            "limit": String(limit), "extend[library-playlists]": "tags", "fields[library-playlists]": "tags",
        ])
    }
}
