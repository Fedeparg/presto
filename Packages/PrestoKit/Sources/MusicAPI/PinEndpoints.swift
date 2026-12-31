import Foundation

// Fijados de la barra lateral. No están documentados: las formas salen del cliente web y se
// comprobaron con la API real el 31-12-2026 fijando, moviendo y desfijando una playlist. Con otros
// tipos, y al pasar del tope, no se han probado.

/// Sitio de algo fijado. Para mover un fijado hay que decir detrás de cuál va, y Apple los
/// distingue por este código: con el identificador del elemento contesta 500.
public struct LibraryPinPosition: Decodable, Sendable, Hashable, Identifiable {
    /// Identificador de biblioteca de lo fijado.
    public let id: String
    public let position: String

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        id = try container.decode(String.self, forKey: "id")
        guard let position = Fields(container: container).nested("meta").nested("libraryPin").text("positionUUID") else {
            throw DecodingError.dataCorruptedError(forKey: "meta", in: container, debugDescription: "fijado sin sitio")
        }
        self.position = position
    }
}

extension APIRequest where Response == Page<LibraryPinPosition> {
    /// El sitio de cada fijado, en su orden. Se pide justo antes de mover uno.
    public static var libraryPinPositions: Self {
        Self(path: APIPath.library("pins"), parameters: ["limit": "25", "meta": "libraryPin"])
    }
}

/// No caben más fijados. No se ha fijado nada.
public struct PinLimitReached: Error, Sendable, Hashable {
    /// Los que admite Apple, según su cliente web.
    public static let maximum = 6

    public init() {}
}

extension APIWriteRequest where Response == NoContent {
    /// Fija algo de la biblioteca, al final. `id` es el de biblioteca (`i.…`, `l.…`, `p.…`, `r.…`).
    /// Lanza `PinLimitReached` si ya no caben más.
    public static func pin(id: String) -> Self {
        Self(.post, path: APIPath.library("pins", id))
    }

    public static func unpin(id: String) -> Self {
        Self(.delete, path: APIPath.library("pins", id))
    }

    /// Cambia de sitio algo ya fijado: detrás del fijado que se diga, o el primero si es `nil`.
    public static func movePin(id: String, after previous: LibraryPinPosition?) -> Self {
        Self(.post, path: APIPath.library("pins", id), parameters: ["after": previous?.position ?? "top"])
    }
}

extension APIWriteRequest {
    /// Lo que significa un rechazo de Apple para esta petición en concreto. El código `40000` es el
    /// de cualquier petición mal hecha: solo al fijar algo nuevo quiere decir que no caben más.
    func meaning(of error: MusicAPIError) -> any Error {
        guard method == .post, path.hasPrefix(APIPath.library("pins") + "/"), parameters.allSatisfy({ $0.name != "after" }),
              case .http(_, let detail?) = error, detail.code == "40000" || detail.status == "40000" else { return error }
        return PinLimitReached()
    }
}
