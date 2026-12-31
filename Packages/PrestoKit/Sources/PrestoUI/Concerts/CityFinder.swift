import Foundation
import Observation

/// Una ciudad que propone el sistema mientras se escribe.
public struct CitySuggestion: Identifiable, Hashable, Sendable {
    public var id: Int
    public var title: String
    /// El país o la región, para distinguir dos que se llaman igual.
    public var detail: String

    public init(id: Int, title: String, detail: String) {
        self.id = id
        self.title = title
        self.detail = detail
    }

    var name: String { detail.isEmpty ? title : "\(title), \(detail)" }
}

/// Quien conoce las ciudades: Mapas de Apple.
@MainActor
public protocol CitySearching: AnyObject {
    func suggestions(for text: String) async throws -> [CitySuggestion]
    /// `nil` si no se encuentra en el mapa. Solo vale para lo último que ha propuesto.
    func city(for suggestion: CitySuggestion) async throws -> ConcertCity?
}

/// El campo de la ciudad: lo escrito, lo que se propone y en qué ha quedado.
@MainActor
@Observable
final class CityFinder {
    enum Problem: Hashable { case nothingFound, failed }

    var text = ""
    private(set) var suggestions: [CitySuggestion] = []
    private(set) var problem: Problem?
    /// Se está buscando en el mapa la que se ha elegido.
    private(set) var isPlacing = false
    /// Lo que hay escrito es la ciudad elegida: no hay nada que proponer.
    @ObservationIgnored private var settled = ""
    @ObservationIgnored private let cities: any CitySearching

    static let maximum = 5
    static let pause = Duration.milliseconds(250)

    init(cities: any CitySearching) { self.cities = cities }

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Tras cada cambio en el campo. Quien la llama la cancela con la letra siguiente.
    func textChanged(pause: () async throws -> Void = { try await Task.sleep(for: CityFinder.pause) }) async {
        guard query.count > 1, text != settled else {
            (suggestions, problem) = ([], nil)
            return
        }
        guard (try? await pause()) != nil else { return }
        do {
            let found = try await cities.suggestions(for: query)
            guard !Task.isCancelled else { return }
            suggestions = Array(found.prefix(Self.maximum))
            problem = found.isEmpty ? .nothingFound : nil
        } catch {
            guard !Task.isCancelled else { return }
            (suggestions, problem) = ([], .failed)
        }
    }

    /// `nil` si no se ha podido situar.
    func place(_ suggestion: CitySuggestion) async -> ConcertCity? {
        isPlacing = true
        defer { isPlacing = false }
        guard let city = try? await cities.city(for: suggestion) else {
            problem = .failed
            return nil
        }
        return city
    }

    func finish(showing name: String) {
        settled = name
        text = name
        (suggestions, problem) = ([], nil)
    }
}
