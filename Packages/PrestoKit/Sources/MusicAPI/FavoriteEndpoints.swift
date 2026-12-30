import Foundation

/// Cómo ha valorado el usuario algo. Apple solo devuelve lo que tiene valoración: lo que falta en la
/// respuesta no la tiene.
public struct Rating: Decodable, Sendable, Hashable, Identifiable {
    /// El mismo identificador que se preguntó.
    public let id: String
    /// 1: favorito. -1: «sugerir menos».
    public let value: Int

    public var isFavorite: Bool { value == 1 }

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder)
        id = resource.id
        value = resource.attributes("value") ?? 0
    }
}

extension APIRequest where Response == Page<Rating> {
    /// Cuántos se pueden preguntar a la vez. Con 300 contesta bien (comprobado); más, sin probar.
    public static var maximumRatings: Int { 300 }

    /// Cuáles de estos son favoritos. Con los artistas solo valen identificadores de catálogo: a los
    /// de biblioteca (`library-artists`) Apple responde 400 (comprobado).
    public static func ratings(_ type: LibraryItemType, ids: [String], isLibraryIDs: Bool = false) -> Self {
        Self(path: "/v1/me/ratings/\(isLibraryIDs ? "library-" : "")\(type.rawValue)", parameters: ["ids": ids.joined(separator: ",")])
    }
}
