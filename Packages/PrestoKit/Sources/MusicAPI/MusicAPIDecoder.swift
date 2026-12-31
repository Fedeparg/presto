import Foundation
import Metrics

/// Decodificación de respuestas, separada de la red para poder repetirla sobre bytes en caché.
public enum MusicAPIDecoder {
    /// A partir de este tamaño la decodificación se mide: por debajo tarda menos que medirla.
    private static let measuredSize = 32 * 1024

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let interval = data.count >= measuredSize ? Metrics.begin("api.decode", "\(data.count / 1024) KB") : nil
        defer { interval?.end() }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw MusicAPIError.decoding(describe(error))
        }
    }

    /// Solo la ruta y el motivo: nunca valores de la respuesta.
    private static func describe(_ error: any Error) -> String {
        guard let error = error as? DecodingError else { return "\(type(of: error))" }
        let (reason, context): (String, DecodingError.Context) = switch error {
        case .keyNotFound(let key, let context): ("falta «\(key.stringValue)»", context)
        case .typeMismatch(let type, let context): ("se esperaba \(type)", context)
        case .valueNotFound(let type, let context): ("sin valor para \(type)", context)
        case .dataCorrupted(let context): ("JSON no válido", context)
        @unknown default: ("error desconocido", .init(codingPath: [], debugDescription: ""))
        }
        let path = context.codingPath.map(\.stringValue).joined(separator: ".")
        return path.isEmpty ? reason : "\(reason) en \(path)"
    }
}

/// Clave de JSON con cualquier nombre.
struct JSONKey: CodingKey, ExpressibleByStringLiteral {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringLiteral value: String) { stringValue = value }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// Lectura tolerante de un objeto: un campo ausente, nulo o con otra forma da `nil` en vez
/// de invalidar el elemento entero.
struct Fields {
    let container: KeyedDecodingContainer<JSONKey>?

    func callAsFunction<T: Decodable>(_ key: JSONKey, as type: T.Type = T.self) -> T? {
        guard let container else { return nil }
        return (try? container.decodeIfPresent(T.self, forKey: key)) ?? nil
    }

    func flag(_ key: JSONKey) -> Bool { self(key) ?? false }

    /// Texto no vacío.
    func text(_ key: JSONKey) -> String? {
        guard let text: String = self(key), !text.isEmpty else { return nil }
        return text
    }

    func nested(_ key: JSONKey) -> Fields {
        // Casi ningún recurso trae todas sus partes, y lanzar un error por cada ausencia sale caro.
        guard let container, container.contains(key) else { return Fields(container: nil) }
        return Fields(container: try? container.nestedContainer(keyedBy: JSONKey.self, forKey: key))
    }

    /// Primera imagen disponible de `editorialArtwork`, un diccionario cuyas claves cambian de un
    /// recurso a otro.
    func editorialArtwork(_ names: [JSONKey]) -> Artwork? {
        let images = nested("editorialArtwork")
        guard images.container != nil else { return nil }
        return names.lazy.compactMap { images($0, as: Artwork.self) }.first
    }

    var keys: [JSONKey] { container?.allKeys ?? [] }
}

/// Partes comunes de cualquier recurso. Falla si no tiene `id` y `type`, o si el tipo no es
/// uno de los admitidos.
struct ResourceEnvelope {
    let id: String
    let type: ResourceType
    let attributes: Fields
    let relationships: Fields
    let views: Fields
    /// Orden en que Apple recomienda enseñar las vistas.
    let viewOrder: [String]
    /// Lo que Apple dice del recurso en esa respuesta y no de él: por qué está ahí, cuándo se emite.
    var meta: Fields { root.nested("meta") }

    private let root: Fields

    init(from decoder: any Decoder, accepting types: [ResourceType]? = nil) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        id = try container.decode(String.self, forKey: "id")
        type = ResourceType(rawValue: try container.decode(String.self, forKey: "type"))
        if let types, !types.contains(type) {
            throw DecodingError.dataCorruptedError(forKey: "type", in: container, debugDescription: "tipo no admitido")
        }
        let root = Fields(container: container)
        self.root = root
        attributes = root.nested("attributes")
        relationships = root.nested("relationships")
        views = root.nested("views")
        viewOrder = views.container == nil ? [] : root.nested("meta").nested("views")("order") ?? []
    }

    /// El recurso llegó solo con su identificador, sin atributos.
    var isReference: Bool { attributes.container == nil }

    func resourceViews() -> [String: ResourceView] {
        views.keys.reduce(into: [:]) { $0[$1.stringValue] = views($1) }
    }
}

/// Lista que descarta los elementos que no se pueden decodificar y sigue con los demás.
struct LossyArray<Element: Decodable>: Decodable {
    var elements: [Element] = []
    var dropped = 0

    private struct Skipped: Decodable { init(from decoder: any Decoder) {} }

    init(from decoder: any Decoder) throws {
        var container = try decoder.unkeyedContainer()
        if let count = container.count { elements.reserveCapacity(count) }
        while !container.isAtEnd {
            do {
                elements.append(try container.decode(Element.self))
            } catch {
                // Un fallo no avanza el contenedor: hay que consumir el elemento.
                _ = try container.decode(Skipped.self)
                dropped += 1
            }
        }
    }
}
