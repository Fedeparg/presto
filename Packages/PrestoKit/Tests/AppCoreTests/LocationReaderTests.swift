import Foundation
import PreferencesTestSupport
@testable import PrestoUI
import Synchronization
import Testing
@testable import AppCore

/// `locationd` de mentira. Como el de verdad, no deja seguir a quien lo crea hasta que contesta.
private final class StuckLocationd: Sendable {
    private struct State {
        var threads: [Bool] = []
        var calls: [String] = []
        var alive = 0
        var reports: [@Sendable (LocationEvent) -> Void] = []
    }

    private let state = Mutex(State())
    private let answer = DispatchSemaphore(value: 0)
    let permission: LocationPermission

    init(_ permission: LocationPermission) { self.permission = permission }

    /// Contesta a una llamada.
    func reply() { answer.signal() }

    /// Si alguna ha llegado por el hilo principal.
    var wasCalledOnMain: Bool { state.withLock { $0.threads.contains(true) } }
    var calls: [String] { state.withLock { $0.calls } }
    var alive: Int { state.withLock { $0.alive } }
    /// El aviso que recibió cada uno de los creados.
    var reports: [@Sendable (LocationEvent) -> Void] { state.withLock { $0.reports } }

    func connect(_ report: @escaping @Sendable (LocationEvent) -> Void) -> any LocationSystem {
        note("crear")
        // En el principal no se espera: la prueba se quedaría parada en vez de fallar.
        if !Thread.isMainThread { answer.wait() }
        state.withLock {
            $0.alive += 1
            $0.reports.append(report)
        }
        report(.permission(permission))
        return System(self)
    }

    private func note(_ call: String) {
        state.withLock {
            $0.threads.append(Thread.isMainThread)
            $0.calls.append(call)
        }
    }

    private final class System: LocationSystem {
        let owner: StuckLocationd
        init(_ owner: StuckLocationd) { self.owner = owner }
        func ask() { owner.note("preguntar") }
        func locate() { owner.note("leer") }
        deinit {
            owner.note("soltar")
            owner.state.withLock { $0.alive -= 1 }
        }
    }
}

@MainActor
private final class NoCities: CitySearching {
    func suggestions(for text: String) async throws -> [CitySuggestion] { [] }
    func city(for suggestion: CitySuggestion) async throws -> ConcertCity? { nil }
}

@MainActor
@Suite("Conciertos: la ubicación no retiene el hilo principal")
struct LocationReaderTests {
    private static let here = ConcertZone(code: "gcpv")!, there = ConcertZone(code: "u33d")!
    private static let city = ConcertCity(name: "Puerto Claro", zone: ConcertZone(code: "eycs")!)

    private static func location(_ defaults: UserDefaults, _ locationd: StuckLocationd) -> ConcertLocation {
        ConcertLocation(defaults: defaults, cities: NoCities()) { LocationReader { locationd.connect($0) } }
    }

    /// Lo que deja escrito una ejecución anterior, con la ubicación encendida y permitida.
    private static func saved(in defaults: UserDefaults) throws -> ConcertSearch {
        let search = ConcertSearch(zone: here)
        defaults.set(true, forKey: "concerts.location")
        defaults.set(try JSONEncoder().encode(city), forKey: "concerts.city")
        defaults.set(try JSONEncoder().encode(ConcertLocation.Reading(zone: here, date: .distantPast)), forKey: "concerts.lastLocation")
        defaults.set(try JSONEncoder().encode(search), forKey: "concerts.search")
        return search
    }

    /// El 2027-01-01 `locationd` tardó 56 segundos y la app estuvo todo ese tiempo sin ventana. Aquí no contesta hasta que la
    /// prueba se lo dice, y se lo dice cuando `ConcertLocation` ya está creada y en uso: si la esperase, no acabaría nunca.
    @Test func alAbrirNoSeEsperaALocationd() async throws {
        let name = ScratchPreferences.name(), defaults = UserDefaults(suiteName: name)!, locationd = StuckLocationd(.granted)
        defer { defaults.removePersistentDomain(forName: name) }
        let search = try Self.saved(in: defaults)
        let location = Self.location(defaults, locationd)
        var changes: [ConcertSearch?] = []
        location.onChange = { changes.append($0) }
        location.refresh()
        #expect(location.permission == nil && location.search == search && location.status == .inUse)
        #expect(await eventuallyOnMain { locationd.calls == ["crear"] })
        #expect(!locationd.wasCalledOnMain && locationd.alive == 0, "sigue sin contestar")
        #expect(location.search == search && changes.isEmpty)

        locationd.reply()
        #expect(await eventuallyOnMain { locationd.calls == ["crear", "leer"] })
        #expect(location.permission == .granted && location.search == search && changes.isEmpty)
        locationd.reports[0](.fix(LocationFix(zone: Self.there) { nil }))
        #expect(await eventuallyOnMain { location.search?.zone == Self.there })
        #expect(changes.map { $0?.zone } == [Self.there] && !locationd.wasCalledOnMain)
    }

    @Test func retiradoConPrestoCerradoSeOlvidaAlSaberse() async throws {
        let name = ScratchPreferences.name(), defaults = UserDefaults(suiteName: name)!, locationd = StuckLocationd(.denied)
        defer { defaults.removePersistentDomain(forName: name) }
        _ = try Self.saved(in: defaults)
        let location = Self.location(defaults, locationd)
        locationd.reply()
        #expect(await eventuallyOnMain { location.permission == .denied })
        #expect(location.search?.zone == Self.city.zone && defaults.data(forKey: "concerts.lastLocation") == nil)
    }

    /// Lo que conteste a la primera vez no vale para la segunda, y el gestor de cada una se suelta en su hilo.
    @Test func apagarlaYEncenderlaSinQueHayaContestado() async {
        let name = ScratchPreferences.name(), defaults = UserDefaults(suiteName: name)!, locationd = StuckLocationd(.undecided)
        defer { defaults.removePersistentDomain(forName: name) }
        let location = Self.location(defaults, locationd)
        location.usesLocation = true
        #expect(await eventuallyOnMain { locationd.calls == ["crear"] })
        location.usesLocation = false
        locationd.reply()
        #expect(await eventuallyOnMain { locationd.calls == ["crear", "soltar"] }, "no se pregunta nada")
        #expect(location.permission == nil && location.status == .off)

        location.usesLocation = true
        #expect(await eventuallyOnMain { locationd.calls == ["crear", "soltar", "crear"] })
        locationd.reports[0](.permission(.granted))
        await drain()
        #expect(location.permission == nil && location.status == .looking, "es de la vez anterior")
        locationd.reply()
        #expect(await eventuallyOnMain { locationd.calls.last == "preguntar" })
        #expect(location.status == .undecided && !locationd.wasCalledOnMain)
        location.usesLocation = false
        #expect(await eventuallyOnMain { locationd.alive == 0 })
    }

    /// El hilo atiende en orden lo que se le manda, también lo de antes de arrancar, y al acabar suelta lo que tenía.
    @Test func elHiloAtiendeEnOrdenYSeAcaba() async {
        final class Token: Sendable {}
        let seen = Mutex<[Int]>([])
        let isMain = Mutex(false)
        weak var held: Token?
        do {
            let token = Token(), thread = RunLoopThread(name: "app.presto.pruebas")
            held = token
            for index in 0..<50 {
                thread.perform {
                    _ = token
                    if Thread.isMainThread { isMain.withLock { $0 = true } }
                    seen.withLock { $0.append(index) }
                }
            }
            thread.finish { seen.withLock { $0.append(50) } }
        }
        #expect(await eventuallyOnMain { seen.withLock { $0.count } == 51 })
        #expect(seen.withLock { $0 } == Array(0...50) && !isMain.withLock { $0 })
        #expect(await eventuallyOnMain { held == nil })
    }
}
