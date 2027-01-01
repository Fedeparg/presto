import Foundation

/// Un trozo de mapa de unos 39 × 20 km: un geohash de cuatro caracteres, que es lo que admite Apple para buscar
/// conciertos. Es todo lo que se le manda a Apple Music de un sitio. Las coordenadas no se guardan: aparte de para esto, solo
/// valen para preguntarle a Mapas cómo se llama (`LocationFix`).
public struct ConcertZone: Hashable, Sendable, Codable {
    public let code: String

    public static let length = 4
    private static let alphabet = Array("0123456789bcdefghjkmnpqrstuvwxyz")

    public init?(code: String) {
        guard code.count == Self.length, code.allSatisfy(Self.alphabet.contains) else { return nil }
        self.code = code
    }

    /// `nil` si no es un punto del mapa.
    public init?(latitude: Double, longitude: Double) {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        var ranges = (latitude: -90.0...90.0, longitude: -180.0...180.0)
        func half(_ range: inout ClosedRange<Double>, _ value: Double) -> Int {
            let middle = (range.lowerBound + range.upperBound) / 2
            range = value >= middle ? middle...range.upperBound : range.lowerBound...middle
            return value >= middle ? 1 : 0
        }
        var code = ""
        for character in 0..<Self.length {
            var index = 0
            // Cinco bits por carácter, alternando longitud y latitud.
            for bit in 0..<5 {
                let isLongitude = (character * 5 + bit).isMultiple(of: 2)
                index = index * 2 + (isLongitude ? half(&ranges.longitude, longitude) : half(&ranges.latitude, latitude))
            }
            code.append(Self.alphabet[index])
        }
        self.code = code
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let zone = Self(code: try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "no es una zona")
        }
        self = zone
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(code)
    }
}

/// Escrita en un registro o en un error, no dice dónde es.
extension ConcertZone: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "zona" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// Una ciudad elegida por el usuario.
public struct ConcertCity: Hashable, Sendable, Codable {
    /// «Lisboa, Portugal»
    public var name: String
    public var zone: ConcertZone

    public init(name: String, zone: ConcertZone) {
        self.name = name
        self.zone = zone
    }
}

/// Dónde se buscan los conciertos y con qué nombre se guardan. El identificador es al azar y cambia con la zona: es
/// lo que se ve en la caché y en las medidas, y no dice nada de ella.
public struct ConcertSearch: Hashable, Sendable, Codable {
    public let zone: ConcertZone
    public let id: String

    public init(zone: ConcertZone, id: String = UUID().uuidString) {
        self.zone = zone
        self.id = id
    }
}
