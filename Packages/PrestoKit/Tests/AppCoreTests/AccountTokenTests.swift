import Foundation
import MusicAPI
import Store
import Testing
@testable import AppCore

/// El sistema de verdad: da un token distinto cada vez que se le pide renovarlo.
private struct RenewingTokens: UserTokenProviding {
    let current = Shared("t0")
    let renewals = Shared(0)
    /// Si no recuerda el renovado, al pedirlo sin forzar vuelve a dar el viejo.
    var remembers = true
    var delay: Duration?

    func userToken(developerToken: String, forceRefresh: Bool) async throws -> String {
        guard forceRefresh else { return current.withLock { $0 } }
        if let delay { try await Task.sleep(for: delay) }
        let number = renewals.withLock { count in
            count += 1
            return count
        }
        if remembers { current.withLock { $0 = "t\(number)" } }
        return "t\(number)"
    }
}

/// La biblioteca detrás del cliente de verdad, para que los 403 lleguen como llegan en la app.
@MainActor
private struct AccountRig {
    nonisolated static let path = "/v1/me/recommendations"

    let base: RenewingTokens
    let users: WatchedUserTokens
    let watch = UserTokenWatch()
    let store = LocalStore.inMemory()
    /// `nil`: contesta de quién es la cuenta. Si no, el 403 que da.
    let refusal = Shared<String?>(nil)
    let station = Shared("ra.u-uno")
    let gate = Shared<Gate?>(nil)
    /// La de lo demás: la sincronización.
    let syncGate = Shared<Gate?>(nil)
    let forgotten = Shared<[LibraryService.AccountChange]>([])
    let server: StubServer
    let service: LibraryService

    init(remembers: Bool = true) throws {
        base = RenewingTokens(remembers: remembers)
        let refusal = refusal, station = station, gate = gate, syncGate = syncGate, forgotten = forgotten
        server = StubServer { url, _ in
            guard url.path == Self.path else { return .init(gate: syncGate.withLock { $0 }) }
            var reply: StubServer.Reply = if let detail = refusal.withLock({ $0 }) {
                .json(["errors": [["code": "40300", "title": "Forbidden", "detail": detail]]])
            } else {
                .json(["data": [["id": "1", "type": "personal-recommendation", "attributes": ["kind": "music-recommendations"], "relationships": [
                    "contents": ["data": [["id": station.withLock { $0 }, "type": "stations", "attributes": ["name": "Emisora"]]]],
                ]]]])
            }
            if refusal.withLock({ $0 }) != nil { reply.status = 403 }
            reply.gate = gate.withLock { $0 }
            return reply
        }
        try store.state.set(testContext, for: .apiContext)
        let users = WatchedUserTokens(base: base, watch: watch), server = server
        self.users = users
        let access = APIAccess(state: store.state, preferredLanguages: ["en-GB"]) { context in
            MusicAPIClient(developerTokens: FakeTokens(), userTokens: users, storefront: context?.storefront, language: context?.language, session: server.session, retryPolicy: RetryPolicy(rateLimitRetries: 0, transientRetries: 0))
        }
        service = LibraryService(store: store.library, transport: AppLibraryTransport(access: access), tokens: watch, window: .milliseconds(20))
        service.willForgetAccount = { change in forgotten.withLock { $0.append(change) } }
    }

    var asked: Int { server.count(path: Self.path) }
    var changes: [LibraryService.AccountChange] { forgotten.withLock { $0 } }
}

@MainActor
@Suite("La cuenta que Apple no acepta", .timeLimit(.minutes(1)))
struct RefusedAccountTests {
    /// Cada token nuevo avisaba de una posible cuenta nueva, ese aviso volvía a preguntar, y otra vez 403.
    @Test("Un 403 que no se va no se repite sin parar", arguments: [true, false])
    func aPersistentRefusalEnds(remembers: Bool) async throws {
        let rig = try AccountRig(remembers: remembers)
        defer { rig.service.stop() }
        rig.refusal.withLock { $0 = "Invalid authentication" }
        rig.service.start()
        // Con el primer token, con el renovado, y la comprobación que pide ese cambio.
        #expect(await eventually { await rig.asked == 3 })
        // Lo que sobrara llegaría enseguida: sin freno son cientos.
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.asked == 3 && rig.base.renewals.withLock { $0 } == 1)
        // Cada vuelta posterior gasta una petición y ningún token.
        for turn in 1...3 {
            await #expect(throws: MusicAPIError.self) { try await rig.service.verifyAccount() }
            #expect(rig.asked == 3 + turn && rig.base.renewals.withLock { $0 } == 1)
        }
    }

    @Test("Con un token caducado basta con renovarlo una vez")
    func anExpiredTokenIsRenewed() async throws {
        let rig = try AccountRig()
        rig.refusal.withLock { $0 = "Invalid authentication" }
        await #expect(throws: MusicAPIError.self) { try await rig.service.verifyAccount() }
        rig.refusal.withLock { $0 = nil }
        try await rig.service.verifyAccount()
        #expect(try rig.store.library.accountID() == AccountIdentity.digest("ra.u-uno"))
    }

    /// Varios sitios preguntan a la vez al arrancar: una petición sirve para todos.
    @Test func simultaneousChecksShareTheRequest() async throws {
        let rig = try AccountRig(), gate = Gate()
        rig.gate.withLock { $0 = gate }
        let service = rig.service
        let checks = (0..<5).map { _ in Task { try await service.verifyAccount() } }
        #expect(await eventually { await rig.asked == 1 })
        gate.open()
        for check in checks { try await check.value }
        #expect(rig.asked == 1)
    }

    /// La sesión se cierra y vuelve mientras se pregunta: el fallo de esa pregunta no vale para la siguiente.
    @Test func aCheckThatFailedBeforeTheChangeIsRepeated() async throws {
        let rig = try AccountRig(), gate = Gate(), service = rig.service
        rig.gate.withLock { $0 = gate }
        rig.refusal.withLock { $0 = "This account has no active subscription" }
        let old = Task { try await service.verifyAccount() }
        #expect(await eventually { await rig.asked == 1 })
        rig.base.current.withLock { $0 = "nuevo" }
        rig.watch.note("nuevo")
        let new = Task { try await service.verifyAccount() }
        for _ in 0..<20 { await Task.yield() }
        rig.gate.withLock { $0 = nil }
        rig.refusal.withLock { $0 = nil }
        gate.open()
        await #expect(throws: MusicAPIError.self) { try await old.value }
        try await new.value
        #expect(rig.asked == 2)
    }

    /// Pedirla muchas veces seguidas no las acumula, y si hay otra pedida en marcha se espera a que acabe.
    @Test func requestedSyncsDoNotPileUp() async throws {
        let rig = try AccountRig(), service = rig.service, rounds = Shared(0), gate = Gate()
        defer { service.stop() }
        service.onRound = { rounds.withLock { $0 += 1 } }
        service.start()
        #expect(await eventually { await service.lastSync != nil })
        #expect(rounds.withLock { $0 } == 1)
        rig.syncGate.withLock { $0 = gate }
        for _ in 0..<5 { service.syncSoon() }
        #expect(await eventually { rounds.withLock { $0 } == 2 })
        for _ in 0..<5 { service.syncSoon() }
        for _ in 0..<20 { await turn() }
        #expect(rounds.withLock { $0 } == 2, "la primera no ha acabado")
        rig.syncGate.withLock { $0 = nil }
        gate.open()
        #expect(await eventually { rounds.withLock { $0 } == 3 })
        for _ in 0..<30 { await turn() }
        #expect(rounds.withLock { $0 } == 3)
    }

    private func known(_ rig: AccountRig) async throws {
        try await rig.service.verifyAccount()
        #expect(try rig.store.library.accountID() != nil)
        rig.forgotten.withLock { $0 = [] }
    }

    /// Se pasa en el Mac a una cuenta sin suscripción: lo de la anterior no puede seguir a la vista.
    @Test(arguments: ["This account has no active subscription", "Invalid authentication"])
    func anotherRefusedAccountForgetsThePrevious(detail: String) async throws {
        let rig = try AccountRig()
        try await known(rig)
        rig.refusal.withLock { $0 = detail }
        rig.base.current.withLock { $0 = "de otra persona" }
        rig.watch.note("de otra persona")
        for _ in 0..<3 { await #expect(throws: MusicAPIError.self) { try await rig.service.verifyAccount() } }
        #expect(try rig.store.library.accountID() == nil)
        #expect(rig.changes.map(String.init(describing:)) == ["closed"])
        // Cada pocos minutos se renueva el token, y Apple sigue sin aceptarlo: es la misma cuenta, ya olvidada.
        for _ in 1...3 {
            let changes = rig.watch.changes
            _ = try await rig.users.userToken(developerToken: "", forceRefresh: true)
            await #expect(throws: MusicAPIError.self) { try await rig.service.verifyAccount() }
            #expect(rig.watch.changes > changes && rig.changes.count == 1)
        }
        // Otra cuenta más, también rechazada: lo que se haya guardado entretanto se vuelve a olvidar.
        rig.base.current.withLock { $0 = "de una tercera" }
        await #expect(throws: MusicAPIError.self) { try await rig.service.verifyAccount() }
        #expect(rig.changes.count == 2)

        rig.refusal.withLock { $0 = nil }
        rig.station.withLock { $0 = "ra.u-dos" }
        try await rig.service.verifyAccount()
        #expect(try rig.store.library.accountID() == AccountIdentity.digest("ra.u-dos"))
    }

    /// Un 403 con la cuenta de siempre puede ser un tropiezo de Apple: la biblioteca no se tira.
    @Test func aRefusalWithTheSameAccountKeepsTheLibrary() async throws {
        let first = try AccountRig()
        try await known(first)
        first.refusal.withLock { $0 = "Invalid authentication" }
        // El token lo cambia Presto, no el sistema, y se vuelve a preguntar por ese cambio.
        _ = try await first.users.userToken(developerToken: "", forceRefresh: true)
        #expect(first.watch.changes == 2)
        for _ in 0..<2 { await #expect(throws: MusicAPIError.self) { try await first.service.verifyAccount() } }
        #expect(try first.store.library.accountID() != nil && first.changes.isEmpty)
    }
}

@Suite("Renovar el token de usuario")
struct UserTokenRenewalTests {
    @Test func simultaneousFailuresRenewOnce() async throws {
        let base = RenewingTokens(remembers: false, delay: .milliseconds(20)), renewal = UserTokenRenewal()
        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<8 { group.addTask { try await renewal.token(replacing: "t0", developerToken: "", from: base).token } }
            return try await group.reduce(into: Set()) { $0.insert($1) }
        }
        #expect(tokens == ["t1"] && base.renewals.withLock { $0 } == 1)
        // El sistema sigue dando el rechazado: las siguientes peticiones salen ya con el bueno.
        #expect(try await renewal.token(developerToken: "", from: base) == ("t1", true))
    }

    /// Si Apple rechaza también el renovado, hasta que no pasa el plazo no se pide otro.
    @Test func theRenewedTokenIsNotReplacedAtOnce() async throws {
        let start = ContinuousClock.now, time = Shared(start), base = RenewingTokens()
        let renewal = UserTokenRenewal(interval: .seconds(600)) { time.withLock { $0 } }
        #expect(try await renewal.token(replacing: "t0", developerToken: "", from: base) == ("t1", true))
        time.withLock { $0 = start + .seconds(599) }
        #expect(try await renewal.token(replacing: "t1", developerToken: "", from: base) == ("t1", true))
        time.withLock { $0 = start + .seconds(601) }
        #expect(try await renewal.token(replacing: "t1", developerToken: "", from: base) == ("t2", true))
    }

    /// Se vuelve a la primera cuenta después de renovar en otra: no se puede dar el token de la segunda.
    @Test func eachAccountKeepsItsOwnRenewal() async throws {
        let base = RenewingTokens(remembers: false), renewal = UserTokenRenewal()
        #expect(try await renewal.token(replacing: "t0", developerToken: "", from: base).token == "t1")
        base.current.withLock { $0 = "otra" }
        #expect(try await renewal.token(replacing: "otra", developerToken: "", from: base).token == "t2")
        base.current.withLock { $0 = "t0" }
        #expect(try await renewal.token(developerToken: "", from: base).token == "t1")
    }

    /// Lo ha cambiado el sistema: vale, y no cuenta como renovación nuestra.
    @Test func theSystemsOwnTokenIsPreferred() async throws {
        let base = RenewingTokens(), renewal = UserTokenRenewal()
        base.current.withLock { $0 = "otra cuenta" }
        #expect(try await renewal.token(replacing: "t0", developerToken: "", from: base) == ("otra cuenta", false))
        #expect(base.renewals.withLock { $0 } == 0)
    }

    @Test func onlyTheSystemsChangesCountAsSwitches() {
        let watch = UserTokenWatch()
        watch.note("a")
        watch.note("b", isRenewal: true)
        #expect(watch.changes == 2 && watch.switches == 0)
        watch.note("c")
        #expect(watch.changes == 3 && watch.switches == 1)
    }
}
