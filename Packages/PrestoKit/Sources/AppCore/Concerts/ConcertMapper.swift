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

    static func card(_ concert: Concert) -> MediaCard {
        let artists = (concert.artists?.data ?? []).filter { !$0.isReference }
        let venue = concert.venues?.data.first, dates = concert.start.map { ConcertDates($0, in: concert.timeZone) }
        let place = [venue?.name, venue?.city].compactMap(\.self).joined(separator: ", ")
        return MediaCard(
            id: concert.id, title: artistNames(artists) ?? eventName(concert),
            subtitle: [dates?.full, place.nilIfEmpty].compactMap(\.self).joined(separator: " · ").nilIfEmpty,
            artwork: artwork(artists.first?.artwork), route: .concert(id: concert.id),
            concert: ConcertSummary(
                day: dates?.day, month: dates?.month, venue: venue?.name,
                detail: [venue?.city, dates?.brief].compactMap(\.self).joined(separator: " · ").nilIfEmpty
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
            date: concert.start.map { ConcertDates($0, in: concert.timeZone).full },
            venue: venue?.name, address: place.joined(separator: ", ").nilIfEmpty,
            tickets: concert.tickets.compactMap { ticket in
                webAddress(ticket.url).map { ConcertDetail.Tickets(vendor: ticket.vendor ?? $0.host() ?? "", address: $0) }
            },
            webPage: webAddress(concert.url), source: concert.providers.joined(separator: ", ").nilIfEmpty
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
    /// «dom, 19:00»: el día y el mes van en la tarjeta aparte.
    let brief: String
    /// «domingo, 10 de enero de 2027, 19:00»
    let full: String

    init(_ date: Date, in timeZone: TimeZone?, locale: Locale = Strings.locale) {
        let style = Date.FormatStyle(locale: locale, timeZone: timeZone ?? .current)
        day = date.formatted(style.day())
        month = date.formatted(style.month(.abbreviated)).uppercased(with: locale)
        brief = date.formatted(style.weekday(.abbreviated).hour().minute())
        full = date.formatted(style.weekday(.wide).day().month(.wide).year().hour().minute())
    }
}
