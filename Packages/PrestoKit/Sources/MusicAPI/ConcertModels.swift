import Foundation

/// Un concierto. No tiene nada que reproducir: es una fecha, una sala y quién toca.
public struct Concert: Decodable, Sendable, Hashable, Identifiable {
    /// Dónde se compran las entradas.
    public struct Ticket: Decodable, Sendable, Hashable {
        /// Quién las vende.
        public let vendor: String?
        public let url: String

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: JSONKey.self)
            url = try container.decode(String.self, forKey: "url")
            vendor = Fields(container: container).text("vendor")
        }
    }

    public let id: String
    public let isReference: Bool
    /// Casi siempre «Artista @ Sala». El de una gira o un festival es su nombre.
    public let name: String
    /// En hora universal: la de la sala la dice `timeZone`.
    public let start: Date?
    /// Cuándo acaba. En un festival, el último día.
    public let end: Date?
    public let timeZone: TimeZone?
    /// Su página en la web de Apple Music.
    public let url: String?
    public let artists: Page<Artist>?
    public let venues: Page<Venue>?
    /// Solo en su ficha.
    public let tickets: [Ticket]
    /// De quién son los datos («Bandsintown»). Solo en su ficha: Apple lo pone al pie.
    public let providers: [String]

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.concerts])
        let attributes = resource.attributes
        id = resource.id
        isReference = resource.isReference
        name = attributes.text("name") ?? ""
        start = attributes.text("startISODateTime").flatMap { try? Date($0, strategy: .iso8601) }
        end = attributes.text("endISODateTime").flatMap { try? Date($0, strategy: .iso8601) }
        timeZone = attributes.text("timezone").flatMap(TimeZone.init(identifier:))
        url = attributes.text("url")
        artists = resource.relationships("artists")
        venues = resource.relationships("venues")
        tickets = attributes("tickets", as: LossyArray<Ticket>.self)?.elements ?? []
        providers = (attributes("eventDataProviders", as: LossyArray<Provider>.self)?.elements ?? []).map(\.name)
    }

    private struct Provider: Decodable, Sendable { let name: String }
}

/// La sala de un concierto. De muchas solo se sabe el nombre y la ciudad.
public struct Venue: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String?
    public let address: String?
    public let city: String?
    public let country: String?

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.venues])
        let place = resource.attributes.nested("structuredAddress")
        id = resource.id
        name = resource.attributes.text("name")
        address = place.text("address")
        city = place.text("city")
        country = place.text("country")
    }
}

/// La fila de Conciertos de Inicio, pedida sola. Sin conciertos cerca trae otra cosa, y `concerts` queda vacía.
public struct ConcertRow: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String?
    public let concerts: [Concert]

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.personalRecommendation])
        id = resource.id
        title = resource.attributes.nested("title").text("stringForDisplay")
        concerts = (resource.relationships("contents", as: Page<Concert>.self)?.data ?? []).filter { !$0.isReference }
    }
}

extension Recommendation {
    /// El sitio que da Apple a los conciertos. Pedida con lo demás de Inicio llega sin ninguno.
    public var isConcertRow: Bool { kind == "concerts-for-you" }
}

extension APIRequest where Response == Page<ConcertRow> {
    /// Los conciertos que Apple recomienda cerca de un sitio. Va aparte de Inicio: tarda un segundo, y así el
    /// sitio solo viaja aquí.
    ///
    /// - Parameter zone: un geohash de cuatro caracteres, unos 39 × 20 km. Con más, Apple contesta 400.
    public static func homeConcerts(zone: String, timeZone: TimeZone = .current, date: Date = Date()) -> Self {
        Self(path: "/v1/me/recommendations", parameters: [
            "platform": "desktop",
            "name": "listen-now",
            "timezone": APIParameter.offset(of: timeZone, at: date),
            "types": "concerts",
            APIParameter.zone: zone,
            "omit[resource]": "autos",
            "include[concerts]": "venues,artists",
            "fields[concerts]": "name,startISODateTime,endISODateTime,timezone",
            "fields[artists]": "artwork,name",
            "fields[venues]": "name,structuredAddress",
        ])
    }
}

extension APIRequest where Response == Page<Concert> {
    /// La ficha de un concierto, con las entradas.
    public static func catalogConcert(id: String) -> Self {
        Self(path: APIPath.catalog("concerts", id), parameters: [
            "platform": "web",
            "omit[resource]": "autos",
            "include[concerts]": "venues,artists",
            "extend[concerts]": "tickets,eventDataProviders",
            "fields[artists]": "artwork,name",
        ])
    }
}

extension APIParameter {
    /// Dónde está el usuario, más o menos. Lo que no debe salir en ninguna clave ni en ningún registro.
    public static let zone = "geoHashLocation"
}
