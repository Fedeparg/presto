import Foundation
import LibrarySync
import LibraryTestSupport
import PreferencesTestSupport
import Store
import Testing

@testable import AppCore
@testable import PrestoUI
@testable import Engine
@testable import EngineTestSupport

/// Lo que se pone cuando de su página solo han llegado las primeras canciones: tiene que acabar sonando entera.
@MainActor
@Suite("Reproducir una página a medio llegar")
struct PartialPagePlaybackTests {
    private let store = LocalStore.inMemory()
    private let gate = Gate()
    private let server: StubServer
    private let source: LivePageSource
    private let player: PlayerCoordinator

    private static let long = Route.playlist(id: "p.2", library: true)
    private static let catalog = Route.playlist(id: "pl.1", library: false)

    init() async throws {
        let gate = gate
        // Una playlist del catálogo en dos páginas. La segunda no llega hasta que se abre la puerta.
        server = StubServer { url, _ in
            switch url.path {
            case "/v1/me/storefront": return .json(Sample.storefront)
            case "/v1/catalog/es/playlists/pl.1":
                let first: [String: Any] = ["data": [Sample.song("1", library: false), Sample.song("2", library: false)], "next": "/v1/catalog/es/playlists/pl.1/tracks?offset=2"]
                return .json(Sample.page([["id": "pl.1", "type": "playlists", "attributes": ["name": "Del catálogo"], "relationships": ["tracks": first]]]))
            case "/v1/catalog/es/playlists/pl.1/tracks":
                var reply = StubServer.Reply.json(Sample.page([Sample.song("3", library: false), Sample.song("4", library: false, explicit: true)]))
                reply.gate = gate
                return reply
            default: return .offline
            }
        }
        try store.state.set(testContext, for: .apiContext)
        let access = makeAccess(server, store: store)
        let music = LibraryTestSupport.FakeAppleMusic(.small())
        try await LibrarySynchronizer(library: store.library, transport: music).sync()
        source = LivePageSource(access: access, cache: store.responses, library: LibraryService(store: store.library, transport: music))
        let backend = FakeBackend()
        player = PlayerCoordinator(state: store.state) { PlayerEngine(backend: backend) }
        source.player = player
    }

    private var bar: PlayerBarModel { player.bar }
    /// Lo que suena y lo que viene después.
    private var titles: [String] {
        let entries = [bar.queue.current].compactMap { $0 } + bar.queue.upcoming
        return entries.map(\.title)
    }
    private var queued: Int { titles.count }

    private func wait(_ what: Comment, until condition: () -> Bool) async {
        #expect(await eventuallyOnMain(condition), what)
    }

    /// Para cuando lo que se comprueba es que no pasa nada.
    private func settle() async { await drain() }

    /// Abre la página del catálogo y espera a que se vean las primeras.
    private func openCatalog() async -> Task<Void, Never> {
        let states = source.states(for: Self.catalog)
        let watching = Task { for await _ in states {} }
        await wait("llegan las primeras") { source.cachedState(for: Self.catalog)?.content != nil }
        #expect(source.cachedState(for: Self.catalog)?.isPartial == true)
        return watching
    }

    enum Order: CaseIterable { case card, header, row }

    @Test("Una playlist larga de la biblioteca suena en el acto y entera", arguments: Order.allCases)
    func longLibraryPlaylist(order: Order) async throws {
        switch order {
        case .card: source.play(MediaCard(id: "p.2", title: "Larga", route: Self.long))
        case .header: source.playAll(in: Self.long, shuffled: false)
        case .row:
            guard case .detail(_, let rows, _) = source.cachedState(for: Self.long)?.content else { Issue.record("Falta la playlist"); return }
            source.play(rows[0], in: Self.long)
        }
        #expect(bar.nowPlaying != nil && queued == 100, "no espera a las demás")
        await wait("llegan las demás") { queued == 230 }
        let saved = try store.library.tracks(ofPlaylist: "p.2").map(\.song.title)
        #expect(titles == saved)
    }

    @Test("Con el aleatorio de la barra puesto, lo que llega después se mezcla con lo pendiente", arguments: Order.allCases, [true, false])
    func shuffleIsOn(order: Order, before: Bool) async throws {
        // El aleatorio se conserva de lo que sonaba antes, o se pone mientras llega el resto.
        if before {
            source.play(TrackRow(id: "77", title: "Suelta", artist: "Ana"), in: .home)
            bar.actions.toggleShuffle?()
        }
        switch order {
        case .card: source.play(MediaCard(id: "p.2", title: "Larga", route: Self.long))
        case .header: source.playAll(in: Self.long, shuffled: false)
        case .row:
            guard case .detail(_, let rows, _) = source.cachedState(for: Self.long)?.content else { Issue.record("Falta la playlist"); return }
            source.play(rows[0], in: Self.long)
        }
        #expect(queued == 100, "suena en el acto")
        if !before { bar.actions.toggleShuffle?() }
        #expect(bar.nowPlaying?.isShuffled == true)
        await wait("llegan las demás") { queued == 230 }

        let saved = try store.library.tracks(ofPlaylist: "p.2").map(\.song.title)
        #expect(titles.first == saved.first && titles.sorted() == saved.sorted())
        // De las 130 que llegan después, entre las 100 primeras de la cola tocan unas 56.
        let late = Set(saved.dropFirst(100))
        #expect((20...90).contains(titles.prefix(100).count { late.contains($0) }))
        bar.actions.toggleShuffle?()
        #expect(titles == saved, "al quitarlo vuelve el orden de la playlist")
    }

    @Test("Una playlist larga del catálogo, sin abrir, también")
    func catalogCard() async {
        source.play(MediaCard(id: "pl.1", title: "Del catálogo", route: Self.catalog))
        await wait("suenan las primeras") { queued == 2 }
        // Cambiar de canción mientras llega el resto no lo cancela.
        bar.actions.next?()
        gate.open()
        await wait("llegan las demás") { bar.queue.upcoming.count == 2 }
        #expect(titles == ["Canción 2", "Canción 3", "Canción 4"])
        #expect(bar.queue.upcoming.last?.isExplicit == true)
        #expect(bar.queue.sourceTitle == "Del catálogo")
    }

    @Test("Aleatorio espera a tenerlas todas")
    func shuffleWaits() async {
        let watching = await openCatalog()
        source.playAll(in: Self.catalog, shuffled: true)
        #expect(bar.nowPlaying?.title == "Del catálogo" && bar.nowPlaying?.isLoading == true)
        #expect(bar.queue.current == nil)
        gate.open()
        await wait("suenan todas") { queued == 4 }
        #expect(bar.nowPlaying?.isShuffled == true)
        watching.cancel()
    }

    @Test("Mientras falta parte de la lista, su última canción no es el final: no se busca con qué seguir")
    func autoplayWaitsForTheRest() async {
        @MainActor final class Asked { var after: [String] = [] }
        let asked = Asked(), watching = await openCatalog()
        player.connectAutoplay([{ @MainActor request in
            asked.after.append(request.seeds.first?.id ?? "")
            return []
        }])
        bar.actions.toggleAutoplay?()
        source.playAll(in: Self.catalog, shuffled: false)
        bar.actions.next?()
        await wait("suena la segunda, sin nada detrás") { player.engineStatus == .playing && titles == ["Canción 2"] }
        await settle()
        #expect(asked.after.isEmpty)
        gate.open()
        await wait("llegan las demás") { queued == 3 }
        await wait("ahora sí, y parecidas a la última") { asked.after == ["4"] }
        watching.cancel()
    }

    enum Change: CaseIterable { case another, clear }

    @Test("Lo que falta por llegar no se cuela en lo que se pone después ni en una cola vaciada", arguments: Change.allCases)
    func laterOrdersWin(change: Change) async {
        let watching = await openCatalog()
        source.playAll(in: Self.catalog, shuffled: false)
        #expect(queued == 2)
        switch change {
        case .another: source.play(TrackRow(id: "77", title: "Suelta", artist: "Ana"), in: .home)
        case .clear: bar.actions.clearUpcoming?()
        }
        gate.open()
        await wait("llega la página") { source.cachedState(for: Self.catalog)?.isPartial == false }
        await settle()
        #expect(queued == 1)
        watching.cancel()
    }

    @Test("«Reproducir a continuación» espera a tenerlas todas")
    func enqueueWaits() async {
        let watching = await openCatalog()
        source.enqueue(MediaCard(id: "pl.1", title: "Del catálogo", route: Self.catalog), next: true)
        await settle()
        #expect(queued == 0)
        gate.open()
        await wait("están todas") { queued == 4 }
        watching.cancel()
    }

    // MARK: Ordenada o buscando en ella

    /// La ventana en esa página, con `change` ya hecho sobre las dos primeras.
    private func window(over source: LivePageSource, _ change: (PageModel) -> Void) async -> (root: RootModel, page: PageModel) {
        let root = RootModel(source: source, initialRoute: Self.catalog, isDebugPanelVisible: false, defaults: UserDefaults(suiteName: ScratchPreferences.name())!)
        let page = root.page(for: root.navigation.current)
        page.say = { _ in }
        page.activate(paint: nil)
        await wait("se ven las primeras") { page.shown?.tracks.count == 2 }
        change(page)
        return (root, page)
    }

    @Test("Ordenada, «Reproducir» espera a tenerlas todas: la primera puede ser de las que faltan", arguments: [false, true])
    func sortedPageWaits(shuffled: Bool) async {
        let (root, page) = await window(over: source) { $0.sort(by: ListSort(.title, reversed: true)) }
        #expect(page.shown?.tracks.map(\.title) == ["Canción 2", "Canción 1"])
        root.playAll(in: Self.catalog, shuffled: shuffled)
        #expect(bar.nowPlaying?.title == "Del catálogo" && bar.nowPlaying?.isLoading == true && bar.queue.current == nil)
        gate.open()
        await wait("suenan todas") { queued == 4 }
        #expect(bar.nowPlaying?.isShuffled == shuffled && bar.queue.sourceTitle == "Del catálogo")
        if shuffled { #expect(titles.sorted() == (1...4).map { "Canción \($0)" }) } else { #expect(titles == (1...4).reversed().map { "Canción \($0)" }) }
    }

    @Test("Ordenada, una fila suena en el acto, y lo que llega después entra en su sitio")
    func sortedRowIsCompleted() async {
        let (root, page) = await window(over: source) { $0.sort(by: ListSort(.title, reversed: true)) }
        root.play(page.shown!.tracks[0], in: Self.catalog)
        #expect(titles == ["Canción 2", "Canción 1"], "no espera a las demás")
        gate.open()
        await wait("llegan las demás") { bar.queue.history.count == 2 }
        // Son la 4 y la 3: van antes que la pulsada.
        #expect(bar.queue.history.map(\.title) == ["Canción 4", "Canción 3"] && titles == ["Canción 2", "Canción 1"])
    }

    @Test("Buscando en ella suenan en el acto las que se ven, y luego las que falten de lo buscado")
    func filteredPageIsCompleted() async {
        let (root, _) = await window(over: source) { $0.filter("canción") }
        root.playAll(in: Self.catalog, shuffled: false)
        #expect(titles == ["Canción 1", "Canción 2"])
        gate.open()
        await wait("llegan las demás") { queued == 4 }
        #expect(titles == (1...4).map { "Canción \($0)" })
    }

    @Test("Ordenada y sin red, suena lo que hay y se dice que faltan", arguments: [false, true])
    func sortedMissingSongsAreAnnounced(row: Bool) async {
        let (source, player, messages) = await relaunched(offline: true)
        let (root, page) = await window(over: source) { $0.sort(by: ListSort(.title, reversed: true)) }
        if row { root.play(page.shown!.tracks[0], in: Self.catalog) } else { root.playAll(in: Self.catalog, shuffled: false) }
        await wait("avisa") { !messages.withLock { $0 }.isEmpty }
        #expect(count(player) == 2 && messages.withLock { $0 } == [Strings.text("error.incomplete")])
    }

    @Test("Con la lista ya entera no se espera nada")
    func sortedWholePage() async {
        gate.open()
        let root = RootModel(source: source, initialRoute: Self.catalog, isDebugPanelVisible: false, defaults: UserDefaults(suiteName: ScratchPreferences.name())!)
        let page = root.page(for: root.navigation.current)
        page.activate(paint: nil)
        await wait("llega entera") { page.shown?.tracks.count == 4 && !page.state.isPartial }
        page.sort(by: ListSort(.title, reversed: true))
        root.playAll(in: Self.catalog, shuffled: false)
        #expect(titles == (1...4).reversed().map { "Canción \($0)" })
    }

    /// La app abierta otra vez con solo la primera parte en disco. El resto llega, o no hay red.
    private func relaunched(offline: Bool) async -> (LivePageSource, PlayerCoordinator, Shared<[String]>) {
        let watching = await openCatalog(), store = store
        #expect(await eventually { (try? await store.responses.statistics().entryCount) == 1 })
        watching.cancel()
        let access = makeAccess(offline ? StubServer { _, _ in .offline } : server, store: store)
        let source = LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access)), backend = FakeBackend()
        let player = PlayerCoordinator(state: store.state) { PlayerEngine(backend: backend) }
        source.player = player
        let messages = Shared<[String]>([]), notices = source.libraryNotices()
        Task { for await notice in notices { messages.withLock { $0.append(notice.message) } } }
        #expect(source.cachedState(for: Self.catalog)?.content?.trackTitles.count == 2)
        // Después de leer lo guardado: la app de antes sigue viva y también guardaría el resto.
        if !offline { gate.open() }
        return (source, player, messages)
    }

    private func count(_ player: PlayerCoordinator) -> Int { (player.bar.queue.current == nil ? 0 : 1) + player.bar.queue.upcoming.count }

    @Test("Con lo guardado a medias y red, acaba sonando entera", arguments: [Order.card, .header])
    func partialCacheIsCompleted(order: Order) async {
        let (source, player, messages) = await relaunched(offline: false)
        if order == .card { source.play(MediaCard(id: "pl.1", title: "Del catálogo", route: Self.catalog)) } else { source.playAll(in: Self.catalog, shuffled: false) }
        #expect(count(player) == 2, "suena en el acto")
        await wait("llegan las demás") { count(player) == 4 }
        #expect(messages.withLock { $0 }.isEmpty)
    }

    @Test("Sin red suena lo que hay, y se dice que faltan", arguments: [false, true])
    func missingSongsAreAnnounced(shuffled: Bool) async {
        let (source, player, messages) = await relaunched(offline: true)
        if shuffled { source.playAll(in: Self.catalog, shuffled: true) } else { source.play(MediaCard(id: "pl.1", title: "Del catálogo", route: Self.catalog)) }
        await wait("avisa") { !messages.withLock { $0 }.isEmpty }
        #expect(count(player) == 2 && messages.withLock { $0 } == [Strings.text("error.incomplete")])
    }

    @Test("Sin red no se añade a la cola media lista: se dice por qué, y se puede volver a pedir", arguments: [true, false])
    func halfAListIsNotEnqueued(next: Bool) async {
        let (source, player, messages) = await relaunched(offline: true)
        // La segunda vez, la página ya tiene un error de la primera.
        for attempt in 1...2 {
            source.enqueue(MediaCard(id: "pl.1", title: "Del catálogo", route: Self.catalog), next: next)
            await wait("avisa") { messages.withLock { $0 }.count == attempt }
        }
        #expect(count(player) == 0 && Set(messages.withLock { $0 }) == [Strings.text("error.offline")])
    }

    @Test("Lo que se guardó a medias no se toma por entero al volver a abrir la app")
    func partialCacheIsNotWhole() async throws {
        let watching = await openCatalog()
        let store = store
        #expect(await eventually { (try? await store.responses.statistics().entryCount) == 1 })
        watching.cancel()
        let relaunched = LivePageSource(access: makeAccess(StubServer { _, _ in .offline }, store: store), cache: store.responses, library: makeLibrary(store, access: makeAccess(server, store: store)))
        let state = try #require(relaunched.cachedState(for: Self.catalog))
        #expect(state.content?.trackTitles.count == 2 && state.isPartial)
    }
}
