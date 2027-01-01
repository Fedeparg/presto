import MapKit
import Testing
@testable import AppCore

/// Mapas de mentira: no pregunta a nadie y contesta cuando se le dice.
private final class FakeCompleter: MKLocalSearchCompleter {
    private final class City: MKLocalSearchCompletion, @unchecked Sendable {
        let name: String
        init(_ name: String) { self.name = name }
        override var title: String { name }
        override var subtitle: String { "Costa Inventada" }
    }

    private var fragment = "", cities: [MKLocalSearchCompletion] = [], isAsking = false
    private(set) var asked: [String] = []
    override var queryFragment: String {
        get { fragment }
        set {
            fragment = newValue
            isAsking = true
            asked.append(newValue)
        }
    }
    override var isSearching: Bool { isAsking }
    override var results: [MKLocalSearchCompletion] { cities }

    func answer(_ names: [String]) {
        (cities, isAsking) = (names.map(City.init), false)
        delegate?.completerDidUpdateResults?(self)
    }

    func fail() {
        isAsking = false
        delegate?.completer?(self, didFailWithError: MKError(.serverFailure))
    }
}

@MainActor
@Suite("Las ciudades de Mapas")
struct MapCitiesTests {
    @Test func trasUnFalloNoSalenLasDeAntesYSeVuelveAPreguntar() async throws {
        var made: [FakeCompleter] = []
        let cities = MapCities {
            made.append(FakeCompleter())
            return made[made.count - 1]
        }
        #expect(made.isEmpty, "hasta que alguien escribe no se crea nada")
        func ask(_ text: String, _ reply: (FakeCompleter) -> Void) async throws -> [String] {
            let before = made.reduce(0) { $0 + $1.asked.count }
            let task = Task { try await cities.suggestions(for: text).map(\.title) }
            #expect(await eventuallyOnMain { made.reduce(0) { $0 + $1.asked.count } > before }, "no ha preguntado por \(text)")
            reply(made[made.count - 1])
            return try await task.value
        }
        #expect(try await ask("puer") { $0.answer(["Puerto Claro"]) } == ["Puerto Claro"])
        await #expect(throws: MKError.self) { try await ask("vil") { $0.fail() } }
        #expect(try await ask("vil") { $0.answer(["Villa Serena"]) } == ["Villa Serena"], "salen las de «puer»")
        // Lo mismo otra vez no se pregunta: el sistema no contestaría.
        #expect(try await cities.suggestions(for: "vil").map(\.title) == ["Villa Serena"])
        #expect(made.count == 2 && made[1].asked == ["vil"])
        // Lo que conteste tarde el que falló no cuenta.
        made[0].answer(["Puerto Viejo"])
        #expect(try await cities.suggestions(for: "vil").map(\.title) == ["Villa Serena"])
    }
}
