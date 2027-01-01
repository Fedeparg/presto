import Foundation

/// Lo que dice la tarjeta de un concierto, además del nombre del artista. Los textos llegan ya escritos, en la
/// hora de la sala.
public struct ConcertSummary: Hashable, Sendable {
    /// El día y el mes, para la hoja de calendario. `nil` si no se sabe la fecha.
    public var day: String?
    public var month: String?
    public var venue: String?
    /// «Lisboa · dom, 19:00»
    public var detail: String?
    /// Desde cuándo es cosa del pasado. `nil` si no se sabe la fecha.
    public var ends: Date?

    public init(day: String? = nil, month: String? = nil, venue: String? = nil, detail: String? = nil, ends: Date? = nil) {
        self.day = day
        self.month = month
        self.venue = venue
        self.detail = detail
        self.ends = ends
    }
}

/// La página de un concierto.
public struct ConcertDetail: Hashable, Sendable {
    /// Dónde se venden las entradas: se abre en el navegador.
    public struct Tickets: Hashable, Sendable {
        public var vendor: String
        public var address: URL

        public init(vendor: String, address: URL) {
            self.vendor = vendor
            self.address = address
        }
    }

    public var id: String
    /// Quién toca.
    public var title: String
    /// El nombre de la gira o del festival. `nil` si solo repetiría al artista.
    public var event: String?
    public var artists: [ArtistLink]
    public var artwork: ArtworkSpec?
    public var date: String?
    public var venue: String?
    public var address: String?
    public var tickets: [Tickets]
    /// Su página en la web de Apple Music.
    public var webPage: URL?
    /// De quién son los datos.
    public var source: String?
    /// Desde cuándo es cosa del pasado. `nil` si no se sabe la fecha.
    public var ends: Date?
    /// Ya se ha celebrado: se dice, y no se ofrecen entradas.
    public var isPast = false

    public init(id: String, title: String, event: String? = nil, artists: [ArtistLink] = [], artwork: ArtworkSpec? = nil, date: String? = nil, venue: String? = nil, address: String? = nil, tickets: [Tickets] = [], webPage: URL? = nil, source: String? = nil, ends: Date? = nil) {
        self.id = id
        self.title = title
        self.event = event
        self.artists = artists
        self.artwork = artwork
        self.date = date
        self.venue = venue
        self.address = address
        self.tickets = tickets
        self.webPage = webPage
        self.source = source
        self.ends = ends
    }
}
