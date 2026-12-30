/// Documento de letra tal como llega. Solo sirve para tipar las peticiones: quien quiere la
/// letra analiza los bytes de la respuesta con `LyricsParser`, del módulo `Lyrics`.
public struct LyricsResource: Decodable, Sendable, Hashable {
    public let id: String
}

extension APIRequest where Response == Page<LyricsResource> {
    /// Letra con tiempos por palabra o sílaba. Si la canción no los tiene, Apple devuelve por
    /// aquí la letra por línea o la estática. Solo admite identificadores de catálogo.
    public static func syllableLyrics(songID: String) -> Self {
        Self(path: APIPath.catalog("songs", songID, "syllable-lyrics"))
    }

    /// Letra sin sílabas, para cuando la petición anterior no tiene nada.
    public static func lyrics(songID: String) -> Self {
        Self(path: APIPath.catalog("songs", songID, "lyrics"))
    }
}

extension APIRequest where Response == Page<Song> {
    /// Canción del catálogo que corresponde a una de la biblioteca (`i.…`). Vacía o 404 si la
    /// canción no está en el catálogo (subida por el usuario, por ejemplo).
    public static func librarySongCatalog(id: String) -> Self {
        Self(path: APIPath.library("songs", id, "catalog"))
    }
}
