import Foundation
import LibraryTestSupport
import MusicAPI
import Store
import Testing
@testable import AppCore
@testable import PrestoUI

/// En este módulo hay otro `FakeAppleMusic`, el del catálogo.
private typealias FakeLibrary = LibraryTestSupport.FakeAppleMusic

/// La barra lateral de punta a punta: lo que enseña la ventana cuando la app sincroniza, cambia de
/// cuenta o Apple no responde. Todos los datos son inventados.
@MainActor
private final class LiveSidebar {
    let store: LocalStore
    let server = SidebarServer()
    let music: FakeLibrary
    let tokens = UserTokenWatch()
    let service: LibraryService
    let root: RootModel
    private let pages: LivePageSource
    private var following: Task<Void, Never>?

    init(store: LocalStore = .inMemory(), knowsStorefront: Bool = true, configure: (SidebarServer) -> Void = { _ in }) throws {
        self.store = store
        configure(server)
        var content = FakeLibrary.Content()
        content.stationID = "ra.u-uno"
        content.playlists = [Self.playlist("p.1", "Una"), Self.playlist("p.2", "Otra")]
        content.folders = ["p.playlistsroot": [.playlist("p.1"), .playlist("p.2")]]
        music = FakeLibrary(content)
        if knowsStorefront { try store.state.set(testContext, for: .apiContext) }
        let access = makeAccess(server.stub, store: store)
        service = LibraryService(store: store.library, transport: music, tokens: tokens, window: .milliseconds(20))
        pages = LivePageSource(access: access, cache: store.responses, library: service)
        root = RootModel(source: pages, initialRoute: .home, isDebugPanelVisible: false)
        let root = root
        following = Task { await root.followSidebar() }
    }

    static func playlist(_ id: String, _ name: String) -> FakeLibrary.Playlist { .init(id: id, name: name, modified: "2026-01-01T00:00:00Z", tracks: []) }

    var sidebar: SidebarContents { root.sidebar }
    var favorites: [String] { sidebar.playlists.filter(\.isFavorites).map(\.id) }
    func refresh() { pages.refreshSidebar() }

    func shows(_ condition: @escaping @MainActor (SidebarContents) -> Bool) async -> Bool {
        let root = root
        return await eventually { await condition(root.sidebar) }
    }

    func stop() {
        service.stop()
        following?.cancel()
    }
}

@MainActor
@Suite struct SidebarLiveTests {
    /// Es la sincronización la que pone al día fijados, favoritas y cuenta: nadie más los pide.
    @Test func eachSyncRoundBringsWhatIsNotInTheLibrary() async throws {
        let live = try LiveSidebar()
        defer { live.stop() }
        #expect(live.server.stub.received.isEmpty)
        live.service.start()
        #expect(await live.shows { $0.pins.count == 5 && $0.account?.name == "Laura Ejemplo" && $0.playlists.first?.isFavorites == true })
        #expect(live.favorites == ["p.2"])
    }

    /// Con la app abierta, el sistema pasa a otra cuenta y Apple no responde a lo demás: no puede quedar
    /// nada de la anterior a la vista.
    @Test func anotherAccountNeverSeesTheNameThePinsOrTheFavoritesOfThePreviousOne() async throws {
        let live = try LiveSidebar()
        defer { live.stop() }
        live.tokens.note("primero")
        live.service.start()
        #expect(await live.shows { $0.pins.count == 5 && $0.account?.name == "Laura Ejemplo" && $0.playlists.first?.isFavorites == true })
        let asked = live.server.stub.count(path: "/v1/me/library/playlists")

        live.server.isOffline.withLock { $0 = true }
        live.tokens.note("segundo")
        live.music.change { $0.stationID = "ra.u-dos" }
        try await live.service.verifyAccount()
        #expect(await live.shows { $0.pins.isEmpty && $0.account == .unnamed })

        // Vuelve la red: es todo de la cuenta nueva, aunque lo anterior no hubiera caducado.
        live.server.name.withLock { $0 = "Otra Persona" }
        live.server.tags.withLock { $0 = ["p.1": ["favorited"], "p.2": []] }
        live.server.pinned.withLock { $0 = 1 }
        live.server.isOffline.withLock { $0 = false }
        live.service.stop()
        live.service.start()
        #expect(await live.shows { $0.account?.name == "Otra Persona" && $0.pins.count == 1 && $0.playlists.first?.id == "p.1" })
        #expect(live.favorites == ["p.1"])
        #expect(live.server.stub.count(path: "/v1/me/library/playlists") > asked)

        // Y es lo que se ve al abrir la app otra vez.
        #expect(await eventually { (try? live.store.responses.response(forKey: SidebarAccountTests.key)) != nil })
        let relaunched = try LiveSidebar(store: live.store)
        defer { relaunched.stop() }
        #expect(relaunched.sidebar.account?.name == "Otra Persona")
    }

    /// Apple crea la playlist de favoritas al marcar la primera canción: no hay que esperar un día.
    @Test func theFavoritesPlaylistIsFoundAsSoonAsItIsCreated() async throws {
        let live = try LiveSidebar { $0.tags.withLock { $0 = ["p.1": [], "p.2": []] } }
        defer { live.stop() }
        live.service.start()
        #expect(await live.shows { $0.playlists.count == 2 && $0.pins.count == 5 })
        #expect(await eventually { (try? live.store.responses.response(forKey: SidebarFavoritesTests.key)) != nil })
        #expect(live.favorites.isEmpty)

        live.server.tags.withLock { $0["p.3"] = ["favorited"] }
        live.music.change {
            $0.playlists.append(LiveSidebar.playlist("p.3", "Favoritas"))
            $0.folders["p.playlistsroot"]?.append(.playlist("p.3"))
        }
        live.service.syncSoon()
        #expect(await live.shows { $0.playlists.map(\.id) == ["p.3", "p.1", "p.2"] && $0.playlists[0].isFavorites })
    }

    /// Lo mismo cuando la playlist se crea con la pregunta anterior aún de camino, que volverá sin verla: antes
    /// no se volvía a preguntar y no salía la primera hasta el día siguiente.
    @Test func theFavoritesPlaylistIsFoundEvenIfItAppearsWhileBeingAskedFor() async throws {
        let held = Gate(), path = "/v1/me/library/playlists"
        let live = try LiveSidebar {
            $0.tags.withLock { $0 = ["p.1": [], "p.2": []] }
            $0.gates.withLock { $0 = [path: held] }
        }
        defer { live.stop() }
        live.service.start()
        // La primera sincronización, entera: si no, la de después puede juntarse con ella y no ver la nueva.
        #expect(await eventually { await live.service.lastSync != nil })
        #expect(await live.shows { $0.playlists.count == 2 })
        #expect(await eventually { live.server.stub.count(path: path) == 1 })

        live.server.tags.withLock { $0["p.3"] = ["favorited"] }
        live.server.gates.withLock { $0 = [:] }
        live.music.change {
            $0.playlists.append(LiveSidebar.playlist("p.3", "Favoritas"))
            $0.folders["p.playlistsroot"]?.append(.playlist("p.3"))
        }
        live.service.syncSoon()
        #expect(await live.shows { $0.playlists.count == 3 })
        held.open()
        #expect(await live.shows { $0.playlists.map(\.id) == ["p.3", "p.1", "p.2"] && $0.playlists[0].isFavorites })
        #expect(live.server.stub.count(path: path) == 2)
    }

    /// Si la pregunta que estaba de camino ya la trae, no se repite.
    @Test func theFavoritesPlaylistIsNotAskedForTwiceOnceFound() async throws {
        let held = Gate(), path = "/v1/me/library/playlists"
        let live = try LiveSidebar {
            $0.tags.withLock { $0 = ["p.1": [], "p.2": ["favorited"]] }
            $0.gates.withLock { $0 = [path: held] }
        }
        defer { live.stop() }
        live.service.start()
        #expect(await eventually { await live.service.lastSync != nil })
        #expect(await eventually { live.server.stub.count(path: path) == 1 })
        live.music.change {
            $0.playlists.append(LiveSidebar.playlist("p.3", "Otra"))
            $0.folders["p.playlistsroot"]?.append(.playlist("p.3"))
        }
        live.service.syncSoon()
        #expect(await live.shows { $0.playlists.count == 3 })
        held.open()
        #expect(await live.shows { $0.playlists.first?.id == "p.2" && $0.playlists[0].isFavorites })
        await drain()
        #expect(live.server.stub.count(path: path) == 1)
    }

    /// Y cuando ya se sabía que no la había, y se está preguntando otra vez por un cambio anterior.
    @Test func theFavoritesPlaylistIsFoundEvenIfItAppearsWhileBeingAskedForAgain() async throws {
        let held = Gate(), path = "/v1/me/library/playlists"
        let live = try LiveSidebar { $0.tags.withLock { $0 = ["p.1": [], "p.2": []] } }
        defer { live.stop() }
        func add(_ id: String) {
            live.music.change {
                $0.playlists.append(LiveSidebar.playlist(id, "Nueva \(id)"))
                $0.folders["p.playlistsroot"]?.append(.playlist(id))
            }
            live.service.syncSoon()
        }
        live.service.start()
        #expect(await eventually { await live.service.lastSync != nil })
        #expect(await live.shows { $0.playlists.count == 2 })
        // Ya se sabe que no hay ninguna.
        #expect(await eventually { (try? live.store.responses.response(forKey: SidebarFavoritesTests.key)) != nil })
        await drain()
        let asked = live.server.stub.count(path: path)

        live.server.gates.withLock { $0 = [path: held] }
        add("p.3")
        #expect(await eventually { live.server.stub.count(path: path) == asked + 1 })
        #expect(await live.shows { $0.playlists.count == 3 })

        live.server.tags.withLock { $0["p.4"] = ["favorited"] }
        live.server.gates.withLock { $0 = [:] }
        add("p.4")
        #expect(await live.shows { $0.playlists.count == 4 })
        held.open()
        #expect(await live.shows { $0.playlists.first?.id == "p.4" && $0.playlists[0].isFavorites })
        #expect(live.server.stub.count(path: path) == asked + 2)
    }

    /// Una sincronización a medias puede haber leído las playlists antes del cambio: la que se pide entonces no
    /// puede darse por hecha con ella. Es lo que dejaba inestable a la primera de las dos de arriba.
    @Test func aSyncAskedForWhileAnotherRunsReadsAgain() async throws {
        let live = try LiveSidebar(), rounds = Shared(0), isHeld = Shared(false)
        defer { live.stop() }
        let (held, release) = AsyncStream<Void>.makeStream()
        live.music.intercept { request, _ in
            // Con las playlists ya listadas y las pistas de la primera sin llegar.
            if request.contains("playlists/p.1") {
                isHeld.withLock { $0 = true }
                for await _ in held {}
            }
            return nil
        }
        live.service.onRound = { rounds.withLock { $0 += 1 } }
        live.service.start()
        #expect(await eventually { isHeld.withLock { $0 } })

        live.music.change { $0.playlists.append(LiveSidebar.playlist("p.3", "Nueva")) }
        live.music.change { $0.folders["p.playlistsroot"]?.append(.playlist("p.3")) }
        live.service.syncSoon()
        #expect(await eventually { rounds.withLock { $0 } == 2 })
        for _ in 0..<30 { await turn() }
        release.finish()
        #expect(await eventually { (try? live.store.library.playlistTree())?.count == 3 })
    }

    /// El Mac cambia de cuenta mientras la sincronización pedida espera a la que está en marcha: nada de la nueva se
    /// puede leer antes de saber de quién es, porque se guardaría con lo de la anterior. Ni aunque la primera vez
    /// que se pregunta no haya respuesta.
    @Test(arguments: [true, false])
    func anAccountThatChangesDuringTheWaitIsCheckedBeforeReading(answersAtOnce: Bool) async throws {
        let live = try LiveSidebar(), rounds = Shared(0), isHeld = Shared(false), forgotten = Shared(false), mustFail = Shared(false), held = Gate()
        defer { live.stop() }
        live.tokens.note("primero")
        // Una sola: la petición retenida es la última de la que está en marcha.
        live.music.change {
            $0.playlists = [LiveSidebar.playlist("p.1", "Una")]
            $0.folders = ["p.playlistsroot": [.playlist("p.1")]]
        }
        live.music.intercept { request, _ in
            if request.hasPrefix("/v1/me/recommendations"), mustFail.withLock({ fails in defer { fails = false }; return fails }) { throw URLError(.timedOut) }
            if request.contains("playlists/p.1"), !isHeld.withLock({ $0 }) {
                isHeld.withLock { $0 = true }
                // Sin mirar si la han cancelado: una respuesta que ya venía de camino.
                await held.wait()
            }
            return nil
        }
        live.service.onRound = { rounds.withLock { $0 += 1 } }
        live.service.willForgetAccount = { _ in forgotten.withLock { $0 = true } }
        live.service.start()
        #expect(await eventually { isHeld.withLock { $0 } })
        live.service.syncSoon()
        #expect(await eventually { rounds.withLock { $0 } == 2 })
        await drain()
        _ = live.music.takeRequests()

        live.music.change {
            $0.stationID = "ra.u-dos"
            $0.playlists = [LiveSidebar.playlist("p.9", "De otra persona")]
            $0.folders = ["p.playlistsroot": [.playlist("p.9")]]
        }
        forgotten.withLock { $0 = false }
        mustFail.withLock { $0 = !answersAtOnce }
        live.tokens.note("segundo")
        // Se pregunta ya, sin esperar a que acabe la que está en marcha.
        #expect(await eventually { live.music.requestCount == 1 })
        if answersAtOnce { #expect(await eventually { forgotten.withLock { $0 } }) } else { await drain() }
        held.open()
        #expect(await eventually { (try? live.store.library.playlistTree())?.count == 1 && (try? live.store.library.accountID()) == AccountIdentity.digest("ra.u-dos") })
        let asked = live.music.takeRequests().prefix(answersAtOnce ? 1 : 2)
        #expect(asked.allSatisfy { $0.hasPrefix("/v1/me/recommendations") }, "\(asked)")
    }

    /// La fila de la cuenta está siempre que haya sesión, aunque el perfil falle.
    @Test func theAccountRowIsThereEvenIfAppleDoesNotAnswer() async throws {
        let live = try LiveSidebar { $0.hasProfile.withLock { $0 = false } }
        defer { live.stop() }
        #expect(live.sidebar.account == .unnamed, "desde el primer fotograma")
        #expect(SidebarAccount.unnamed.initials.isEmpty)

        // En el primer arranque de todos no se sabe si hay sesión hasta preguntar.
        let first = try LiveSidebar(knowsStorefront: false) { $0.hasProfile.withLock { $0 = false } }
        defer { first.stop() }
        #expect(first.sidebar.account == nil)
        first.service.start()
        #expect(await first.shows { $0.account == .unnamed })

        // Las demás vueltas no insisten.
        for _ in 0..<3 {
            first.refresh()
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(first.server.stub.count(path: "/v1/me/social/profile") == 1)
    }
}
