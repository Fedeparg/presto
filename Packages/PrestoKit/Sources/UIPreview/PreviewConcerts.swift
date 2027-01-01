import Foundation
import PrestoUI

/// Conciertos inventados: ni los artistas ni las salas existen.
enum PreviewConcerts {
    static let listID = "concerts"

    private static let venues = ["Sala Farola", "Teatro del Muelle", "Pabellón Norte", "La Carbonería", "Auditorio de la Ribera"]
    private static let cities = ["Puerto Claro", "Villa Serena", "Puerto Claro", "San Telmo de Arriba"]
    private static let months = PreviewText.isSpanish ? ["ENE", "FEB", "MAR"] : ["JAN", "FEB", "MAR"]
    private static let fullMonths = PreviewText.isSpanish ? ["enero", "febrero", "marzo"] : ["January", "February", "March"]

    /// Con `PRESTO_CONCERTS=esperando`, el sitio que se le guarda mientras llega.
    static var shelf: Shelf {
        let isLoading = ProcessInfo.processInfo.environment["PRESTO_CONCERTS"] == "esperando"
        return Shelf(id: "concerts", title: title, style: .concerts, items: isLoading ? [] : cards, seeAll: isLoading ? nil : .shelf(id: listID, title: title), isLoading: isLoading)
    }
    private static let title = PreviewText.isSpanish ? "Conciertos" : "Concerts"

    static let cards: [MediaCard] = (0..<14).map { index in
        MediaCard(
            id: "ce.\(index)", title: PreviewData.artist(index), subtitle: "\(date(index)) · \(venue(index)), \(city(index))",
            artwork: PreviewData.artwork(index * 2 + 3), route: .concert(id: "\(index)"),
            concert: ConcertSummary(day: "\(day(index))", month: months[index / 5], venue: venue(index), detail: "\(city(index)) · \(PreviewText.isSpanish ? "vie" : "Fri"), 21:00")
        )
    }

    private static func venue(_ index: Int) -> String { venues[index % venues.count] }
    private static func city(_ index: Int) -> String { cities[index % cities.count] }
    private static func day(_ index: Int) -> Int { 3 + (index * 5) % 25 }
    private static func date(_ index: Int) -> String {
        let month = fullMonths[index / 5]
        return PreviewText.isSpanish ? "viernes, \(day(index)) de \(month) de 2027, 21:00" : "Friday, \(month) \(day(index)), 2027 at 21:00"
    }

    static func page(_ id: String) -> PageContent {
        let index = min(max(Int(id) ?? 0, 0), cards.count - 1), shop = URL(string: "https://example.com/")!
        var concert = ConcertDetail(
            id: id, title: PreviewData.artist(index), event: index.isMultiple(of: 2) ? "Gira de la Marea Alta" : nil,
            artists: [ArtistLink(name: PreviewData.artist(index), route: .artist(id: "\(index)", library: false))],
            artwork: PreviewData.artwork(index * 2 + 3), date: date(index), venue: venue(index), address: "Calle del Faro, 12, \(city(index))",
            tickets: index % 3 == 2 ? [] : [.init(vendor: "Entradas Ejemplo", address: shop)] + (index % 3 == 1 ? [.init(vendor: "Taquilla Inventada", address: shop)] : []),
            webPage: shop, source: "Agenda Ejemplo"
        )
        // El último, como si ya se hubiera celebrado.
        if index == cards.count - 1 { (concert.isPast, concert.tickets) = (true, []) }
        return .concert(concert)
    }

    static let city = ConcertCity(name: "Puerto Claro", zone: ConcertZone(code: "eycs")!)

    @MainActor static func location(_ state: String?) -> ConcertLocation {
        // Con una ruta como nombre se guarda en ella, y no con las preferencias de verdad.
        let file = FileManager.default.temporaryDirectory.appending(path: "presto-preview-concerts-\(ProcessInfo.processInfo.processIdentifier)").path
        let defaults = UserDefaults(suiteName: file)!
        defaults.removePersistentDomain(forName: file)
        let zone = ConcertZone(code: "eycs")!
        let reader = PreviewLocation(zone: zone, permission: state == "negada" ? .denied : state == "sin-preguntar" ? .undecided : .granted, answers: state != "buscando", place: place(state))
        let location = ConcertLocation(defaults: defaults, cities: PreviewCities()) { reader }
        if !["vacia", "sitio", "sitio-largo", "sin-nombre", "buscando-nombre"].contains(state) { location.setCity(city) }
        if let state, state != "vacia" { location.usesLocation = true }
        return location
    }
}

private extension PreviewConcerts {
    /// Cómo se llama el sitio, según `PRESTO_CONCERTS`. Sin valor no contesta nunca.
    static func place(_ state: String?) -> Result<String, CocoaError>? {
        switch state {
        case "sin-nombre": .failure(CocoaError(.featureUnsupported))
        case "buscando-nombre": nil
        case "sitio-largo": .success("San Telmo de Arriba de la Ribera Alta, Costa Inventada del Norte")
        default: .success("Villa Serena, Tierra Adentro")
        }
    }
}

/// Contesta siempre lo mismo, sin preguntar al sistema.
@MainActor
private final class PreviewLocation: LocationReading {
    private let zone: ConcertZone
    private let answers: Bool
    private let permission: LocationPermission
    private let place: Result<String, CocoaError>?
    /// Como macOS, contesta después y no en el acto.
    var onPermissionChange: ((LocationPermission) -> Void)? {
        didSet { Task { [weak self] in if let self { onPermissionChange?(permission) } } }
    }

    init(zone: ConcertZone, permission: LocationPermission, answers: Bool, place: Result<String, CocoaError>?) {
        (self.zone, self.permission, self.answers, self.place) = (zone, permission, answers, place)
    }

    func ask() {}
    func read() async throws -> LocationFix {
        while !answers { try await Task.sleep(for: .seconds(3600)) }
        return LocationFix(zone: zone) { [place] in
            guard let place else { try await Task.sleep(for: .seconds(3600)); return nil }
            return try place.get()
        }
    }
}

@MainActor
private final class PreviewCities: CitySearching {
    private let names = [("Puerto Claro", "Costa Inventada"), ("Puerto Viejo", "Costa Inventada"), ("Villa Serena", "Tierra Adentro")]

    func suggestions(for text: String) async throws -> [CitySuggestion] {
        names.enumerated().filter { $1.0.localizedStandardContains(text) }.map { CitySuggestion(id: $0, title: $1.0, detail: $1.1) }
    }

    func city(for suggestion: CitySuggestion) async throws -> ConcertCity? {
        ConcertCity(name: "\(suggestion.title), \(suggestion.detail)", zone: ConcertZone(code: ["eycs", "gcpv", "u33d"][suggestion.id])!)
    }
}
