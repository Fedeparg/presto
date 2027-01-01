import Foundation
import MusicAPI
import PrestoUI

extension DisplayMapper {
    /// La fila de Conciertos. `nil` si no hay ninguno cerca.
    static func shelf(_ row: ConcertRow) -> Shelf? {
        guard !row.concerts.isEmpty else { return nil }
        let title = row.title ?? Strings.text("page.concerts")
        return Shelf(id: shelfID, title: title, style: .concerts, items: row.concerts.map(card), seeAll: ShelfSource.concerts.route(title: title))
    }

    /// El mismo mientras se espera y al llegar: es la misma fila, que se rellena.
    private static let shelfID = "concerts"

    /// El sitio de la fila mientras llega. Mide lo mismo: al rellenarse no mueve nada de lo que se está viendo.
    static let awaitedConcerts = Shelf(id: shelfID, title: Strings.text("page.concerts"), style: .concerts, items: [], isLoading: true)

    /// Lo que se puede enseñar a esa hora de los conciertos: los que ya se han celebrado salen de la fila y de la
    /// lista, y su página lo dice y no ofrece entradas. Se mira cada vez que se enseña: lo guardado puede ser de ayer.
    static func upcoming(_ content: PageContent, at date: Date) -> PageContent {
        func isPast(_ card: MediaCard) -> Bool { card.concert?.ends.map { $0 <= date } ?? false }
        switch content {
        case .shelves(let title, let shelves) where shelves.contains { $0.style == .concerts && $0.items.contains(where: isPast) }:
            return .shelves(title: title, shelves.compactMap { shelf in
                guard shelf.style == .concerts, !shelf.isLoading else { return shelf }
                var shelf = shelf
                shelf.items.removeAll(where: isPast)
                return shelf.items.isEmpty ? nil : shelf
            })
        case .grid(let title, let cards) where cards.contains(where: isPast): return .grid(title: title, cards.filter { !isPast($0) })
        case .concert(var concert) where concert.ends.map { $0 <= date } ?? false:
            concert.isPast = true
            concert.tickets = []
            return .concert(concert)
        default: return content
        }
    }

    /// Sin la hora de acabar, se cuenta con que dura seis: mejor ofrecer entradas un rato de más que dar por pasado el
    /// que está empezando.
    private static func ends(_ concert: Concert) -> Date? { concert.end ?? concert.start.map { $0 + 6 * 3600 } }

    private static func dates(_ concert: Concert) -> ConcertDates? { concert.start.map { ConcertDates($0, until: concert.end, in: concert.timeZone) } }

    static func card(_ concert: Concert) -> MediaCard {
        let artists = (concert.artists?.data ?? []).filter { !$0.isReference }
        let venue = concert.venues?.data.first, dates = dates(concert)
        let place = [venue?.name, venue?.city].compactMap(\.self).joined(separator: ", ")
        return MediaCard(
            id: concert.id, title: artistNames(artists) ?? eventName(concert),
            subtitle: [dates?.full, place.nilIfEmpty].compactMap(\.self).joined(separator: " · ").nilIfEmpty,
            artwork: artwork(artists.first?.artwork), route: .concert(id: concert.id),
            concert: ConcertSummary(
                day: dates?.day, month: dates?.month, venue: venue?.name,
                detail: [venue?.city, dates?.brief].compactMap(\.self).joined(separator: " · ").nilIfEmpty, ends: ends(concert)
            )
        )
    }

    static func concert(_ concert: Concert) -> PageContent {
        let artists = (concert.artists?.data ?? []).filter { !$0.isReference }
        let venue = concert.venues?.data.first
        let title = artistNames(artists) ?? eventName(concert), event = eventName(concert)
        let place = [venue?.address, venue?.city, venue?.country].compactMap(\.self)
        return .concert(ConcertDetail(
            id: concert.id, title: title,
            // El de una gira o un festival, y el de los que tocan con otros. Si solo repite al artista, sobra.
            event: event.caseInsensitiveCompare(title) == .orderedSame ? nil : event.nilIfEmpty,
            artists: links(concert.artists), artwork: artwork(artists.first?.artwork),
            date: dates(concert)?.full,
            venue: venue?.name, address: place.joined(separator: ", ").nilIfEmpty,
            tickets: concert.tickets.compactMap { ticket in
                webAddress(ticket.url).map { ConcertDetail.Tickets(vendor: ticket.vendor ?? $0.host() ?? "", address: $0) }
            },
            webPage: webAddress(concert.url), source: concert.providers.joined(separator: ", ").nilIfEmpty, ends: ends(concert)
        ))
    }

    private static func artistNames(_ artists: [Artist]) -> String? {
        guard !artists.isEmpty else { return nil }
        return artists.map(\.name).formatted(.list(type: .and).locale(Strings.locale)).nilIfEmpty
    }

    /// Su nombre sin la sala, que Apple pone detrás: «Artista @ Sala».
    private static func eventName(_ concert: Concert) -> String {
        guard let at = concert.name.range(of: " @ ", options: .backwards), at.lowerBound > concert.name.startIndex else { return concert.name }
        return String(concert.name[..<at.lowerBound])
    }

    /// Se abre en el navegador, y viene de fuera: solo páginas web seguras.
    private static func webAddress(_ text: String?) -> URL? {
        text.flatMap(URL.init(string:)).flatMap { $0.scheme?.lowercased() == "https" && $0.host()?.isEmpty == false ? $0 : nil }
    }
}

/// Las maneras de escribir cuándo es, en la hora de la sala: es la que pone en la entrada.
struct ConcertDates {
    let day: String
    let month: String
    /// «dom, 19:00»: el día y el mes van en la tarjeta aparte. De varios días, «8–11 jul».
    let brief: String
    /// «domingo, 10 de enero de 2027, 19:00». De varios días, «8–11 de julio de 2027».
    let full: String

    /// - Parameters:
    ///   - end: cuándo acaba. Dura varios días si pasa de veinticuatro horas: muchos conciertos acaban de madrugada.
    ///   - timeZone: la de la sala. Sin ella no se dice la hora, que sería la de aquí y no la de allí, y el día es el de
    ///     aquí: los conciertos que se piden son de cerca.
    init(_ date: Date, until end: Date? = nil, in timeZone: TimeZone?, locale: Locale = Strings.locale) {
        let zone = timeZone ?? .current, style = Date.FormatStyle(locale: locale, timeZone: zone)
        day = date.formatted(style.day())
        month = date.formatted(style.month(.abbreviated)).uppercased(with: locale)
        if let end, end.timeIntervalSince(date) >= 24 * 3600 {
            // Lo que acaba antes de las seis de la mañana es aún la noche del día anterior.
            let days = date..<max(date, end - 6 * 3600), interval = Date.IntervalFormatStyle(locale: locale, timeZone: zone)
            brief = days.formatted(interval.day().month(.abbreviated))
            full = days.formatted(interval.day().month(.wide).year())
        } else {
            let brief = style.weekday(.abbreviated), full = style.weekday(.wide).day().month(.wide).year()
            self.brief = date.formatted(timeZone == nil ? brief : brief.hour().minute())
            self.full = date.formatted(timeZone == nil ? full : full.hour().minute())
        }
    }
}
