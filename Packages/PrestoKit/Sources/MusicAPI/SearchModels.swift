import Foundation

/// Sugerencias mientras se escribe, en el orden en que se enseñan.
public struct SearchSuggestions: Decodable, Sendable, Hashable {
    public enum Suggestion: Decodable, Sendable, Hashable {
        /// Texto con el que buscar y cómo enseñarlo.
        case term(search: String, display: String)
        /// Recurso al que ir directamente.
        case resource(Resource)

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: JSONKey.self)
            switch try container.decode(String.self, forKey: "kind") {
            case "terms":
                let term = try container.decode(String.self, forKey: "searchTerm")
                self = .term(search: term, display: Fields(container: container).text("displayTerm") ?? term)
            case "topResults":
                self = .resource(try container.decode(Resource.self, forKey: "content"))
            default:
                throw DecodingError.dataCorruptedError(forKey: "kind", in: container, debugDescription: "clase no admitida")
            }
        }
    }

    public let suggestions: [Suggestion]
    /// Sugerencias descartadas por no poder decodificarse o ser de una clase desconocida.
    public let droppedCount: Int

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        let results = Fields(container: try container.nestedContainer(keyedBy: JSONKey.self, forKey: "results"))
        let list = results("suggestions", as: LossyArray<Suggestion>.self)
        suggestions = list?.elements ?? []
        droppedCount = list?.dropped ?? 0
    }
}

/// Página inicial de la búsqueda: las categorías que se enseñan antes de escribir nada.
public struct SearchLanding: Decodable, Sendable, Hashable {
    public enum Item: Decodable, Sendable, Hashable, Identifiable {
        /// Categoría o programa. Su página es `APIRequest.curatorPage(id:)`.
        case curator(Curator)
        /// Tarjeta que lleva a otra página: `EditorialItem.link`.
        case link(EditorialItem)

        public init(from decoder: any Decoder) throws {
            let type = try decoder.container(keyedBy: JSONKey.self).decode(String.self, forKey: "type")
            self = ResourceType(rawValue: type) == .editorialItems ? .link(try EditorialItem(from: decoder)) : .curator(try Curator(from: decoder))
        }

        public var id: String {
            switch self {
            case .curator(let value): value.id
            case .link(let value): value.id
            }
        }

        /// Nombre para la tarjeta: el corto («Dance») si lo hay, y no «Apple Music Dance».
        public var name: String {
            switch self {
            case .curator(let value): value.shortName ?? value.name
            case .link(let value): value.name
            }
        }

        public var artwork: Artwork? {
            switch self {
            case .curator(let value): value.artwork
            case .link(let value): value.artwork
            }
        }
    }

    public struct Section: Decodable, Sendable, Hashable, Identifiable {
        public let id: String
        /// Hoy solo lo trae la primera sección.
        public let title: String?
        public let contents: Page<Item>

        public init(from decoder: any Decoder) throws {
            let resource = try ResourceEnvelope(from: decoder, accepting: [.personalRecommendation])
            id = resource.id
            title = resource.attributes.nested("title").text("stringForDisplay")
            contents = resource.relationships("contents") ?? Page(data: [])
        }
    }

    public let sections: [Section]

    public init(from decoder: any Decoder) throws { sections = try Page(from: decoder).data }
}
