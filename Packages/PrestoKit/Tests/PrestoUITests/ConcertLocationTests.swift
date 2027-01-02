import Foundation
import PreferencesTestSupport
import SwiftUI
import Testing
@testable import PrestoUI

/// macOS de mentira: contesta lo que se le dice y cuándo se le dice.
@MainActor
private final class FakeLocation: LocationReading {
    /// Lo que sabe macOS. Presto no se entera hasta `tell()`.
    var permission: LocationPermission
    var onPermissionChange: ((LocationPermission) -> Void)?
    private(set) var asked = 0
    private(set) var reads = 0
    let places = FakePlaces()
    private var waiting: [CheckedContinuation<LocationFix, any Error>] = []

    init(_ permission: LocationPermission) { self.permission = permission }

    func ask() { asked += 1 }
    func read() async throws -> LocationFix {
        reads += 1
        return try await withCheckedThrowingContinuation { waiting.append($0) }
    }

    /// Lo que hace macOS siempre al crear el gestor, tarde lo que tarde.
    func tell() { onPermissionChange?(permission) }

    /// Lo que hace el usuario en el diálogo o en Ajustes del Sistema, también con la app abierta.
    func set(_ new: LocationPermission) {
        permission = new
        tell()
    }

    func answer(_ zone: ConcertZone?) {
        let waiting = waiting
        self.waiting = []
        for reader in waiting { if let zone { reader.resume(returning: LocationFix(zone: zone) { [places] in try await places.name() }) } else { reader.resume(throwing: CocoaError(.featureUnsupported)) } }
    }
}

/// Mapas de mentira: cómo se llama el sitio.
@MainActor
private final class FakePlaces {
    enum Answer { case name(String?), fails, waits }
    var answer = Answer.name(nil)
    private(set) var asked = 0
    /// Las que aún no se han contestado, por orden. Como puede pasar de verdad, cancelarlas no las quita.
    private(set) var waiting: [CheckedContinuation<String?, any Error>] = []

    func name() async throws -> String? {
        asked += 1
        switch answer {
        case .name(let name): return name
        case .fails: throw CocoaError(.featureUnsupported)
        case .waits: return try await withCheckedThrowingContinuation { waiting.append($0) }
        }
    }

    func reply(_ name: String?) { waiting.removeFirst().resume(returning: name) }
}

@MainActor
private final class FakeCities: CitySearching {
    var known: [(name: String, detail: String, zone: ConcertZone)] = [("Puerto Claro", "Costa Inventada", .city), ("Puerto Viejo", "Costa Inventada", .other)]
    var fails = false
    private(set) var asked: [String] = []
    /// No contesta hasta `release()`. Como Mapas, solo atiende a la última pregunta: la siguiente cancela la espera,
    /// aunque sea la misma.
    var waits = false
    private var waiting: CheckedContinuation<Void, any Error>?

    func release() {
        waits = false
        waiting?.resume()
        waiting = nil
    }

    func suggestions(for text: String) async throws -> [CitySuggestion] {
        asked.append(text)
        waiting?.resume(throwing: CancellationError())
        waiting = nil
        if waits { try await withCheckedThrowingContinuation { waiting = $0 } }
        if fails { throw CocoaError(.featureUnsupported) }
        return known.enumerated().filter { $1.name.localizedStandardContains(text) }.map { CitySuggestion(id: $0, title: $1.name, detail: $1.detail) }
    }

    func city(for suggestion: CitySuggestion) async throws -> ConcertCity? {
        if fails { throw CocoaError(.featureUnsupported) }
        return ConcertCity(name: suggestion.name, zone: known[suggestion.id].zone)
    }
}

private extension ConcertZone {
    static let here = ConcertZone(code: "gcpv")!
    static let there = ConcertZone(code: "u33d")!
    static let city = ConcertZone(code: "eycs")!
    static let other = ConcertZone(code: "u09t")!
}

private let sitio = "Villa Serena, Tierra Adentro"
private let puertoClaro = ConcertCity(name: "Puerto Claro", zone: .city)

@MainActor
private final class Rig {
    private let name = ScratchPreferences.name()
    let defaults: UserDefaults
    let system: FakeLocation
    let cities = FakeCities()
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    private(set) var created = 0
    /// Lo que se espera al nombre no acaba hasta `stopWaiting()`.
    private var patience: AsyncStream<Void>.Continuation?
    private(set) var changes: [ConcertSearch?] = []
    private(set) var location: ConcertLocation!

    init(_ permission: LocationPermission = .undecided) {
        defaults = UserDefaults(suiteName: name)!
        system = FakeLocation(permission)
        open()
    }

    /// Cerrar Presto y abrirlo.
    func open() {
        changes = []
        location = ConcertLocation(defaults: defaults, cities: cities, now: { [unowned self] in now }, waitForName: { [weak self] in
            let (stream, end) = AsyncStream<Void>.makeStream()
            self?.patience = end
            for await _ in stream { return }
            throw CancellationError()
        }) { [unowned self] in
            created += 1
            return system
        }
        location.onChange = { [unowned self] in changes.append($0) }
        // El anunciador es de todo el proceso: lo que dijera aquí lo oirían otras pruebas.
        location.finder.say = { _ in }
    }

    /// Encenderla en Ajustes, y que macOS conteste.
    func turnOn() {
        location.usesLocation = true
        system.tell()
    }

    /// Todo lo que hay escrito de los conciertos.
    var written: [String: Data] {
        ["concerts.search", "concerts.lastLocation", "concerts.city"].reduce(into: [:]) { $0[$1] = defaults.data(forKey: $1) }
    }

    /// Ha pasado demasiado rato para seguir diciendo que se busca el nombre.
    func stopWaiting() async {
        patience?.yield()
        await settle()
    }

    func settle() async { for _ in 0..<20 { await Task.yield() } }

    func answer(_ zone: ConcertZone?) async {
        await settle()
        system.answer(zone)
        await settle()
    }

    func close() { defaults.removePersistentDomain(forName: name) }
}

@MainActor
@Suite("Conciertos: la ubicación y la ciudad")
struct ConcertLocationTests {
    /// La regla del dueño, entera: las veinticuatro combinaciones.
    @Test(arguments: [false, true], [LocationPermission.undecided, .granted, .denied])
    func laReglaEnteraConYSinCiudadYConYSinPosición(usesLocation: Bool, permission: LocationPermission) {
        for lastKnown in [nil, ConcertZone.here] {
            for city in [nil, puertoClaro] {
                let choice = ConcertLocation.choose(usesLocation: usesLocation, permission: permission, lastKnown: lastKnown, city: city)
                let expected: ConcertLocation.Choice = if usesLocation, permission == .granted, let lastKnown { .location(lastKnown) } else if let city { .city(city) } else { .nowhere }
                #expect(choice == expected, "posición \(lastKnown != nil), ciudad \(city != nil)")
            }
        }
        // Dicho sin repetir la cuenta: solo con las dos cosas manda la ubicación, y entonces siempre.
        let both = ConcertLocation.choose(usesLocation: usesLocation, permission: permission, lastKnown: .here, city: puertoClaro)
        #expect(both.zone == (usesLocation && permission == .granted ? .here : .city))
    }

    @Test func alAbrirNoSePideNadaNiSeCreaNadaDelSistema() async {
        let rig = Rig()
        defer { rig.close() }
        rig.location.refresh()
        await rig.settle()
        #expect(rig.created == 0 && rig.system.asked == 0 && rig.system.reads == 0)
        #expect(!rig.location.usesLocation && rig.location.search == nil && rig.location.status == .off)
        #expect(rig.changes.isEmpty)
    }

    @Test func elPermisoSePideAlEncenderYLaUbicaciónMandaSobreLaCiudad() async {
        let rig = Rig()
        defer { rig.close() }
        rig.location.setCity(puertoClaro)
        #expect(rig.location.search?.zone == .city && rig.system.asked == 0)
        rig.turnOn()
        #expect(rig.system.asked == 1 && rig.system.reads == 0)
        #expect(rig.location.status == .undecided && rig.location.search?.zone == .city, "mientras no contesta, la ciudad")
        rig.system.set(.granted)
        await rig.settle()
        #expect(rig.system.reads == 1 && rig.location.status == .looking && rig.location.search?.zone == .city)
        await rig.answer(.here)
        #expect(rig.location.search?.zone == .here && rig.location.status == .inUse)
        #expect(rig.location.city == puertoClaro, "la ciudad no se borra")
        // Escribir otra no cambia lo que se busca.
        let count = rig.changes.count
        rig.location.setCity(ConcertCity(name: "Puerto Viejo", zone: .other))
        #expect(rig.location.search?.zone == .here && rig.changes.count == count)
        rig.location.usesLocation = false
        #expect(rig.location.search?.zone == .other && rig.location.status == .off)
    }

    @Test func retirarElPermisoConLaAppAbiertaVuelveALaCiudadYDevolverloALaUbicación() async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.location.setCity(puertoClaro)
        rig.turnOn()
        await rig.answer(.here)
        #expect(rig.system.asked == 0, "ya estaba dado")
        rig.system.set(.denied)
        #expect(rig.location.search?.zone == .city && rig.location.status == .denied)
        #expect(rig.location.usesLocation, "el interruptor es del usuario: se queda como estaba")
        rig.system.set(.granted)
        #expect(rig.location.search?.zone == .city, "no se recuerda dónde estaba")
        await rig.answer(.there)
        #expect(rig.location.search?.zone == .there)
        #expect(rig.changes.map { $0?.zone } == [.city, .here, .city, .there])
    }

    @Test func sinCiudadRetirarElPermisoDejaInicioSinConciertos() async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.turnOn()
        await rig.answer(.here)
        rig.system.set(.denied)
        #expect(rig.location.search == nil && rig.changes.last == .some(nil))
        rig.open()
        rig.system.tell()
        #expect(rig.location.search == nil, "tampoco la próxima vez")
    }

    @Test func retiradoConLaAppCerradaSeDejaDeUsarEnCuantoSeSabe() async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.location.setCity(puertoClaro)
        rig.turnOn()
        await rig.answer(.here)
        rig.system.permission = .denied
        rig.open()
        rig.system.tell()
        #expect(rig.location.search?.zone == .city && rig.location.status == .denied)
        #expect(rig.changes.map { $0?.zone } == [.city])
    }

    /// Ni se queda escrito dónde estaba, ni vale si se devuelve enseguida: pudo irse a otro sitio entretanto.
    @Test(arguments: [LocationPermission.denied, .undecided])
    func retiradoConLaAppCerradaSeOlvidaDóndeEstaba(retired: LocationPermission) async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.turnOn()
        await rig.answer(.here)
        #expect(rig.defaults.data(forKey: "concerts.lastLocation") != nil)
        rig.system.permission = retired
        rig.open()
        rig.location.refresh()
        rig.system.tell()
        #expect(rig.location.search == nil && rig.written.isEmpty && rig.system.asked == 0)
        rig.system.set(.granted)
        #expect(rig.location.search == nil, "no se usa la de antes")
        await rig.answer(.there)
        #expect(rig.system.reads == 2 && rig.location.search?.zone == .there)
    }

    /// macOS puede tardar en decir que el permiso ya estaba dado, o no decirlo nunca. Hasta entonces vale lo guardado, y ni
    /// se escribe nada ni se entera nadie: la fila de conciertos no cambia en cada arranque.
    @Test func hastaQueMacOSContestaValeLoGuardado() async throws {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.location.setCity(puertoClaro)
        rig.turnOn()
        await rig.answer(.here)
        let saved = rig.written, search = try #require(rig.location.search)
        rig.open()
        rig.location.refresh()
        await rig.settle()
        #expect(rig.location.search == search && rig.location.choice == .location(.here))
        #expect(rig.location.status == .inUse, "ni un momento sin permiso")
        // Ni mucho después, si no contesta.
        rig.now += ConcertLocation.readingInterval
        rig.location.refresh()
        await rig.settle()
        #expect(rig.system.reads == 1 && rig.system.asked == 0 && rig.written == saved && rig.changes.isEmpty)
        rig.now -= ConcertLocation.readingInterval
        rig.system.tell()
        rig.location.refresh()
        await rig.settle()
        #expect(rig.location.search == search && rig.system.reads == 1 && rig.written == saved && rig.changes.isEmpty)
    }

    /// Lo que se busca puede ser la ciudad aunque esté encendida: estaba negada la última vez.
    @Test func hastaQueMacOSContestaLaCiudadSiSeUsabaLaCiudad() async throws {
        let rig = Rig(.denied)
        defer { rig.close() }
        rig.location.setCity(puertoClaro)
        rig.turnOn()
        let saved = rig.written, search = try #require(rig.location.search)
        rig.open()
        #expect(rig.location.search == search && rig.location.status == .looking, "no se dice que falta el permiso sin saberlo")
        #expect(ConcertsSection.notice(rig.location)?.action == nil)
        rig.location.setCity(ConcertCity(name: "Puerto Viejo", zone: .other))
        #expect(rig.location.search?.zone == .other, "cambiarla no espera a macOS")
        rig.location.setCity(puertoClaro)
        rig.system.tell()
        #expect(rig.location.search?.zone == .city && rig.location.status == .denied)
        #expect(Set(rig.written.keys) == Set(saved.keys))
    }

    /// Ni dónde está ni la ciudad: con la ubicación mandando, escribir otra ciudad se guarda y no cambia lo que se busca.
    @Test func cambiarLaCiudadSinSaberElPermisoNoQuitaLaUbicación() async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.turnOn()
        await rig.answer(.here)
        rig.open()
        rig.location.setCity(puertoClaro)
        #expect(rig.location.search?.zone == .here && rig.location.city == puertoClaro && rig.changes.isEmpty)
    }

    /// Al abrir no se mira dónde está hasta que la primera página está pintada, conteste macOS antes o después.
    @Test(arguments: [true, false])
    func alAbrirSeMiraConLaPrimeraPáginaPintada(answersFirst: Bool) async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.turnOn()
        await rig.answer(.here)
        rig.now += ConcertLocation.readingInterval
        rig.open()
        if answersFirst { rig.system.tell() } else { rig.location.refresh() }
        await rig.settle()
        #expect(rig.system.reads == 1)
        if answersFirst { rig.location.refresh() } else { rig.system.tell() }
        await rig.answer(.there)
        #expect(rig.system.reads == 2 && rig.location.search?.zone == .there)
    }

    /// Solo se pregunta al encenderla y si falta la respuesta.
    @Test(arguments: [LocationPermission.undecided, .granted, .denied])
    func alEncenderlaSePreguntaSoloSiNoSeHaContestado(permission: LocationPermission) async {
        let rig = Rig(permission)
        defer { rig.close() }
        rig.location.usesLocation = true
        #expect(rig.location.status == .looking && rig.system.asked == 0 && rig.system.reads == 0, "aún no se sabe")
        rig.system.tell()
        await rig.settle()
        #expect(rig.system.asked == (permission == .undecided ? 1 : 0))
        #expect(rig.system.reads == (permission == .granted ? 1 : 0))
        // Olvidar la respuesta en Ajustes del Sistema no saca la pregunta sola.
        rig.system.set(.denied)
        rig.system.set(.undecided)
        #expect(rig.system.asked == (permission == .undecided ? 1 : 0))
    }

    /// Lo que llegue después no vale.
    @Test func apagarlaAntesDeQueMacOSConteste() async throws {
        let rig = Rig(.undecided)
        defer { rig.close() }
        rig.location.setCity(puertoClaro)
        rig.location.usesLocation = true
        let late = try #require(rig.system.onPermissionChange)
        rig.location.usesLocation = false
        #expect(rig.system.onPermissionChange == nil)
        late(.granted)
        await rig.settle()
        #expect(rig.location.status == .off && rig.location.search?.zone == .city)
        #expect(rig.system.asked == 0 && rig.system.reads == 0)
    }

    @Test func loQueLlegaDespuésDeApagarNoVale() async {
        for turnsOff in [true, false] {
            let rig = Rig(.granted)
            defer { rig.close() }
            rig.location.setCity(puertoClaro)
            rig.turnOn()
            await rig.settle()
            if turnsOff { rig.location.usesLocation = false } else { rig.system.set(.denied) }
            await rig.answer(.here)
            #expect(rig.location.search?.zone == .city)
        }
    }

    @Test func siFallaValeLaÚltimaYSiNuncaHuboLaCiudad() async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.location.setCity(puertoClaro)
        rig.turnOn()
        await rig.answer(nil)
        #expect(rig.location.search?.zone == .city && rig.location.status == .failed)
        // Volver a la app enseguida no insiste; más tarde, sí.
        rig.location.refresh()
        await rig.settle()
        #expect(rig.system.reads == 1)
        rig.now += ConcertLocation.retryInterval
        rig.location.refresh()
        await rig.answer(.here)
        #expect(rig.system.reads == 2 && rig.location.search?.zone == .here)
        rig.now += ConcertLocation.readingInterval
        rig.location.refresh()
        await rig.answer(nil)
        #expect(rig.system.reads == 3 && rig.location.search?.zone == .here && rig.location.status == .inUse)
    }

    @Test func seMiraDeVezEnCuandoYNoCadaVez() async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.turnOn()
        await rig.answer(.here)
        rig.open()
        #expect(rig.location.search?.zone == .here, "al abrir, la última, sin esperar")
        rig.system.tell()
        rig.location.refresh()
        await rig.settle()
        #expect(rig.system.reads == 1)
        rig.now += ConcertLocation.readingInterval
        rig.location.refresh()
        await rig.answer(.there)
        #expect(rig.system.reads == 2 && rig.location.search?.zone == .there)
    }

    @Test func elIdentificadorCambiaConLaZonaYSeConservaEntreArranques() async throws {
        let rig = Rig()
        defer { rig.close() }
        rig.location.setCity(puertoClaro)
        let first = try #require(rig.location.search)
        rig.open()
        #expect(rig.location.search == first && rig.changes.isEmpty)
        rig.location.setCity(ConcertCity(name: "Puerto Viejo", zone: .other))
        rig.location.setCity(puertoClaro)
        let again = try #require(rig.location.search)
        #expect(again.zone == first.zone && again.id != first.id, "volver a la de antes tampoco lo repite")
        #expect(!again.id.contains(again.zone.code))
        rig.location.setCity(nil)
        rig.open()
        #expect(rig.location.search == nil && rig.location.city == nil)
    }

    @Test func enUnRegistroUnaZonaNoDiceDóndeEs() {
        let search = ConcertSearch(zone: .here)
        for text in ["\(ConcertZone.here)", String(reflecting: ConcertZone.here), "\(search)", String(reflecting: search), "\(ConcertCity(name: "", zone: .here))"] {
            #expect(!text.contains(ConcertZone.here.code), "\(text)")
        }
        var dumped = ""
        dump(search, to: &dumped)
        #expect(!dumped.contains(ConcertZone.here.code))
    }

    /// Con puntos conocidos: los que usa la web de Apple para esas ciudades.
    @Test(arguments: [(51.5074, -0.1278, "gcpv"), (40.7128, -74.006, "dr5r"), (48.8566, 2.3522, "u09t"), (35.6762, 139.6503, "xn76"), (52.52, 13.405, "u33d"), (38.7078, -9.1389, "eycs")])
    func lasCoordenadasSeQuedanEnCuatroCaracteres(latitude: Double, longitude: Double, code: String) {
        #expect(ConcertZone(latitude: latitude, longitude: longitude)?.code == code)
    }

    @Test func loQueNoEsUnSitioNoEsUnaZona() {
        for code in ["", "gcp", "gcpvj", "GCPV", "aaaa", "gc v"] { #expect(ConcertZone(code: code) == nil, "\(code)") }
        #expect(ConcertZone(latitude: 91, longitude: 0) == nil && ConcertZone(latitude: .nan, longitude: 0) == nil)
        #expect(ConcertZone(latitude: 90, longitude: 180)?.code == "zzzz" && ConcertZone(latitude: -90, longitude: -180)?.code == "0000")
    }

    // MARK: El campo de la ciudad

    @Test func escribirProponeYSoloElegirCambiaLaCiudad() async throws {
        let rig = Rig()
        defer { rig.close() }
        let finder = rig.location.finder
        finder.text = "puerto"
        await finder.textChanged {}
        #expect(finder.suggestions.map(\.title) == ["Puerto Claro", "Puerto Viejo"] && rig.location.city == nil)
        let city = try #require(await finder.place(finder.suggestions[1]))
        rig.location.setCity(city)
        #expect(rig.location.search?.zone == .other && finder.text == "Puerto Viejo, Costa Inventada" && finder.suggestions.isEmpty)
        // El nombre que se queda escrito no se busca otra vez.
        await finder.textChanged {}
        #expect(rig.cities.asked == ["puerto"] && finder.suggestions.isEmpty)
        rig.open()
        #expect(rig.location.finder.text == "Puerto Viejo, Costa Inventada")
    }

    /// Abrir Ajustes con una ciudad guardada no se la manda a nadie.
    @Test func laCiudadGuardadaNoSePreguntaAlAbrirAjustes() async {
        let rig = Rig()
        defer { rig.close() }
        rig.location.setCity(puertoClaro)
        rig.open()
        #expect(rig.location.finder.text == "Puerto Claro")
        await rig.location.finder.textChanged {}
        #expect(rig.cities.asked.isEmpty && rig.location.finder.suggestions.isEmpty)
    }

    @Test func introEligeLoQueHayEscritoYNoLoDeAntes() async {
        let rig = Rig()
        defer { rig.close() }
        let finder = rig.location.finder
        finder.text = "puerto"
        await finder.textChanged {}
        #expect(finder.suggestions.first?.title == "Puerto Claro")
        // Se sigue escribiendo y se pulsa Intro antes de que lleguen las nuevas.
        finder.text = "puerto v"
        #expect(await finder.submit()?.zone == .other)
        // Con las propuestas ya al día no se vuelve a preguntar.
        finder.text = "puerto"
        await finder.textChanged {}
        #expect(await finder.submit()?.zone == .city)
        #expect(rig.cities.asked == ["puerto", "puerto v", "puerto"])
        finder.text = "xqz"
        #expect(await finder.submit() == nil && finder.problem == .nothingFound)
    }

    /// Con Intro y la pausa de escribir a la vez se pregunta una sola vez, sea cual sea la primera.
    @Test(arguments: [true, false])
    func introYLaPausaEsperanLaMismaRespuesta(introFirst: Bool) async {
        let rig = Rig()
        defer { rig.close() }
        let finder = rig.location.finder
        var heard: [String] = []
        finder.say = { heard.append($0) }
        rig.cities.waits = true
        finder.text = "puerto"
        let (pause, end) = AsyncStream<Void>.makeStream()
        let typing = Task { await finder.textChanged { for await _ in pause { break } } }
        await rig.settle()
        if !introFirst { end.yield() }
        await rig.settle()
        let enter = Task { await finder.submit() }
        await rig.settle()
        if introFirst { end.yield() }
        await rig.settle()
        rig.cities.release()
        #expect(await enter.value?.zone == .city, "Intro no elige nada")
        await typing.value
        #expect(rig.cities.asked == ["puerto"] && heard == [L10n.concertsCityMany.text("2")])
    }

    /// Lo escrito es justo el nombre de la ciudad: el campo no cambia al elegirla, y la pausa sigue.
    @Test func trasElegirConIntroLaPausaNoMandaLaCiudadAMapas() async {
        let rig = Rig()
        defer { rig.close() }
        let finder = rig.location.finder
        finder.text = "Puerto Claro, Costa Inventada"
        rig.cities.known[0].name = "Puerto Claro, Costa Inventada"
        rig.cities.known[0].detail = ""
        let (pause, end) = AsyncStream<Void>.makeStream()
        let typing = Task { await finder.textChanged { for await _ in pause { break } } }
        await rig.settle()
        rig.location.setCity(await finder.submit())
        #expect(rig.location.city?.name == finder.text)
        end.yield()
        await typing.value
        #expect(rig.cities.asked.count == 1 && finder.suggestions.isEmpty)
    }

    @Test func siSeSigueEscribiendoTrasIntroNoSeEligeNada() async {
        let rig = Rig()
        defer { rig.close() }
        let finder = rig.location.finder
        finder.text = "puerto"
        rig.cities.waits = true
        let task = Task { await finder.submit() }
        await rig.settle()
        #expect(rig.cities.asked == ["puerto"])
        finder.text = "villa"
        rig.cities.release()
        #expect(await task.value == nil && finder.suggestions.isEmpty, "lo de «puerto» ya no vale")
    }

    @Test func vozOverOyeLoQueApareceDebajoDelCampo() async {
        let rig = Rig()
        defer { rig.close() }
        let finder = rig.location.finder
        var heard: [String] = []
        finder.say = { heard.append($0) }
        for text in ["puerto", "puerto v", "xqz"] {
            finder.text = text
            await finder.textChanged {}
        }
        rig.cities.fails = true
        finder.text = "villa"
        await finder.textChanged {}
        finder.text = ""
        await finder.textChanged {}
        #expect(heard == [L10n.concertsCityMany.text("2"), L10n.concertsCityOne.text, L10n.concertsCityNotFound.text, L10n.concertsCityFailed.text])
    }

    @Test func conLaLetraSiguienteNoSePreguntaPorLaAnterior() async {
        let rig = Rig()
        defer { rig.close() }
        rig.location.finder.text = "puerto"
        await rig.location.finder.textChanged { throw CancellationError() }
        rig.location.finder.text = "p"
        await rig.location.finder.textChanged {}
        #expect(rig.cities.asked.isEmpty)
    }

    @Test func loQueNoSeEncuentraOFallaSeDice() async {
        let rig = Rig()
        defer { rig.close() }
        let finder = rig.location.finder
        finder.text = "xqz"
        await finder.textChanged {}
        #expect(finder.problem == .nothingFound)
        rig.cities.fails = true
        finder.text = "xqzw"
        await finder.textChanged {}
        #expect(finder.problem == .failed && finder.suggestions.isEmpty)
        // Un fallo sí se vuelve a intentar con lo mismo.
        rig.cities.fails = false
        await finder.textChanged {}
        #expect(finder.problem == .nothingFound && rig.cities.asked == ["xqz", "xqzw", "xqzw"])
        rig.cities.fails = true
        #expect(await finder.place(CitySuggestion(id: 0, title: "Puerto Claro", detail: "")) == nil)
        #expect(!finder.isPlacing && rig.location.city == nil)
    }

    // MARK: Cómo se llama el sitio

    /// Se enseña, y nada más: ni es la ciudad elegida, ni se busca en Mapas, ni cambia lo que se pide.
    @Test func conLaUbicaciónLeídaSeSabeCómoSeLlamaElSitio() async throws {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.system.places.answer = .waits
        rig.location.usesLocation = true
        #expect(rig.location.place == .looking)
        rig.system.tell()
        #expect(rig.location.place == .looking)
        await rig.answer(.here)
        let search = try #require(rig.location.search)
        #expect(search.zone == .here && rig.location.place == .looking, "los conciertos no esperan al nombre")
        rig.system.places.reply(sitio)
        await rig.settle()
        #expect(rig.location.place == .named(sitio))
        #expect(rig.location.city == nil && rig.location.finder.text.isEmpty && rig.location.search == search && rig.changes.count == 1)
        await rig.location.finder.textChanged {}
        #expect(rig.cities.asked.isEmpty && rig.defaults.data(forKey: "concerts.city") == nil)

        rig.open()
        #expect(rig.location.place == .named(sitio), "al abrir, en el acto")
        rig.system.tell()
        rig.location.refresh()
        await rig.settle()
        #expect(rig.system.places.asked == 1 && rig.system.reads == 1, "una vez por lectura")
    }

    /// Mapas puede no contestar nunca. Se deja de decir que se busca, y si al final llega, vale.
    @Test func siElNombreNoLlegaSeDiceQueEsAproximada() async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.system.places.answer = .waits
        rig.turnOn()
        await rig.answer(.here)
        #expect(rig.location.place == .looking && ConcertsSection.notice(rig.location)?.text == L10n.locationLooking.text)
        await rig.stopWaiting()
        #expect(rig.location.place == .unnamed && ConcertsSection.notice(rig.location)?.text == L10n.locationInUse.text)
        #expect(rig.location.search?.zone == .here)
        rig.system.places.reply(sitio)
        await rig.settle()
        #expect(rig.location.place == .named(sitio))
    }

    @Test func siElNombreFallaSeVuelveAIntentarSinEsperarALaSiguienteLectura() async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.system.places.answer = .fails
        rig.turnOn()
        await rig.answer(.here)
        #expect(rig.location.place == .unnamed && rig.location.status == .inUse)
        rig.system.places.answer = .name(sitio)
        rig.location.refresh()
        await rig.settle()
        #expect(rig.system.reads == 1, "enseguida no")
        rig.now += ConcertLocation.retryInterval
        rig.location.refresh()
        await rig.answer(.here)
        #expect(rig.system.reads == 2 && rig.location.place == .named(sitio) && rig.changes.count == 1)
    }

    /// En mitad del mar no hay ciudad: eso es una respuesta, y no se insiste.
    @Test func unSitioSinNombreNoSeVuelveAPreguntar() async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.turnOn()
        await rig.answer(.here)
        rig.now += ConcertLocation.retryInterval
        rig.location.refresh()
        await rig.settle()
        #expect(rig.location.place == .unnamed && rig.system.reads == 1 && rig.system.places.asked == 1)
    }

    @Test(arguments: [true, false])
    func elNombreQueLlegaDespuésDeApagarNoVale(turnsOff: Bool) async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.system.places.answer = .waits
        rig.turnOn()
        await rig.answer(.here)
        if turnsOff { rig.location.usesLocation = false } else { rig.system.set(.denied) }
        #expect(rig.location.place == nil)
        rig.system.places.reply(sitio)
        await rig.settle()
        #expect(rig.location.place == nil && rig.written.isEmpty)
        // Ni aunque se vuelva a encender.
        if turnsOff { rig.turnOn() } else { rig.system.set(.granted) }
        await rig.settle()
        #expect(rig.location.place == .looking)
    }

    /// Con el nombre ya sabido, apagarla o perder el permiso lo borra también de las preferencias.
    @Test(arguments: [true, false])
    func elNombreSeOlvidaConLaÚltimaLectura(turnsOff: Bool) async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.system.places.answer = .name(sitio)
        rig.turnOn()
        await rig.answer(.here)
        #expect(rig.location.place == .named(sitio))
        if turnsOff { rig.location.usesLocation = false } else { rig.system.set(.denied) }
        #expect(rig.location.place == nil && rig.written.isEmpty)
    }

    /// El campo es de la ciudad escrita: el sitio se dice en el aviso.
    @Test func conCiudadEscritaElSitioSeDiceEnElAviso() async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.system.places.answer = .name(sitio)
        rig.location.setCity(puertoClaro)
        rig.turnOn()
        await rig.answer(.here)
        #expect(rig.location.finder.text == "Puerto Claro" && rig.location.city == puertoClaro)
        #expect(ConcertsSection.notice(rig.location) == .init(text: L10n.locationOverCityPlace.text(sitio)))
        rig.location.setCity(nil)
        #expect(ConcertsSection.notice(rig.location) == .init(text: L10n.locationInUsePlace.text(sitio)))
    }

    /// Lo que dejó escrito una versión anterior: la zona y la fecha. Las coordenadas no están, así que hay que leer otra vez.
    @Test func unaLecturaGuardadaSinNombreLoConsigueAlAbrir() async throws {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.defaults.set(true, forKey: "concerts.location")
        rig.defaults.set(Data(#"{"zone":"gcpv","date":\#(rig.now.timeIntervalSinceReferenceDate)}"#.utf8), forKey: "concerts.lastLocation")
        rig.open()
        #expect(rig.location.choice == .location(.here) && rig.location.place == .unnamed)
        rig.system.places.answer = .name(sitio)
        rig.system.tell()
        rig.location.refresh()
        #expect(rig.location.place == .looking)
        let search = rig.location.search
        await rig.answer(.here)
        #expect(rig.system.reads == 1 && rig.location.place == .named(sitio) && rig.location.search == search)
    }

    /// Mientras llega el nuevo, el de antes vale solo si se sigue en la misma zona. El de una lectura anterior ya no vale.
    @Test func alCambiarDeSitioElNombreDeAntesNoSeQueda() async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.system.places.answer = .name(sitio)
        rig.turnOn()
        await rig.answer(.here)
        rig.system.places.answer = .waits
        for zone in [ConcertZone.here, .there] {
            rig.now += ConcertLocation.readingInterval
            rig.location.refresh()
            await rig.answer(zone)
            #expect(rig.location.place == (zone == .here ? .named(sitio) : .looking))
        }
        rig.system.places.reply("Puerto Viejo")
        await rig.settle()
        #expect(rig.location.place == .looking, "es el de la lectura de antes")
        rig.system.places.reply("San Telmo")
        await rig.settle()
        #expect(rig.location.place == .named("San Telmo"))
    }

    @Test func siFallaLaLecturaNoHaySitioQueEnseñar() async {
        let rig = Rig(.granted)
        defer { rig.close() }
        rig.turnOn()
        await rig.answer(nil)
        #expect(rig.location.place == nil && rig.location.status == .failed && rig.system.places.asked == 0)
    }

    @Test func vozOverLeeQueEsTuUbicaciónYElNombre() {
        #expect(CityField.label(nil) == L10n.concertsCity.text)
        #expect(CityField.label(.named(sitio)) == "\(L10n.concertsCity.text), \(L10n.locationPlace.text(sitio))")
        #expect(CityField.label(.unnamed).hasSuffix(L10n.locationUnnamed.text) && CityField.label(.looking).hasSuffix(L10n.locationLooking.text))
    }

    // MARK: Lo que dice Ajustes

    @Test func ajustesDiceQuéMandaYCómoSeArregla() async {
        let rig = Rig()
        defer { rig.close() }
        #expect(ConcertsSection.notice(rig.location) == nil)
        rig.location.setCity(puertoClaro)
        rig.turnOn()
        #expect(ConcertsSection.notice(rig.location)?.action == .allowLocation)
        rig.system.set(.denied)
        #expect(ConcertsSection.notice(rig.location) == .init(text: L10n.locationDeniedCity.text("Puerto Claro"), action: .openSystemSettings))
        rig.system.set(.granted)
        await rig.settle()
        #expect(ConcertsSection.notice(rig.location) == .init(text: L10n.locationLooking.text))
        await rig.answer(.here)
        #expect(ConcertsSection.notice(rig.location) == .init(text: L10n.locationOverCity.text))
        rig.location.setCity(nil)
        #expect(ConcertsSection.notice(rig.location) == .init(text: L10n.locationInUse.text))
        rig.system.set(.denied)
        #expect(ConcertsSection.notice(rig.location)?.text == L10n.locationDenied.text)
    }
}

extension MountedTests {
    /// La fila de Conciertos, de verdad en una ventana.
    @MainActor struct ConcertRowTests {
        /// Mientras llega ocupa lo mismo: al rellenarse, lo de debajo no se mueve.
        @Test(arguments: [1.0, 2.0])
        func laFilaQueSeEsperaMideLoMismo(textScale: CGFloat) async throws {
            let source = RecordingSource(), route = Route.shelf(id: "concerts:", title: "Conciertos")
            let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
            let concert = ConcertSummary(day: "10", month: "ENE", venue: "Sala Farola", detail: "Puerto Claro · dom, 19:00")
            let card = MediaCard(id: "1", title: "Ana Ruiz", subtitle: "domingo", route: .concert(id: "1"), concert: concert)
            let shelves = [Shelf(id: "concerts", title: "Conciertos", style: .concerts, items: [], isLoading: true), Shelf(id: "concerts", title: "Conciertos", style: .concerts, items: [card], seeAll: route)]
            var heights: [CGFloat] = []
            for shelf in shelves {
                let view = ShelfView(shelf: shelf, page: root.page(for: root.navigation.current)).fixedSize(horizontal: false, vertical: true)
                    .environment(root).environment(\.pageLayout, PageLayout(width: 1000, textScale: textScale)).environment(\.textScale, textScale)
                let mounted = Mounted(view.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights.append($0) }, size: CGSize(width: 1000, height: 700))
                await mounted.settle()
                mounted.close()
            }
            #expect(heights.count == 2 && heights.first == heights.last && heights[0] > 200, "\(heights)")
        }

        /// El aviso de Ajustes cambia sin que nadie lo toque: VoiceOver lo dice.
        @Test func ajustesDiceEnVozAltaQueHaCambiadoElPermiso() async {
            let rig = Rig(.granted)
            var heard: [String] = []
            defer { rig.close() }
            rig.location.setCity(puertoClaro)
            rig.turnOn()
            let mounted = Mounted(Form { ConcertsSection(location: rig.location, say: { heard.append($0) }) }.formStyle(.grouped), size: CGSize(width: 500, height: 500))
            defer { mounted.close() }
            await mounted.settle()
            await rig.answer(.here)
            #expect(await mounted.until { heard.contains(L10n.locationOverCity.text) })
            rig.system.set(.denied)
            #expect(await mounted.until { heard.contains(L10n.locationDeniedCity.text("Puerto Claro")) })
        }

        /// As it opens the first time, with the location off. A notice about the permission makes it taller, and then it scrolls.
        @Test(arguments: [false, true]) func theSectionInSettingsFitsInItsWindow(hasUpdates: Bool) async throws {
            let rig = Rig()
            defer { rig.close() }
            let editing = SwitchSetting(key: "a", defaults: .temporary()), automatic = SwitchSetting(key: "b", defaults: .temporary())
            let model = SettingsModel(
                source: RecordingSource(), animatedArtwork: editing, crossfade: CrossfadeSetting(isAvailable: true, defaults: .temporary()), libraryEditing: editing,
                concerts: rig.location, automaticUpdates: hasUpdates ? automatic : nil, session: AccountSession(defaults: .temporary())
            )
            let height = SettingsView.idealHeight(hasCrossfade: true, hasConcerts: true, hasUpdates: hasUpdates)
            let mounted = Mounted(SettingsView(model: model).defaultAppStorage(.temporary()), size: CGSize(width: 500, height: height), styleMask: [.titled, .closable, .fullSizeContentView], isAccessible: true)
            defer { mounted.close() }
            #expect(await mounted.until { mounted.element(L10n.concertsCity.text) != nil })
            await mounted.settle()
            let scroll = try #require(mounted.views(NSScrollView.self).first), content = try #require(scroll.documentView)
            // The title bar is over the content, and the height of the window counts it.
            let titleBar = scroll.contentInsets.top
            #expect(titleBar > 0)
            print("Settings with concerts\(hasUpdates ? " and updates" : ""): \(content.frame.height) of \(height)")
            #expect(content.frame.height + titleBar <= scroll.contentSize.height)
            #expect(height - content.frame.height - titleBar < 50, "nor is there a gap at the end")
        }

        /// El sitio se ve en el campo sin estar escrito en él. Al pulsar se escribe como siempre, y si no se elige nada vuelve.
        @Test func elCampoEnseñaElSitioYSePuedeEscribirEncima() async throws {
            let rig = Rig(.granted)
            defer { rig.close() }
            rig.system.places.answer = .name(sitio)
            rig.turnOn()
            await rig.answer(.here)
            let mounted = Mounted(Form { ConcertsSection(location: rig.location, say: { _ in }) }.formStyle(.grouped), size: CGSize(width: 500, height: 500), isAccessible: true, isKey: true)
            defer { mounted.close() }
            let label = CityField.label(.named(sitio)), forget = L10n.concertsForgetCity.text
            #expect(await mounted.until { mounted.element(label) != nil })
            #expect(mounted.element(forget) == nil, "no hay nada que quitar")
            let field = try #require(mounted.views(NSTextField.self).first { $0.isEditable })
            #expect(field.stringValue.isEmpty && (field.placeholderString ?? "").isEmpty)

            #expect(mounted.window.makeFirstResponder(field))
            #expect(await mounted.until { (field.placeholderAttributedString?.string ?? field.placeholderString) == L10n.concertsCityPrompt.text })
            rig.location.finder.text = "xqz"
            #expect(await mounted.until { mounted.element(label) == nil && mounted.element(L10n.concertsCity.text) != nil })
            mounted.window.makeFirstResponder(nil)
            #expect(await mounted.until { rig.location.finder.text.isEmpty && mounted.element(label) != nil })
            #expect(rig.location.city == nil && rig.location.search?.zone == .here)

            rig.location.setCity(puertoClaro)
            #expect(await mounted.until { mounted.element(forget) != nil && field.stringValue == "Puerto Claro" })
            rig.location.setCity(nil)
            rig.location.usesLocation = false
            #expect(await mounted.until { mounted.element(L10n.concertsCity.text) != nil && mounted.element(label) == nil })
        }
    }
}
