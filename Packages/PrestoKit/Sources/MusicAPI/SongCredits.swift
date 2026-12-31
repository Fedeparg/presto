import Foundation

/// Un grupo de los créditos de una canción: quien la interpreta, quien la escribe o quien la produce.
///
/// No está documentado: la forma se vio en la API real el 31-12-2026.
public struct CreditGroup: Decodable, Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        case performers, writers, production
        /// Un grupo que Presto no conoce: se puede enseñar con su `title`.
        case other(String)

        init(_ name: String) {
            self = switch name {
            case "performer": .performers
            case "composer-and-lyrics": .writers
            case "production-and-engineering": .production
            default: .other(name)
            }
        }
    }

    /// Alguien que sale en los créditos.
    public struct Person: Decodable, Sendable, Hashable, Identifiable {
        /// Propio de los créditos: no es el de un artista del catálogo.
        public let id: String
        public let name: String
        /// Lo que hizo, ya en el idioma de la petición.
        public let roles: [String]
        public let artwork: Artwork?

        public init(from decoder: any Decoder) throws {
            let resource = try ResourceEnvelope(from: decoder)
            guard let name = resource.attributes.text("name") else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "crédito sin nombre"))
            }
            id = resource.id
            self.name = name
            roles = resource.attributes("roleNames") ?? []
            artwork = resource.attributes("artwork")
        }
    }

    public let id: String
    public let kind: Kind
    /// Título de Apple, en el idioma de la petición y en mayúsculas.
    public let title: String?
    public let people: [Person]

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder)
        id = resource.id
        kind = Kind(resource.attributes("kind") ?? "")
        title = resource.attributes.text("title")
        people = (resource.relationships("credit-artists") as Page<Person>?)?.data ?? []
    }
}

extension APIRequest where Response == Page<CreditGroup> {
    /// Créditos de una canción del catálogo. Solo lectura, y sin token de usuario: Apple contesta lo
    /// mismo con él y sin él. Sin créditos se espera una lista vacía o un 404, pero no se ha visto
    /// ninguna canción que no los tuviera.
    public static func songCredits(catalogID: String) -> Self {
        Self(path: APIPath.catalog("songs", catalogID, "credits"))
    }
}
