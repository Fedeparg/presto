import Foundation
import GRDB
import Metrics
import MusicAPI
@testable import PrestoUI
@testable import Store
import Testing
@testable import AppCore

private extension ConcertZone {
    static let here = ConcertZone(code: "gcpv")!
    static let there = ConcertZone(code: "u33d")!
}

/// Inicio con el hueco de los conciertos en segundo lugar, y un concierto distinto en cada zona.
private final class ConcertServer: Sendable {
    static let artists = ["gcpv": "Ana Ruiz", "u33d": "Kobo Lane"]
    let fails = Shared(false)
    /// Falla también la portada.
    let isOffline = Shared(false)
    let waits = Shared(false)
    let gate = Gate()
    /// Lo mismo para la portada.
    let homeWaits = Shared(false)
    let homeGate = Gate()
    /// Cambia el nombre de la primera fila y el de quien toca.
    let suffix = Shared("")
    let server: StubServer

    init() {
        let fails = fails, isOffline = isOffline, waits = waits, gate = gate, homeWaits = homeWaits, homeGate = homeGate, suffix = suffix
        server = StubServer { url, _ in
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
            if isOffline.withLock({ $0 }) { return .offline }
            switch url.path {
            case "/v1/me/storefront": return .json(Sample.storefront)
            case "/v1/me/recommendations" where value("types") == "concerts":
                if fails.withLock({ $0 }) { return .offline }
                var reply = StubServer.Reply.json(Sample.page([Self.row(value("geoHashLocation").flatMap { Self.artists[$0] }.map { [Self.concert($0 + suffix.withLock { $0 })] } ?? [])]))
                if waits.withLock({ $0 }) { reply.gate = gate }
                return reply
            case "/v1/me/recommendations":
                var reply = StubServer.Reply.json(Sample.page([
                    Sample.recommendation("rec-1", title: "Top Picks" + suffix.withLock { $0 }, contents: [Sample.album("100", library: false)]), Self.row([]),
                    Sample.recommendation("rec-2", title: "Recently Played", contents: [Sample.album("101", library: false)]),
                ]))
                if homeWaits.withLock({ $0 }) { reply.gate = homeGate }
                return reply
            case let path where path.hasPrefix("/v1/catalog/es/concerts/"): return .json(Sample.page([Self.concert(path.hasSuffix("ce.2") ? "Kobo Lane" : "Ana Ruiz")]))
            default: return .init(status: 404)
            }
        }
    }

    static func row(_ concerts: [[String: Any]]) -> [String: Any] {
        var row = Sample.recommendation("25-x", title: "Concerts", display: concerts.isEmpty ? "MusicConcertsEmptyShelf" : "MusicCoverShelf", seeAll: !concerts.isEmpty, contents: concerts)
        var attributes = row["attributes"] as! [String: Any]
        attributes["kind"] = "concerts-for-you"
        row["attributes"] = attributes
        return row
    }

    static func concert(_ artist: String) -> [String: Any] {
        ["id": artist.hasPrefix("Kobo") ? "ce.2" : "ce.1", "type": "concerts", "attributes": ["name": "\(artist) @ Sala Farola", "startISODateTime": "2027-01-10T19:00:00Z", "timezone": "Europe/Lisbon"],
         "relationships": ["artists": ["data": [["id": "9", "type": "artists", "attributes": ["name": artist]]]]]]
    }

    /// Las zonas por las que se ha preguntado.
    var zones: [String?] {
        server.received.filter { $0.path == "/v1/me/recommendations" }.compactMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }
            .filter { $0.contains { $0.name == "types" && $0.value == "concerts" } }.map { $0.first { $0.name == "geoHashLocation" }?.value }
    }
}

private extension PageContent {
    var shelfTitles: [String] { if case .shelves(_, let shelves) = self { shelves.map(\.title) } else { [] } }
    var concertTitles: [String] {
        switch self {
        case .shelves(_, let shelves): shelves.filter { $0.style == .concerts }.flatMap(\.items).map(\.title)
        case .grid(_, let cards): cards.map(\.title)
        default: []
        }
    }
}

private extension PageContent {
    var isAwaitingConcerts: Bool { if case .shelves(_, let shelves) = self { shelves.contains(where: \.isLoading) } else { false } }
}

/// The concerts of the place have been saved: from then on, so are their pages.
private func hasSavedConcerts(_ store: LocalStore) async -> Bool {
    await eventually { (try? await keys(store).contains { $0.hasPrefix(RawRequest.concertsPrefix) }) == true }
}

/// Las claves de todo lo guardado.
private func keys(_ store: LocalStore) async throws -> [String] {
    try await store.connection.readAsync { try String.fetchAll($0, sql: "SELECT key FROM response") }
}

@MainActor
@Suite("Conciertos: Inicio, «Ver todo» y la ficha")
struct ConcertPageTests {
    private func makeSource(_ music: ConcertServer, store: LocalStore) -> LivePageSource {
        makeSource(music, store: store, library: nil)
    }

    private func makeSource(_ music: ConcertServer, store: LocalStore, library: LibraryService?) -> LivePageSource {
        let access = makeAccess(music.server, store: store)
        let source = LivePageSource(access: access, cache: store.responses, library: library ?? makeLibrary(store, access: access))
        // Nueve días antes de los conciertos inventados.
        source.now = { Date(timeIntervalSince1970: 1_798_800_000) }
        return source
    }

    private func settledState(_ source: LivePageSource, _ route: Route = .home) async -> PageState? {
        await collect(source.states(for: route)) { !$0.isRefreshing && $0.content != nil && $0.content?.isAwaitingConcerts == false }.last
    }

    private func settled(_ source: LivePageSource, _ route: Route = .home) async -> PageContent? { await settledState(source, route)?.content }

    @Test func sinSitioNoSePidenYInicioEsElDeSiempre() async {
        let music = ConcertServer(), source = makeSource(music, store: .inMemory())
        #expect(await settled(source)?.shelfTitles == ["Top Picks", "Recently Played"])
        #expect(music.zones.isEmpty && music.server.count(path: "/v1/me/recommendations") == 1)
    }

    @Test func laFilaVaDondeAppleDejaSuHueco() async throws {
        let music = ConcertServer(), source = makeSource(music, store: .inMemory())
        source.searchConcerts(ConcertSearch(zone: .here))
        let content = try #require(await settled(source))
        #expect(content.shelfTitles == ["Top Picks", "Concerts", "Recently Played"] && content.concertTitles == ["Ana Ruiz"])
        #expect(music.zones == ["gcpv"])
        // La zona solo viaja en su petición.
        #expect(music.server.received.count { $0.absoluteString.contains("gcpv") } == 1)
    }

    @Test func sinHuecoVanAlFinalYSinConciertosNoHayFila() throws {
        let rows = try Sample.decode(Page<Recommendation>.self, Sample.home).data
        let row = try Sample.decode(ConcertRow.self, ConcertServer.row([ConcertServer.concert("Ana Ruiz")]))
        #expect(DisplayMapper.home(rows, concerts: DisplayMapper.shelf(row), title: "").shelfTitles.last == "Concerts")
        let empty = try Sample.decode(ConcertRow.self, ConcertServer.row([]))
        #expect(DisplayMapper.home(rows, concerts: DisplayMapper.shelf(empty), title: "") == DisplayMapper.home(rows, title: ""))
    }

    /// Los conciertos tardan un segundo más: la portada sale sin ellos, con su sitio guardado, y luego se rellena.
    @Test func laPortadaNoEsperaALosConciertosYSinEllosSaleIgual() async throws {
        let music = ConcertServer(), source = makeSource(music, store: .inMemory())
        music.waits.withLock { $0 = true }
        source.searchConcerts(ConcertSearch(zone: .here))
        let states = source.states(for: .home)
        let first = await collect(states) { $0.content != nil }.last
        #expect(first?.content?.shelfTitles == ["Top Picks", "Concerts", "Recently Played"] && first?.content?.isAwaitingConcerts == true)
        #expect(await collect(source.states(for: .home), turns: 50) { !$0.isRefreshing }.last?.content?.isAwaitingConcerts == true)
        music.gate.open()
        #expect(await eventuallyOnMain { source.cachedState(for: .home)?.content?.concertTitles == ["Ana Ruiz"] })

        let broken = ConcertServer(), other = makeSource(broken, store: .inMemory())
        broken.fails.withLock { $0 = true }
        other.searchConcerts(ConcertSearch(zone: .here))
        let last = await settledState(other)
        #expect(last?.content?.shelfTitles == ["Top Picks", "Recently Played"] && last?.errorMessage == nil)
    }

    @Test func alCambiarDeZonaLosDeAntesDejanDeVerseAunqueLosNuevosNoLleguen() async throws {
        let music = ConcertServer(), store = LocalStore.inMemory(), source = makeSource(music, store: store)
        source.searchConcerts(ConcertSearch(zone: .here, id: "uno"))
        _ = await settled(source)
        #expect(await eventually { (try? await keys(store).count { $0.contains("recommendations") }) == 2 })

        music.fails.withLock { $0 = true }
        let states = source.states(for: .home)
        source.searchConcerts(ConcertSearch(zone: .there, id: "dos"))
        // En el acto: lo demás de Inicio se queda, y su sitio, a la espera.
        #expect(source.cachedState(for: .home)?.content?.shelfTitles == ["Top Picks", "Concerts", "Recently Played"])
        #expect(source.cachedState(for: .home)?.content?.concertTitles == [])
        let seen = await collect(states) { !$0.isRefreshing && $0.content?.isAwaitingConcerts == false && $0.content?.concertTitles.isEmpty == true }
        #expect(seen.last?.content?.shelfTitles == ["Top Picks", "Recently Played"])

        music.fails.withLock { $0 = false }
        source.reload(.home)
        #expect(await eventuallyOnMain { source.cachedState(for: .home)?.content?.concertTitles == ["Kobo Lane"] })
        source.searchConcerts(nil)
        #expect(source.cachedState(for: .home)?.content?.shelfTitles == ["Top Picks", "Recently Played"])
        #expect(await eventually { (try? await keys(store).contains { $0.hasPrefix(RawRequest.concertsPrefix) }) == false })
    }

    /// También si la portada aún no se ha guardado, o la caché se ha vaciado.
    @Test func alCambiarDeZonaInicioNoSeQuedaEnBlancoSinCaché() async throws {
        let music = ConcertServer(), store = LocalStore.inMemory(), source = makeSource(music, store: store)
        source.searchConcerts(ConcertSearch(zone: .here))
        _ = await settled(source)
        #expect(await eventually { (try? await keys(store).count { $0.contains("recommendations") }) == 2 })
        try await store.responses.removeAll()
        source.searchConcerts(nil)
        #expect(source.cachedState(for: .home)?.content?.shelfTitles == ["Top Picks", "Recently Played"])
    }

    /// Una respuesta de la zona de antes que llega tarde ni se enseña ni se guarda.
    @Test func loQueLlegaTardeDeLaZonaDeAntesNoCuenta() async throws {
        let music = ConcertServer(), store = LocalStore.inMemory(), source = makeSource(music, store: store)
        music.waits.withLock { $0 = true }
        source.searchConcerts(ConcertSearch(zone: .here, id: "uno"))
        let states = source.states(for: .home)
        #expect(await eventually { music.zones == ["gcpv"] })
        music.waits.withLock { $0 = false }
        source.searchConcerts(ConcertSearch(zone: .there, id: "dos"))
        music.gate.open()
        let seen = await collect(states) { $0.content?.concertTitles.isEmpty == false }
        #expect(seen.last?.content?.concertTitles == ["Kobo Lane"])
        #expect(seen.allSatisfy { $0.content?.concertTitles.contains("Ana Ruiz") != true })
        #expect(await eventually { (try? await keys(store).contains { $0.contains("concerts/dos") }) == true })
        #expect(try await keys(store).allSatisfy { !$0.contains("concerts/uno") })
    }

    @Test func alAbrirSeVenLosGuardadosYLosDeOtraZonaSeOlvidan() async throws {
        let music = ConcertServer(), store = try LocalStore.temporary(), search = ConcertSearch(zone: .here, id: "uno")
        let first = makeSource(music, store: store)
        first.searchConcerts(search)
        _ = await settled(first)
        #expect(await eventually { (try? await keys(store).count { $0.contains("recommendations") }) == 2 })

        let second = makeSource(music, store: store)
        second.searchConcerts(search)
        #expect(second.cachedState(for: .home)?.content?.concertTitles == ["Ana Ruiz"])
        let third = makeSource(music, store: store)
        third.searchConcerts(ConcertSearch(zone: .there, id: "dos"))
        #expect(third.cachedState(for: .home)?.content?.isAwaitingConcerts == true && third.cachedState(for: .home)?.content?.concertTitles == [])
    }

    /// La carga que se deja a medias hay que volver a empezarla, aunque aún no haya nada que enseñar.
    @Test func cambiarDeZonaDuranteLaPrimeraCargaNoDejaInicioParado() async {
        let music = ConcertServer(), source = makeSource(music, store: .inMemory())
        music.homeWaits.withLock { $0 = true }
        let states = source.states(for: .home)
        #expect(await eventually { music.server.received.contains { $0.path == "/v1/me/recommendations" } })
        music.homeWaits.withLock { $0 = false }
        source.searchConcerts(ConcertSearch(zone: .here))
        #expect(await collect(states) { $0.content?.concertTitles == ["Ana Ruiz"] }.last?.content?.shelfTitles == ["Top Picks", "Concerts", "Recently Played"])
        music.homeGate.open()
    }

    /// Lo que se ve, y no solo lo que dice la fuente: la página no cambia lo que enseña por algo a medias y más corto.
    @Test func alCambiarDeZonaLaPáginaAbiertaDejaDeEnseñarlosEnElActo() async {
        let music = ConcertServer(), source = makeSource(music, store: .inMemory())
        source.searchConcerts(ConcertSearch(zone: .here))
        let list = ShelfSource.concerts.route(title: "Concerts")
        let pages = [Route.home, list].map { PageModel(route: $0, source: source, defaults: nil) }
        pages.forEach { page in
            page.say = { _ in }
            page.activate(paint: nil)
        }
        #expect(await eventuallyOnMain { pages.allSatisfy { $0.shown?.concertTitles == ["Ana Ruiz"] } })
        music.waits.withLock { $0 = true }
        source.searchConcerts(ConcertSearch(zone: .there))
        #expect(await eventuallyOnMain { pages.allSatisfy { $0.shown?.concertTitles == [] } }, "siguen los de la zona de antes")
        #expect(pages[0].shown?.shelfTitles == ["Top Picks", "Concerts", "Recently Played"])
        music.gate.open()
        #expect(await eventuallyOnMain { pages.allSatisfy { $0.shown?.concertTitles == ["Kobo Lane"] } })
        pages.forEach { $0.deactivate() }
    }

    // MARK: Actualizar

    @Test func actualizarInicioNoEsperaALosConciertosNiMueveLaFila() async {
        let music = ConcertServer(), source = makeSource(music, store: .inMemory())
        source.searchConcerts(ConcertSearch(zone: .here))
        let page = PageModel(route: .home, source: source, defaults: nil)
        page.say = { _ in }
        page.activate(paint: nil)
        #expect(await eventuallyOnMain { page.shown?.concertTitles == ["Ana Ruiz"] && !page.state.isRefreshing })

        music.waits.withLock { $0 = true }
        music.suffix.withLock { $0 = " 2" }
        page.reload()
        #expect(await eventuallyOnMain { page.shown?.shelfTitles == ["Top Picks 2", "Concerts", "Recently Played"] && !page.isReloading }, "espera a los conciertos")
        #expect(page.shown?.concertTitles == ["Ana Ruiz"], "mientras tanto, los que se veían")

        // Otra vez, con los conciertos aún pendientes: se vuelve a pedir la portada.
        music.suffix.withLock { $0 = " 3" }
        page.reload()
        #expect(await eventuallyOnMain { page.shown?.shelfTitles.first == "Top Picks 3" && !page.isReloading })
        music.gate.open()
        #expect(await eventuallyOnMain { page.shown?.concertTitles == ["Ana Ruiz 3"] })
        #expect(page.shown?.shelfTitles == ["Top Picks 3", "Concerts", "Recently Played"])
        page.deactivate()
    }

    // MARK: Sin red

    /// Inicio guardado y los conciertos no, porque la otra vez fallaron.
    @Test func alAbrirSinRedConInicioGuardadoNoQuedaElHueco() async throws {
        let music = ConcertServer(), store = try LocalStore.temporary(), search = ConcertSearch(zone: .here, id: "uno")
        music.fails.withLock { $0 = true }
        let first = makeSource(music, store: store)
        first.searchConcerts(search)
        #expect(await settled(first)?.shelfTitles == ["Top Picks", "Recently Played"])
        #expect(await eventually { (try? await keys(store).contains { $0.contains("recommendations") }) == true })

        music.isOffline.withLock { $0 = true }
        let second = makeSource(music, store: store)
        second.searchConcerts(search)
        #expect(second.cachedState(for: .home)?.content?.isAwaitingConcerts == true, "mientras se intenta, sí")
        let page = PageModel(route: .home, source: second, defaults: nil)
        page.say = { _ in }
        page.activate(paint: nil)
        #expect(await eventuallyOnMain { page.state.errorMessage != nil })
        #expect(page.shown?.shelfTitles == ["Top Picks", "Recently Played"])

        // Al volver la red, salen.
        music.fails.withLock { $0 = false }
        music.isOffline.withLock { $0 = false }
        page.reload()
        #expect(await eventuallyOnMain { page.shown?.concertTitles == ["Ana Ruiz"] })
        page.deactivate()
    }

    @Test func alCambiarDeZonaSinRedNoQuedaElHueco() async throws {
        let music = ConcertServer(), store = try LocalStore.temporary(), source = makeSource(music, store: store)
        source.searchConcerts(ConcertSearch(zone: .here))
        let page = PageModel(route: .home, source: source, defaults: nil)
        page.say = { _ in }
        page.activate(paint: nil)
        #expect(await eventuallyOnMain { page.shown?.concertTitles == ["Ana Ruiz"] && !page.state.isRefreshing })
        #expect(await eventually { (try? await keys(store).count { $0.contains("recommendations") }) == 2 })
        music.isOffline.withLock { $0 = true }
        source.searchConcerts(ConcertSearch(zone: .there))
        #expect(source.cachedState(for: .home)?.content?.isAwaitingConcerts == true)
        #expect(await eventuallyOnMain { page.state.errorMessage != nil })
        #expect(page.shown?.shelfTitles == ["Top Picks", "Recently Played"])
        page.deactivate()
    }

    /// Donde no hay conciertos no se guarda un sitio en cada actualización.
    @Test func sinConciertosCercaActualizarNoDejaUnHueco() async {
        let music = ConcertServer(), source = makeSource(music, store: .inMemory())
        source.searchConcerts(ConcertSearch(zone: ConcertZone(code: "u09t")!))
        #expect(await settled(source)?.shelfTitles == ["Top Picks", "Recently Played"])
        music.waits.withLock { $0 = true }
        music.suffix.withLock { $0 = " 2" }
        source.reload(.home)
        #expect(await eventuallyOnMain { source.cachedState(for: .home)?.content?.shelfTitles == ["Top Picks 2", "Recently Played"] })
        music.gate.open()
    }

    // MARK: Lo que se borra

    /// Como al abrir Presto tras retirarle el permiso con la app cerrada, y sin ciudad.
    @Test func sinSitioAlAbrirSeBorranLosGuardadosYSusFichas() async throws {
        let music = ConcertServer(), store = try LocalStore.temporary(), search = ConcertSearch(zone: .here, id: "uno")
        try store.state.set(testContext, for: .apiContext)
        let first = makeSource(music, store: store)
        first.searchConcerts(search)
        _ = await settled(first)
        #expect(await hasSavedConcerts(store))
        _ = await settled(first, .concert(id: "ce.1"))
        @Sendable func concerts() async -> Int { ((try? await keys(store)) ?? []).count { $0.contains("concerts") } }
        #expect(await eventually { await concerts() == 2 })
        // Con el mismo sitio no se borra nada.
        let second = makeSource(music, store: store)
        second.searchConcerts(search)
        #expect(second.cachedState(for: .concert(id: "ce.1"))?.content != nil)
        await drain()
        #expect(await concerts() == 2)
        makeSource(music, store: store).searchConcerts(nil)
        #expect(await eventually { await concerts() == 0 }, "siguen en el disco")
    }

    /// Going back to one that was open asks for it again, but does not save where it is.
    @Test func withConcertsOffTheirPagesAreNotSavedAgain() async throws {
        let music = ConcertServer(), store = LocalStore.inMemory()
        try store.state.set(testContext, for: .apiContext)
        let source = makeSource(music, store: store), concert = Route.concert(id: "ce.1")
        @Sendable func isSaved() async -> Bool { ((try? await keys(store)) ?? []).contains { $0.contains("/concerts/ce.1") } }
        source.searchConcerts(ConcertSearch(zone: .here))
        _ = await settled(source)
        #expect(await hasSavedConcerts(store))
        _ = await settled(source, concert)
        #expect(await eventually { await isSaved() })
        source.searchConcerts(nil)
        #expect(await eventually { await !isSaved() })
        source.reload(concert)
        #expect(await settled(source, concert) != nil)
        #expect(music.server.count(path: "/v1/catalog/es/concerts/ce.1") == 2)
        // Saved after it, and by then the concert would have been too.
        _ = await settled(source)
        #expect(await eventually { (try? await keys(store).contains { $0.contains("recommendations") }) == true })
        await drain()
        #expect(await !isSaved())
    }

    /// The page of a concert of the earlier place is still behind, in the history.
    @Test func afterChangingPlaceTheEarlierConcertsAreNotSavedAgain() async throws {
        let music = ConcertServer(), store = LocalStore.inMemory()
        try store.state.set(testContext, for: .apiContext)
        let source = makeSource(music, store: store)
        @Sendable func isSaved(_ id: String) async -> Bool { ((try? await keys(store)) ?? []).contains { $0.contains("/concerts/\(id)") } }
        source.searchConcerts(ConcertSearch(zone: .here, id: "uno"))
        _ = await settled(source)
        #expect(await hasSavedConcerts(store))
        _ = await settled(source, .concert(id: "ce.1"))
        #expect(await eventually { await isSaved("ce.1") })

        source.searchConcerts(ConcertSearch(zone: .there, id: "dos"))
        #expect(await eventually { await !isSaved("ce.1") })
        _ = await settled(source)
        #expect(await eventually { (try? await keys(store).contains { $0.contains("concerts/dos") }) == true })
        source.reload(.concert(id: "ce.1"))
        #expect(await settled(source, .concert(id: "ce.1")) != nil)
        #expect(music.server.count(path: "/v1/catalog/es/concerts/ce.1") == 2)
        // Those of the new place are, and this one was asked for after the other.
        _ = await settled(source, .concert(id: "ce.2"))
        #expect(await eventually { await isSaved("ce.2") })
        await drain()
        #expect(await !isSaved("ce.1"))
    }

    @Test func cerrarLaSesiónBorraTambiénLasFichasAbiertas() async throws {
        for change in [LibraryService.AccountChange.closed, .another, .unknown(isNewToken: false)] {
            let music = ConcertServer(), store = LocalStore.inMemory()
            try store.state.set(testContext, for: .apiContext)
            let library = makeLibrary(store, access: makeAccess(music.server, store: store)), source = makeSource(music, store: store, library: library)
            source.searchConcerts(ConcertSearch(zone: .here))
            _ = await settled(source)
            #expect(await hasSavedConcerts(store))
            _ = await settled(source, .concert(id: "ce.1"))
            #expect(await eventually { (try? await keys(store).contains { $0.contains("/concerts/ce.1") }) == true })
            await library.willForgetAccount?(change)
            #expect(try await keys(store).allSatisfy { !$0.contains("concerts") }, "\(change)")
        }
    }

    /// Ni la clave de lo guardado ni lo que apunta el panel de rendimiento dicen dónde está nadie.
    @Test func laZonaNoQuedaEnLasClavesNiEnLasMedidas() async throws {
        let music = ConcertServer(), store = LocalStore.inMemory(), source = makeSource(music, store: store)
        source.searchConcerts(ConcertSearch(zone: .here, id: "uno"))
        _ = await settled(source)
        _ = await settled(source, ShelfSource.concerts.route(title: "Concerts"))
        #expect(await eventually { (try? await keys(store).contains { $0.hasPrefix("/v1/me/~concerts/uno") }) == true })
        for key in try await keys(store) { #expect(!key.contains("gcpv") && !key.contains(APIParameter.zone), "\(key)") }
        for sample in Metrics.recent { #expect(!sample.detail.contains("gcpv"), "\(sample.name): \(sample.detail)") }
        let context = APIContext(storefront: "es", language: "es")
        let here = RawRequest(concertsNear: ConcertSearch(zone: .here, id: "x"), context: context).cacheKey
        #expect(here == RawRequest(concertsNear: ConcertSearch(zone: .there, id: "x"), context: context).cacheKey, "no sale nada de la zona")
        // Es de la cuenta: se borra al cerrar la sesión.
        #expect(here.hasPrefix(RawRequest.accountPrefix))
    }

    @Test func verTodoSonLosMismosYSinSitioEstáVacío() async throws {
        let music = ConcertServer(), source = makeSource(music, store: .inMemory()), route = ShelfSource.concerts.route(title: "Concerts")
        #expect(ShelfSource(id: ShelfSource.concerts.id) == .concerts)
        source.searchConcerts(ConcertSearch(zone: .here))
        guard case .shelves(_, let shelves) = await settled(source) else { return #expect(Bool(false), "Inicio son filas") }
        #expect(shelves.first { $0.style == .concerts }?.seeAll == route)
        #expect(await settled(source, route) == .grid(title: "Concerts", shelves[1].items))
        source.searchConcerts(nil)
        #expect(source.cachedState(for: route)?.content == .grid(title: "Concerts", []))
    }

    // MARK: Lo que se enseña

    @Test func laTarjetaDiceQuiénCuándoYDóndeEnLaHoraDeLaSala() throws {
        let row = try #require(MusicAPIDecoder.decode(Page<ConcertRow>.self, from: fixture("me-home-concerts")).data.first)
        let cards = row.concerts.map(DisplayMapper.card)
        #expect(cards.map(\.title) == ["Ana Ruiz", "Kobo Lane", "Los Faros with Hotel Norte"])
        // Las siete de la tarde en Londres son las cuatro de la madrugada siguiente en Tokio.
        #expect(cards[0].concert?.day == "11" && cards[0].concert?.venue == "Sala Farola")
        #expect(cards[0].concert?.detail?.hasPrefix("Puerto Claro · ") == true && cards[0].subtitle?.hasSuffix("Sala Farola, Puerto Claro") == true)
        #expect(cards[0].route == .concert(id: "ce.00000001") && !cards[0].isPlayable)
        #expect(cards[0].artwork?.backgroundHex == "203040")
        #expect(cards[2].concert == ConcertSummary() && cards[2].subtitle == nil, "sin fecha ni sala no se inventa nada")
        #expect(Route(name: "concert:ce.00000001") == cards[0].route)
    }

    @Test func lasFechasSeEscribenEnElIdiomaDeLaApp() {
        let date = Date(timeIntervalSince1970: 1_799_607_600), tokyo = TimeZone(identifier: "Asia/Tokyo")
        let spanish = ConcertDates(date, in: tokyo, locale: Locale(identifier: "es_ES")), english = ConcertDates(date, in: tokyo, locale: Locale(identifier: "en_GB"))
        #expect(spanish.day == "11" && spanish.month == "ENE" && spanish.brief == "lun, 4:00")
        #expect(spanish.full.hasPrefix("lunes, 11 de enero de 2027") && spanish.full.hasSuffix("4:00"))
        #expect(english.month == "JAN" && english.full.hasPrefix("Monday") && english.full.contains("2027"))
    }

    private func concert(_ attributes: [String: Any]) throws -> Concert {
        try Sample.decode(Concert.self, ["id": "ce.1", "type": "concerts", "attributes": ["name": "Ana Ruiz @ Sala Farola"].merging(attributes) { $1 }] as [String: Any])
    }

    private func detail(_ content: PageContent) -> ConcertDetail? { if case .concert(let detail) = content { detail } else { nil } }

    /// La hora de aquí no es la de allí: mejor callarla.
    @Test func sinZonaHorariaDeLaSalaNoSeDiceLaHora() throws {
        let concert = try concert(["startISODateTime": "2027-01-10T12:34:00Z", "endISODateTime": "2027-01-10T15:00:00Z"])
        let card = DisplayMapper.card(concert), page = try #require(detail(DisplayMapper.concert(concert)))
        for text in [card.subtitle, card.concert?.detail, page.date] {
            let text = try #require(text)
            #expect(!text.contains(":"), "\(text)")
        }
        #expect(card.concert?.day != nil && page.date?.contains("2027") == true)
    }

    @Test func deVariosDíasSeDicenLasDosFechasYDeMadrugadaNo() throws {
        func dates(_ end: String, _ locale: String = "es_ES") throws -> ConcertDates {
            let start = try #require(try? Date("2027-07-08T17:00:00Z", strategy: .iso8601)), end = try #require(try? Date(end, strategy: .iso8601))
            return ConcertDates(start, until: end, in: TimeZone(identifier: "Europe/Lisbon"), locale: Locale(identifier: locale))
        }
        let festival = try dates("2027-07-11T22:00:00Z"), english = try dates("2027-07-11T22:00:00Z", "en_GB")
        #expect(festival.day == "8" && festival.full.contains("8") && festival.full.contains("11") && festival.full.contains("julio de 2027") && !festival.full.contains(":"))
        #expect(festival.brief.contains("8") && festival.brief.contains("11") && english.full.contains("July 2027") && english.full.contains("11"))
        // La última noche acaba ya en el día 12.
        #expect(try dates("2027-07-12T03:00:00Z").full == festival.full)
        #expect(try dates("2027-07-09T03:30:00Z").full.hasSuffix("18:00"), "una noche sola, aunque acabe al día siguiente")
    }

    @Test func deUnoQueYaPasóNoSeOfrecenEntradas() async throws {
        let ended = try concert(["startISODateTime": "2027-01-10T19:00:00Z", "endISODateTime": "2027-01-10T23:00:00Z", "timezone": "Europe/Lisbon",
                                 "tickets": [["url": "https://example.com/entradas", "vendor": "Entradas Ejemplo"]]])
        func at(_ text: String) throws -> Date { try Date(text, strategy: .iso8601) }
        let during = try #require(detail(DisplayMapper.upcoming(DisplayMapper.concert(ended), at: at("2027-01-10T22:59:00Z"))))
        #expect(!during.isPast && during.tickets.count == 1)
        let after = try #require(detail(DisplayMapper.upcoming(DisplayMapper.concert(ended), at: at("2027-01-10T23:00:00Z"))))
        #expect(after.isPast && after.tickets.isEmpty && after.date == during.date)
        // Sin la hora de acabar no se da por pasado al empezar.
        let open = DisplayMapper.card(try concert(["startISODateTime": "2027-01-10T19:00:00Z"])).concert?.ends
        #expect(try open == at("2027-01-11T01:00:00Z"))
        #expect(DisplayMapper.card(try concert([:])).concert?.ends == nil)

        // Y en la fila y en la lista, tampoco lo que se guardó cuando aún no había pasado.
        let music = ConcertServer(), source = makeSource(music, store: .inMemory()), list = ShelfSource.concerts.route(title: "Concerts")
        source.searchConcerts(ConcertSearch(zone: .here))
        #expect(await settled(source)?.concertTitles == ["Ana Ruiz"])
        #expect(await settled(source, list)?.concertTitles == ["Ana Ruiz"])
        let later = try at("2027-01-11T12:00:00Z")
        source.now = { later }
        #expect(source.cachedState(for: .home)?.content?.shelfTitles == ["Top Picks", "Recently Played"])
        #expect(source.cachedState(for: list)?.content?.concertTitles == [])
    }

    @Test func laFichaSoloLlevaAPáginasSeguras() async throws {
        let concert = try #require(MusicAPIDecoder.decode(Page<Concert>.self, from: fixture("concert-detail")).data.first)
        guard case .concert(let detail) = DisplayMapper.concert(concert) else { return #expect(Bool(false), "no es un concierto") }
        #expect(detail.title == "Ana Ruiz" && detail.event == nil && detail.artists == [ArtistLink(name: "Ana Ruiz", route: .artist(id: "9001", library: false))])
        #expect(detail.venue == "Sala Farola" && detail.address == "Calle del Faro, 12, Puerto Claro, Costa Inventada")
        #expect(detail.tickets.map(\.vendor) == ["Entradas Ejemplo", "example.org"] && detail.tickets.allSatisfy { $0.address.scheme == "https" })
        #expect(detail.webPage?.host() == "music.apple.com" && detail.source == "Agenda Ejemplo")

        let source = makeSource(ConcertServer(), store: .inMemory())
        #expect(await settled(source, .concert(id: "ce.1"))?.title == "Ana Ruiz")
    }

    @Test func elNombreDeUnFestivalNoSePierde() throws {
        let row = try #require(MusicAPIDecoder.decode(Page<ConcertRow>.self, from: fixture("me-home-concerts")).data.first)
        guard case .concert(let detail) = DisplayMapper.concert(row.concerts[1]) else { return #expect(Bool(false), "no es un concierto") }
        #expect(detail.title == "Kobo Lane" && detail.event == "Festival de la Marea Alta 2027")
    }

#if !PRESTO_PUBLICA
    @Test func laZonaDeLasCapturasSaleDeUnaVariableBienEscrita() {
        #expect(ConcertLocation.fixedSearch(["PRESTO_CONCERTS_ZONE": "gcpv"])?.zone == .here)
        #expect(ConcertLocation.fixedSearch([:]) == nil && ConcertLocation.fixedSearch(["PRESTO_CONCERTS_ZONE": "Londres"]) == nil)
    }
#endif
}
