import Foundation

/// Documento de letra tal como llega. Solo sirve para tipar las peticiones: quien quiere la
/// letra analiza los bytes de la respuesta con `LyricsParser`, del módulo `Lyrics`.
public struct LyricsResource: Decodable, Sendable, Hashable {
    public let id: String
}

extension APIRequest where Response == Page<LyricsResource> {
    /// Letra con tiempos por palabra o sílaba. Si la canción no los tiene, Apple devuelve por
    /// aquí la letra por línea o la estática. Solo admite identificadores de catálogo.
    ///
    /// Con `language` llegan también, si Apple las tiene, la traducción a ese idioma y la pronunciación en
    /// su alfabeto. Cuáles hay solo se sabe al pedirlas.
    public static func syllableLyrics(songID: String, language: String? = nil) -> Self {
        var parameters: [String: String] = [:]
        if let language {
            let parts = Locale.Language(identifier: language)
            parameters = ["extend": "ttmlLocalizations", "l[lyrics]": language]
            // El alfabeto sale aunque el idioma no lo diga: `ja` da `Jpan`.
            if let code = parts.languageCode?.identifier, let script = parts.script?.identifier {
                parameters["l[script]"] = "\(code)-\(script)"
            }
        }
        return Self(path: APIPath.catalog("songs", songID, "syllable-lyrics"), parameters: parameters)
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
