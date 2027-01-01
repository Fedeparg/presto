import Foundation

/// Clase de un elemento editorial, según `editorialElementKind`. Apple añade códigos nuevos y
/// algunos no se han visto nunca en una respuesta: los desconocidos se conservan en `.unknown`,
/// y la pantalla los ignora.
public enum EditorialKind: Sendable, Hashable {
    /// 382. Raíz de una pestaña.
    case tab
    /// 316. Carrusel de destacados; las tarjetas están en `children`.
    case heroShelf
    /// 317. Tarjeta destacada: antetítulo y un recurso.
    case hero
    /// 320. Tarjeta destacada con carátula y texto propios.
    case customHero
    /// 383. Tarjeta destacada de Apple Music 1.
    case appleMusicOneHero
    /// 326. Fila de portadas.
    case shelf
    /// 327. Fila de canciones.
    case trackShelf
    /// 345. Fila de una multisala.
    case roomShelf
    /// 332. Hueco para las emisoras escuchadas recientemente, sin contenido.
    case recentlyPlayedStations
    /// 391. Lista de enlaces.
    case linkList
    /// 488. Fila de emisoras en directo; cada una es un `liveStation` dentro de `children`.
    case liveStationShelf
    /// 489. Emisora en directo.
    case liveStation
    /// 404. Párrafo de texto.
    case paragraph
    case unknown(String)

    public init(code: String) {
        self = switch code {
        case "382": .tab
        case "316": .heroShelf
        case "317": .hero
        case "320": .customHero
        case "383": .appleMusicOneHero
        case "326": .shelf
        case "327": .trackShelf
        case "345": .roomShelf
        case "332": .recentlyPlayedStations
        case "391": .linkList
        case "488": .liveStationShelf
        case "489": .liveStation
        case "404": .paragraph
        default: .unknown(code)
        }
    }
}

/// Página hecha de estanterías: Novedades, Radio, una multisala, una categoría de la búsqueda o
/// un programa de radio.
public struct EditorialPage: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let type: ResourceType
    /// En Novedades y Radio es un nombre interno («Radio - Main»), no un título para enseñar.
    public let name: String?
    /// Estanterías en el orden en que se enseñan.
    public let shelves: [EditorialElement]
    /// Estanterías descartadas por no poder decodificarse.
    public let droppedCount: Int

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.groupings, .multirooms])
        id = resource.id
        type = resource.type
        name = resource.attributes.text("title") ?? resource.attributes.text("name")
        // Las multisalas traen las estanterías directamente; las demás, dentro de una pestaña. Si
        // llegan varias, la primera es la del suscriptor.
        let tabs: Page<EditorialElement>? = resource.relationships("tabs")
        let children = resource.relationships("children") ?? tabs?.data.first?.children
        shelves = children?.data ?? []
        droppedCount = children?.droppedCount ?? 0
    }
}

/// Estantería o tarjeta de una página editorial.
public struct EditorialElement: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let kind: EditorialKind
    public let title: String?
    /// Texto pequeño sobre una tarjeta destacada: «UPDATED PLAYLIST».
    public let badge: String?
    /// Frase propia de una tarjeta destacada.
    public let tagline: String?
    /// Texto de un párrafo.
    public let text: String?
    /// `compact`, `expanded` (cada elemento lleva su descripción) o `large`.
    public let displayStyle: String?
    /// Carátula propia de algunas tarjetas. Si falta, la del recurso.
    public let artwork: Artwork?
    public let links: [EditorialLink]
    /// Lo que se enseña. Puede mezclar tipos.
    public let contents: Page<Resource>?
    /// Tarjetas de un carrusel o emisoras de una fila en directo.
    public let children: Page<EditorialElement>?
    /// Sala con la lista entera, para «Ver todo»: `APIRequest.editorialRoom(id:)`.
    public let roomID: String?

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.editorialElements])
        let attributes = resource.attributes
        id = resource.id
        kind = EditorialKind(code: attributes.text("editorialElementKind") ?? "")
        title = attributes.text("name") ?? attributes.text("title")
        badge = attributes.text("designBadge")
        tagline = attributes.text("designTag")
        text = attributes.text("description")
        displayStyle = attributes.text("displayStyle")
        artwork = attributes("artwork")
        links = attributes("links", as: LossyArray<EditorialLink>.self)?.elements ?? []
        contents = resource.relationships("contents")
        children = resource.relationships("children")
        roomID = resource.relationships("room", as: Page<Reference>.self)?.data.first?.id
    }

    private struct Reference: Decodable { let id: String }
}

/// Sala: la lista entera de una estantería, para «Ver todo». Trae hasta 100 elementos; los
/// siguientes se piden con `APIRequest.next(within:)` y `contents`.
public struct EditorialRoom: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String?
    /// `trackShelf` en las listas de canciones.
    public let kind: EditorialKind
    public let contents: Page<Resource>?

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.rooms])
        id = resource.id
        title = resource.attributes.text("title")
        kind = EditorialKind(code: resource.attributes.text("editorialElementKind") ?? "")
        contents = resource.relationships("contents")
    }
}

/// Enlace editorial. Apple los manda como direcciones de la web, a veces con el formato antiguo
/// de iTunes; `destination` dice a qué página equivalen.
public struct EditorialLink: Decodable, Sendable, Hashable {
    public enum Destination: Sendable, Hashable {
        /// `APIRequest.editorialRoom(id:)`
        case room(id: String)
        /// `APIRequest.editorialMultiroom(id:)`
        case multiroom(id: String)
        /// `APIRequest.editorialPage(id:)`
        case page(id: String)
        /// Listas de éxitos, de un género si lo dice: `APIRequest.catalogCharts(genre:)`
        case charts(genre: String?)
        /// Cualquier otra: solo se puede abrir en el navegador.
        case web
    }

    public let label: String?
    public let url: String

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        url = try container.decode(String.self, forKey: "url")
        label = Fields(container: container).text("label")
    }

    public var destination: Destination {
        guard let components = URLComponents(string: url) else { return .web }
        func value(_ name: String) -> String? {
            components.queryItems?.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        if let id = value("fcId") { return .room(id: id) }
        let path = components.path.split(separator: "/")
        if path.dropLast().last == "multi-room", let id = path.last { return .multiroom(id: String(id)) }
        switch path.last {
        case "viewGrouping": return value("id").map { .page(id: $0) } ?? .web
        case "viewTop": return .charts(genre: value("genreId"))
        default: return .web
        }
    }
}

/// Tarjeta que lleva a otra página en vez de a un recurso: «Charts», «Music Videos».
public struct EditorialItem: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let artwork: Artwork?
    public let link: EditorialLink?

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.editorialItems])
        id = resource.id
        name = resource.attributes.nested("editorialNotes").text("name") ?? resource.attributes.nested("plainEditorialNotes").text("name") ?? ""
        artwork = resource.attributes.editorialArtwork(["brandLogo", "subscriptionCover", "subscriptionHero"])
        link = resource.attributes("link")
    }
}
