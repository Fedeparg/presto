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
    enum Problem: Hashable {
        case nothingFound, failed

        var text: String { (self == .failed ? L10n.concertsCityFailed : .concertsCityNotFound).text }
    }

    var text = ""
    private(set) var suggestions: [CitySuggestion] = []
    private(set) var problem: Problem?
    /// Se está buscando en el mapa la que se ha elegido.
    private(set) var isPlacing = false
    /// A qué contesta lo que se propone. Mientras se escribe, las propuestas de antes siguen a la vista.
    @ObservationIgnored private var answered: String?
    /// Cómo se le dice a VoiceOver lo que aparece debajo del campo.
    @ObservationIgnored var say: (String) -> Void = { Announcer.post($0) }
    /// Lo que hay escrito es la ciudad elegida: no hay nada que proponer.
    @ObservationIgnored private var settled = ""
    @ObservationIgnored private let cities: any CitySearching

    static let maximum = 5
    static let pause = Duration.milliseconds(250)

    init(cities: any CitySearching) { self.cities = cities }

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Hay algo escrito que buscar, y no es la ciudad elegida.
    var hasQuestion: Bool { query.count > 1 && text != settled }

    /// Tras cada cambio en el campo. Quien la llama la cancela con la letra siguiente.
    func textChanged(pause: () async throws -> Void = { try await Task.sleep(for: CityFinder.pause) }) async {
        guard hasQuestion else { return clear() }
        guard (try? await pause()) != nil, answered != query else { return }
        await ask()
    }

    /// Intro: la primera propuesta de lo que hay escrito ahora. Si aún no ha llegado, la espera: la que se ve puede ser
    /// de unas letras antes. `nil` si no hay ninguna, o si entretanto se ha escrito otra cosa.
    func submit() async -> ConcertCity? {
        guard hasQuestion else { return nil }
        let asked = query
        if answered != asked { await ask() }
        guard query == asked, answered == asked, let first = suggestions.first else { return nil }
        return await place(first)
    }

    private func ask() async {
        let asked = query
        do {
            let found = try await cities.suggestions(for: asked)
            guard !Task.isCancelled, query == asked, hasQuestion else { return }
            answered = asked
            suggestions = Array(found.prefix(Self.maximum))
            problem = found.isEmpty ? .nothingFound : nil
        } catch is CancellationError {
            // Se ha preguntado otra cosa.
            return
        } catch {
            guard !Task.isCancelled, query == asked, hasQuestion else { return }
            answered = nil
            (suggestions, problem) = ([], .failed)
        }
        say(problem?.text ?? Self.announcement(suggestions.count))
    }

    static func announcement(_ count: Int) -> String {
        count == 1 ? L10n.concertsCityOne.text : L10n.concertsCityMany.text(count.formatted(.number.locale(L10n.locale)))
    }

    /// `nil` si no se ha podido situar, o si mientras tanto se ha escrito o se ha borrado algo.
    func place(_ suggestion: CitySuggestion) async -> ConcertCity? {
        let written = text
        isPlacing = true
        defer { isPlacing = false }
        let city = try? await cities.city(for: suggestion)
        guard text == written else { return nil }
        guard let city else {
            problem = .failed
            say(Problem.failed.text)
            return nil
        }
        return city
    }

    func finish(showing name: String) {
        settled = name
        text = name
        clear()
    }

    private func clear() { (suggestions, problem, answered) = ([], nil, nil) }
}
