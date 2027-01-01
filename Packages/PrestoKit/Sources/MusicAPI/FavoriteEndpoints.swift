import Foundation

/// Cómo ha valorado el usuario algo. Apple solo devuelve lo que tiene valoración: lo que falta en la
/// respuesta no la tiene.
public struct Rating: Decodable, Sendable, Hashable, Identifiable {
    /// El mismo identificador que se preguntó.
    public let id: String
    /// 1: favorito. -1: «sugerir menos».
    public let value: Int

    public var isFavorite: Bool { value == 1 }
    public var isSuggestedLess: Bool { value == -1 }

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder)
        id = resource.id
        value = resource.attributes("value") ?? 0
    }
}

private struct RatingBody: Encodable {
    struct Attributes: Encodable { var value: Int }

    var type = "rating"
    var attributes: Attributes
}

extension APIWriteRequest where Response == Page<Rating> {
    /// «Sugerir menos». No mete nada en la biblioteca: comprobado con canciones del catálogo que no
    /// eran favoritas. Los álbumes y las playlists, según la documentación de Apple. Se quita con `removeRating`.
    public static func suggestLess(_ type: LibraryItemType, id: String, isLibraryID: Bool = false) -> Self {
        Self(.put, path: APIPath.rating(type, id: id, isLibraryID: isLibraryID), body: RatingBody(attributes: .init(value: -1)))
    }
}

extension APIWriteRequest where Response == NoContent {
    /// Deja algo sin valoración: deshace «Sugerir menos».
    public static func removeRating(_ type: LibraryItemType, id: String, isLibraryID: Bool = false) -> Self {
        Self(.delete, path: APIPath.rating(type, id: id, isLibraryID: isLibraryID))
    }
}

private extension APIPath {
    static func rating(_ type: LibraryItemType, id: String, isLibraryID: Bool) -> String {
        ratings((isLibraryID ? "library-" : "") + type.rawValue, id)
    }
}

extension APIRequest where Response == Page<Rating> {
    /// Cuántos se pueden preguntar a la vez. Con 300 contesta bien (comprobado); más, sin probar.
    public static var maximumRatings: Int { 300 }

    /// Cuáles de estos son favoritos. Con los artistas solo valen identificadores de catálogo: a los
    /// de biblioteca (`library-artists`) Apple responde 400 (comprobado).
    public static func ratings(_ type: LibraryItemType, ids: [String], isLibraryIDs: Bool = false) -> Self {
        Self(path: APIPath.ratings((isLibraryIDs ? "library-" : "") + type.rawValue), parameters: ["ids": ids.joined(separator: ",")])
    }
}
