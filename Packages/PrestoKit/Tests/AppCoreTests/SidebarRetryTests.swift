import Foundation
import MusicAPI
import Store
import Testing
@testable import AppCore
@testable import PrestoUI

/// Sin sesión no hay cuenta que enseñar; al iniciarla, aparece sin esperar.
@MainActor
@Suite(.timeLimit(.minutes(1))) struct SidebarSessionTests {
    @Test func withoutSessionThereIsNoAccountRow() async throws {
        let server = SidebarServer(), store = LocalStore.inMemory()
        server.hasSession.withLock { $0 = false }
        let source = server.source(store)
        #expect(source.cachedSidebar().account == nil)
        var accounts = source.sidebarAccount().makeAsyncIterator()
        source.refreshSidebar()
        #expect(await accounts.next() == .some(nil))
        #expect(server.stub.count(path: "/v1/me/social/profile") == 0)

        server.hasSession.withLock { $0 = true }
        source.refreshSidebar()
        #expect(await accounts.next()??.name == "Laura Ejemplo")
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1))) struct SidebarRetryTests {
    private final class Clock { var now = Date(timeIntervalSince1970: 1_800_000_000) }

    @Test func theWaitGrowsUpToAnHour() {
        let store = LocalStore.inMemory(), access = makeAccess(SidebarServer().stub, store: store)
        let account = SidebarDetail(name: "account", recipe: Recipes.account, empty: .unnamed, access: access, cache: store.responses)
        #expect([1, 2, 3, 4, 5, 50].map(account.wait(afterFailures:)) == [900, 3600, 3600, 3600, 3600, 3600])
        let pins = SidebarDetail(name: "pins", recipe: Recipes.pins, empty: [], access: access, cache: store.responses)
        #expect([1, 2, 50].map(pins.wait(afterFailures:)) == [900, 900, 900])
    }

    @Test func aFailureWaitsBeforeAskingAgainAndASuccessForgetsIt() async throws {
        let (server, store, clock) = (SidebarServer(), LocalStore.inMemory(), Clock())
        server.hasProfile.withLock { $0 = false }
        let detail = SidebarDetail(name: "account", recipe: Recipes.account, empty: .unnamed, access: makeAccess(server.stub, store: store), cache: store.responses) { clock.now }
        var values = detail.subscribe().makeAsyncIterator()
        func asked() -> Int { server.stub.count(path: "/v1/me/social/profile") }

        detail.refresh()
        #expect(await values.next() == .unnamed)
        clock.now += 899
        detail.refresh()
        try await Task.sleep(for: .milliseconds(50))
        #expect(asked() == 1)
        clock.now += 1
        detail.refresh()
        #expect(await values.next() == .unnamed)
        #expect(asked() == 2)
        // El segundo fallo espera una hora.
        clock.now += 3599
        detail.refresh()
        try await Task.sleep(for: .milliseconds(50))
        #expect(asked() == 2)

        server.hasProfile.withLock { $0 = true }
        clock.now += 1
        detail.refresh()
        #expect(await values.next()?.name == "Laura Ejemplo")
        // Al caducar se vuelve a pedir, y otro fallo empieza otra vez por un cuarto de hora.
        server.hasProfile.withLock { $0 = false }
        clock.now += 86_401
        #expect(await refresh(detail, server, asks: 4))
        clock.now += 900
        #expect(await refresh(detail, server, asks: 5))
    }

    /// La espera era de la cuenta anterior.
    @Test func forgettingTheAccountForgetsTheWait() async throws {
        let (server, store) = (SidebarServer(), LocalStore.inMemory())
        server.hasProfile.withLock { $0 = false }
        let detail = SidebarDetail(name: "account", recipe: Recipes.account, empty: .unnamed, access: makeAccess(server.stub, store: store), cache: store.responses)
        #expect(await refresh(detail, server, asks: 1))
        #expect(await refresh(detail, server, asks: 1))
        detail.reset()
        #expect(await refresh(detail, server, asks: 2))
    }

    /// Si después de `refresh()` se ha pedido el perfil esas veces en total, ni una más.
    private func refresh(_ detail: SidebarDetail<ListRecipe<SocialProfile, SidebarAccount>>, _ server: SidebarServer, asks expected: Int) async -> Bool {
        detail.refresh()
        let arrived = await eventually { server.stub.count(path: "/v1/me/social/profile") >= expected }
        // Lo que tardaría en salir otra, y en apuntarse el fallo de esta.
        try? await Task.sleep(for: .milliseconds(80))
        return arrived && server.stub.count(path: "/v1/me/social/profile") == expected
    }

    /// Sin conexión no se ha llegado a preguntar: al volver no hay que esperar un cuarto de hora.
    @Test func beingOfflineDoesNotCount() async throws {
        let (server, store) = (SidebarServer(), LocalStore.inMemory())
        try store.state.set(testContext, for: .apiContext)
        server.isOffline.withLock { $0 = true }
        let detail = SidebarDetail(name: "account", recipe: Recipes.account, empty: .unnamed, access: makeAccess(server.stub, store: store), cache: store.responses)
        var values = detail.subscribe().makeAsyncIterator()
        detail.refresh()
        #expect(await values.next() == .unnamed)
        server.isOffline.withLock { $0 = false }
        detail.refresh()
        #expect(await values.next()?.name == "Laura Ejemplo")
    }

    /// La red vuelve con una petición de antes aún sin acabar: la nueva no se puede perder, porque la siguiente vuelta
    /// de la sincronización tarda cinco minutos.
    @Test func askingAgainWhileAnOfflineRequestFailsIsNotLost() async throws {
        let (server, store, old) = (SidebarServer(), LocalStore.inMemory(), Gate())
        try store.state.set(testContext, for: .apiContext)
        let path = "/v1/me/social/profile"
        server.isOffline.withLock { $0 = true }
        server.gates.withLock { $0 = [path: old] }
        let detail = SidebarDetail(name: "account", recipe: Recipes.account, empty: .unnamed, access: makeAccess(server.stub, store: store), cache: store.responses)
        detail.refresh()
        #expect(await eventually { server.stub.count(path: path) == 1 })
        server.isOffline.withLock { $0 = false }
        server.gates.withLock { $0 = [:] }
        detail.refresh()
        old.open()
        #expect(await eventually { @MainActor in detail.current()?.name == "Laura Ejemplo" })
        #expect(server.stub.count(path: path) == 2)
    }

    /// La respuesta se guarda en disco antes de entregarse. Si en ese momento alguien pregunta qué se sabe,
    /// quien escucha también se tiene que enterar: después ya no llega como nueva.
    @Test func whatIsReadFromDiskReachesTheListeners() async throws {
        let (server, store) = (SidebarServer(), LocalStore.inMemory())
        try store.state.set(testContext, for: .apiContext)
        let access = makeAccess(server.stub, store: store)
        let detail = SidebarDetail(name: "account", recipe: Recipes.account, empty: .unnamed, access: access, cache: store.responses)
        var values = detail.subscribe().makeAsyncIterator()
        detail.reset()
        #expect(await values.next() == .unnamed)
        let ready = try await access.ready()
        _ = try await RecipeRunner.load(Recipes.account, client: ready.client, context: ready.context, cache: store.responses)
        #expect(await eventually { await detail.current()?.name == "Laura Ejemplo" })
        #expect(await values.next()?.name == "Laura Ejemplo")
    }
}
