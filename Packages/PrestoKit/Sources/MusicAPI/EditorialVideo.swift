import Foundation

/// Vídeos editoriales de un álbum, una playlist o un artista: sus carátulas en movimiento.
///
/// Apple los manda en `editorialVideo`, un diccionario con una entrada por hueco. Solo llega si se
/// pide con `extend=editorialVideo`, y muchos recursos no lo tienen.
public struct EditorialVideos: Decodable, Sendable, Hashable, Identifiable {
    /// Hueco para el que está hecho el vídeo. Varios huecos suelen compartir el mismo.
    public enum Slot: String, Sendable, Hashable, CaseIterable {
        /// Cabecera de un álbum o una playlist.
        case detailSquare = "motionDetailSquare"
        case square = "motionSquareVideo1x1"
        /// Tarjetas verticales de Inicio.
        case tall = "motionTallVideo3x4"
        /// Cabecera de un artista.
        case artistFullscreen = "motionArtistFullscreen16x9"
        case artistWide = "motionArtistWide16x9"
        case artistSquare = "motionArtistSquare1x1"
    }

    public let id: String
    public let type: ResourceType
    /// Lista HLS de cada hueco, con todas sus resoluciones. Sin cifrar y sin sonido.
    public let playlists: [Slot: URL]

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.albums, .playlists, .artists, .stations])
        id = resource.id
        type = resource.type
        let videos = resource.attributes.nested("editorialVideo")
        playlists = Slot.allCases.reduce(into: [:]) { found, slot in
            guard let text = videos.nested(JSONKey(stringValue: slot.rawValue)).text("video"),
                  let url = URL(string: text), url.scheme == "https" else { return }
            found[slot] = url
        }
    }

    /// El vídeo de la cabecera de su página, con los huecos en el orden que usa la web de Apple.
    public var header: URL? {
        let slots: [Slot] = type == .artists ? [.artistFullscreen, .artistWide] : [.detailSquare, .square]
        return slots.lazy.compactMap { playlists[$0] }.first
    }

    /// El de una tarjeta vertical. Si no lo hay, el de la cabecera, que se recorta al hueco.
    public var tallCard: URL? { playlists[.tall] ?? header }
}

extension APIRequest where Response == Page<EditorialVideos> {
    /// Solo los vídeos de un recurso del catálogo: `albums`, `playlists` o `artists`.
    ///
    /// Va aparte de la petición de la página a propósito: así esta no engorda, no cambia su clave
    /// de caché y no se pide nada si las carátulas animadas están apagadas.
    public static func editorialVideos(_ type: ResourceType, id: String) -> Self {
        Self(path: APIPath.catalog(type.rawValue, id), parameters: [
            "platform": "web", "omit[resource]": "autos",
            "extend": "editorialVideo", "fields[\(type.rawValue)]": "editorialVideo",
        ])
    }

    /// Los identificadores que Apple admite en una petición. Con uno más responde 400.
    public static var editorialVideosLimit: Int { 100 }

    /// Lo mismo para muchos `albums` o `playlists` a la vez. Los que no tienen vídeo no vienen en la respuesta.
    public static func editorialVideos(_ type: ResourceType, ids: [String]) -> Self {
        Self(path: APIPath.catalog(type.rawValue), parameters: [
            "platform": "web", "omit[resource]": "autos", "ids": ids.joined(separator: ","),
            "extend": "editorialVideo", "fields[\(type.rawValue)]": "editorialVideo",
        ])
    }
}
