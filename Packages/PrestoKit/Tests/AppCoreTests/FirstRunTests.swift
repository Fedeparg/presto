import Engine
import Foundation
import LibrarySync
import LibraryTestSupport
import MusicAPI
import MusicKit
import Store
import Synchronization
import Testing
@testable import AppCore
@testable import PrestoUI

private struct FixedAppToken: DeveloperTokenProviding {
    var failure: (any Error & Sendable)?
    func developerToken(replacing rejected: String?) async throws -> String {
        if let failure { throw failure }
        return "app"
    }
}

private struct FailingUserTokens: UserTokenProviding {
    let failure: any Error & Sendable
    func userToken(developerToken: String, forceRefresh: Bool) async throws -> String { throw failure }
}

private struct AnyUserToken: UserTokenProviding {
    func userToken(developerToken: String, forceRefresh: Bool) async throws -> String { "usuario" }
}

/// El Mac sin sesión de Apple hasta que la hay.
private final class SwitchingUserTokens: UserTokenProviding {
    private let hasSession = Mutex(false)

    func signInOnTheMac() { hasSession.withLock { $0 = true } }

    func userToken(developerToken: String, forceRefresh: Bool) async throws -> String {
        guard hasSession.withLock({ $0 }) else { throw MusicSessionClosed() }
        return "usuario"
    }
}

/// Apple contesta con la tienda de la cuenta.
private func storefrontServer() -> StubServer {
    StubServer { _, _ in
        .json(["data": [["id": "es", "type": "storefronts", "attributes": ["defaultLanguageTag": "es-ES", "supportedLanguageTags": ["es-ES"], "name": "España"]]]])
    }
}

/// La primera ejecución enchufada a la biblioteca y al cliente de verdad, sin MusicKit ni red.
@MainActor
private final class Rig {
    let store = LocalStore.inMemory()
    let music: LibraryTestSupport.FakeAppleMusic
    let tokens = UserTokenWatch()
    let library: LibraryService
    let access: APIAccess
    let model: FirstRunModel
    let session: AccountSession
    let userTokens: WatchedUserTokens

    private let preferences = "presto.tests.firstrun.\(UUID().uuidString)"

    init(
        userTokens: any UserTokenProviding = AnyUserToken(), developerTokens: any DeveloperTokenProviding = FixedAppToken(),
        api: StubServer = StubServer { _, _ in .offline }, permission: MusicAccess = .authorized, content: LibraryTestSupport.FakeAppleMusic.Content = .small(),
        saved: APIContext? = nil, canPlayCatalog: Bool = true
    ) {
        music = LibraryTestSupport.FakeAppleMusic(content)
        library = LibraryService(store: store.library, transport: music, tokens: tokens, window: .milliseconds(10))
        // Como tras haber entrado otra vez: la tienda, en disco.
        if let saved { try? store.state.set(saved, for: .apiContext) }
        access = makeAccess(api, store: store)
        var system = SystemMusic()
        system.access = { permission }
        system.requestAccess = { permission }
        system.canPlayCatalog = { canPlayCatalog }
        session = AccountSession(defaults: UserDefaults(suiteName: preferences)!)
        // Como en la app: con la sesión cerrada en Presto no se llega a preguntar al sistema.
        let defaults = preferences
        self.userTokens = WatchedUserTokens(
            base: SessionUserTokens(base: userTokens, isSignedOut: { UserDefaults(suiteName: defaults)?.bool(forKey: AccountSession.key) ?? false }), watch: tokens
        )
        model = .live(session: session, developerTokens: developerTokens, userTokens: self.userTokens, access: access, library: library, system: system)
    }

    deinit { UserDefaults.standard.removePersistentDomain(forName: preferences) }

    func connected() async -> FirstRunStep? {
        model.start()
        await model.settle()
        return model.step
    }
}

/// Espera a una condición en vez de a un plazo.
@MainActor
private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<2000 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return false
}

@MainActor
@Suite("Primera ejecución: la app de verdad")
struct FirstRunLiveTests {
    @Test func sinDecidirElPermisoNoSePideSolo() async {
        let tokens = SystemUserTokens(access: { .notDetermined })
        await #expect(throws: MusicAccessUndecided.self) { _ = try await tokens.userToken(developerToken: "app", forceRefresh: false) }
        await #expect(throws: MusicAccessDenied.self) { _ = try await SystemUserTokens(access: { .denied }).userToken(developerToken: "app", forceRefresh: false) }
    }

    /// Lo guardado se borra al perder el permiso, no porque aún no se haya decidido.
    @Test func elPermisoSinDecidirNoCierraLaSesión() async {
        let watch = UserTokenWatch()
        _ = try? await WatchedUserTokens(base: FailingUserTokens(failure: MusicAccessUndecided()), watch: watch).userToken(developerToken: "app", forceRefresh: false)
        #expect(watch.changes == 0)
        #expect(ErrorText.key(for: MusicAccessUndecided()) == "error.access")
    }

    @Test func cadaFalloSeReconoce() {
        let cases: [(any Error, ConnectionProblem)] = [
            (MusicAccessDenied(), .permissionDenied),
            (MusicSessionClosed(), .noSession),
            (MusicTokenRequestError.privacyAcknowledgementRequired, .privacyNotAccepted),
            (MusicTokenRequestError.userTokenRequestFailed, .offline),
            (MusicTokenRequestError.unknown, .serviceUnavailable),
            (URLError(.notConnectedToInternet), .offline),
            (DeveloperTokenError.transport(.timedOut), .offline),
            (DeveloperTokenError.tokenNotFound, .serviceUnavailable),
            (DeveloperTokenError.scriptNotFound, .serviceUnavailable),
            (MusicAPIError.transport(URLError(.notConnectedToInternet)), .offline),
            (MusicAPIError.developerTokenUnavailable(DeveloperTokenError.transport(.cannotFindHost)), .offline),
            (MusicAPIError.userTokenUnavailable(MusicSessionClosed()), .noSession),
            (MusicAPIError.userTokenUnavailable(nil), .serviceUnavailable),
            (MusicAPIError.unauthorized(.subscription, nil), .noSubscription),
            (MusicAPIError.http(status: 500, detail: nil), .serviceUnavailable),
        ]
        for (error, problem) in cases { #expect(ConnectionProblem(error) == problem, "\(error)") }
    }

    @Test func sinTokenDeLaAppSaleSuPantalla() async {
        #expect(await Rig(developerTokens: FixedAppToken(failure: DeveloperTokenError.scriptNotFound)).connected() == .unavailable)
        #expect(await Rig(developerTokens: FixedAppToken(failure: DeveloperTokenError.transport(.notConnectedToInternet))).connected() == .offline)
    }

    @Test func sinCuentaEnElMacSaleSuPantalla() async {
        let rig = Rig(userTokens: FailingUserTokens(failure: MusicSessionClosed()))
        #expect(await rig.connected() == .noSession)
    }

    @Test func sinRedEnElPrimerArranqueReintentarVuelveAPedirYEntra() async {
        let isOnline = Mutex(false)
        let api = StubServer { _, _ in
            guard isOnline.withLock({ $0 }) else { return .offline }
            return .json(["data": [["id": "es", "type": "storefronts", "attributes": ["defaultLanguageTag": "es-ES", "supportedLanguageTags": ["es-ES"], "name": "España"]]]])
        }
        let rig = Rig(api: api)
        #expect(await rig.connected() == .offline)
        let asked = api.received.count

        isOnline.withLock { $0 = true }
        rig.model.refresh()
        await rig.model.settle()
        #expect(rig.model.step == nil && api.received.count > asked && rig.access.context?.storefront == "es")
    }

    @Test func cerrarseLaSesiónDelMacLlegaALaPantalla() async throws {
        let store = Rig()
        try store.store.state.set(testContext, for: .apiContext)
        store.tokens.note("uno")
        store.tokens.noteClosed()
        #expect(await eventually { store.model.step == .noSession })
    }

    @Test func laPrimeraLecturaCuentaPorDóndeVaYAlAcabarSeCalla() async throws {
        let rig = Rig()
        var seen: [LibrarySyncStatus?] = []
        let forward = rig.library.onSyncStatus
        rig.library.onSyncStatus = { status in
            seen.append(status)
            forward?(status)
        }
        try await rig.library.sync()
        #expect(await eventually { seen.last == .some(nil) })
        #expect(seen.contains { if case .reading(.songs, 250, 250) = $0 { true } else { false } }, "\(seen)")
        #expect(rig.model.sync == nil)

        seen = []
        try await rig.library.sync()
        #expect(await eventually { rig.library.lastSync?.isInitial == false })
        #expect(seen.isEmpty, "lo que ya está leído no se vuelve a contar")
    }

    /// Con la biblioteca ya leída, el aviso no vuelve a salir en cada vuelta por una playlist que Apple
    /// tiene en la lista y no encuentra.
    @Test func unaPlaylistQueNoExisteNoHaceSalirElAvisoEnCadaVuelta() async throws {
        let rig = Rig()
        rig.music.intercept { request, _ in if request.contains("playlists/p.1") { throw MusicAPIError.http(status: 404, detail: nil) } else { nil } }
        try await rig.library.sync()
        #expect(await eventually { rig.library.lastSync?.isInitial == true && rig.model.sync == nil })

        var seen: [LibrarySyncStatus?] = []
        rig.library.onSyncStatus = { seen.append($0) }
        try await rig.library.sync()
        #expect(await eventually { rig.library.lastSync?.isInitial == false })
        #expect(seen.isEmpty, "\(seen)")
    }

    @Test func siLaPrimeraLecturaSeCortaQuedaEnPausaYSeRetoma() async throws {
        let rig = Rig()
        let isCut = Mutex(true)
        rig.music.intercept { request, _ in
            if isCut.withLock({ $0 }), request.contains("/songs"), request.contains("offset=100") { throw MusicAPIError.transport(URLError(.networkConnectionLost)) }
            return nil
        }
        await #expect(throws: (any Error).self) { try await rig.library.sync() }
        #expect(await eventually { rig.model.sync == .paused })

        isCut.withLock { $0 = false }
        rig.model.retrySync()
        #expect(await eventually { rig.model.sync == nil && rig.library.lastSync?.outcome == .finished })
    }

    /// Con la tienda guardada el cliente está listo sin preguntar nada: si no se pidiera el token, no se
    /// notaría que ya no hay sesión y se entraría en una app que no puede leer nada.
    @Test func conLaTiendaGuardadaSeSigueMirandoSiHaySesión() async {
        let rig = Rig(userTokens: FailingUserTokens(failure: MusicSessionClosed()), saved: testContext)
        #expect(rig.model.step == nil)
        rig.model.sessionClosed()
        await rig.model.settle()
        rig.model.refresh()
        await rig.model.settle()
        #expect(rig.model.step == .noSession)
    }

    @Test func cuandoVuelveAHaberSesiónLaPantallaAvanzaSola() async throws {
        let system = SwitchingUserTokens()
        let rig = Rig(userTokens: system, api: storefrontServer())
        #expect(await rig.connected() == .noSession)

        system.signInOnTheMac()
        // Lo que haga cualquier otra petición, sin que nadie pulse «Reintentar».
        _ = try await rig.userTokens.userToken(developerToken: "app", forceRefresh: false)
        #expect(await eventually { rig.model.step == nil })
    }

    @Test func alEntrarPorPrimeraVezSeSincronizaSinEsperarALaSiguienteVuelta() async {
        let isOnline = Mutex(false)
        let rig = Rig(api: storefrontServer())
        rig.music.intercept { _, _ in
            if !isOnline.withLock({ $0 }) { throw MusicAPIError.transport(URLError(.notConnectedToInternet)) }
            return nil
        }
        // La primera vuelta falla y la siguiente tarda 30 segundos en llegar.
        rig.library.start()
        defer { rig.library.stop() }
        #expect(await eventually { rig.music.requestCount > 0 })

        isOnline.withLock { $0 = true }
        #expect(await rig.connected() == nil)
        #expect(await eventually { rig.library.lastSync?.outcome == .finished })
    }

    /// El borrado de la cuenta tarda: si mientras tanto se vuelve a iniciar sesión, su aviso llega tarde.
    @Test func elAvisoAtrasadoDeSesiónCerradaNoEchaAQuienYaHaVueltoAEntrar() async throws {
        let rig = Rig(api: storefrontServer(), saved: testContext)
        rig.session.connect(tokens: rig.userTokens, library: rig.library)
        _ = try await rig.userTokens.userToken(developerToken: "app", forceRefresh: false)

        // El borrado se queda a medias hasta que se le deje seguir.
        let (release, gate) = AsyncStream.makeStream(of: Void.self)
        var isForgetting = false
        rig.library.willForgetAccount = { [access = rig.access] change in
            guard change == .closed else { return }
            access.forget()
            isForgetting = true
            for await _ in release { break }
        }
        rig.session.signOut()
        rig.model.signedOutChanged(true)
        #expect(await eventually { isForgetting })

        rig.model.signIn()
        await rig.model.settle()
        #expect(rig.model.step == nil)

        gate.yield()
        // Espera a que acabe lo que se estaba olvidando.
        try await rig.library.verifyAccount()
        await rig.model.settle()
        #expect(rig.model.step == nil)
    }

    /// Lo que quedó a medias con la sesión anterior no se enseña en la siguiente.
    @Test func alCerrarseLaSesiónSeOlvidaLaSincronizaciónEnPausa() async throws {
        let rig = Rig()
        rig.music.intercept { request, _ in
            if request.contains("/songs"), request.contains("offset=100") { throw MusicAPIError.transport(URLError(.networkConnectionLost)) }
            return nil
        }
        await #expect(throws: (any Error).self) { try await rig.library.sync() }
        #expect(await eventually { rig.model.sync == .paused })

        rig.tokens.note("uno")
        rig.tokens.noteClosed()
        #expect(await eventually { rig.model.step == .noSession })
        #expect(rig.library.syncStatus == nil && rig.model.sync == nil)
    }

    /// Si Apple niega la tienda por la suscripción, al continuar no hay catálogo que explorar: la pantalla
    /// no lo puede prometer.
    @Test func sinTiendaNoSePrometeElCatálogo() async {
        let api = StubServer { _, _ in StubServer.Reply(status: 403, body: Data(#"{"errors":[{"title":"Forbidden","detail":"No active subscription"}]}"#.utf8)) }
        let rig = Rig(api: api)
        #expect(await rig.connected() == .noSubscription)
        #expect(rig.model.message(for: .noSubscription) == .firstRunNoSubscriptionNoStoreMessage)

        rig.model.continueWithoutSubscription()
        #expect(rig.model.step == nil && rig.access.context == nil)
        await #expect(throws: (any Error).self) { _ = try await rig.access.ready() }
    }

    @Test func conTiendaSeDiceQueElCatálogoSePuedeExplorar() async {
        let rig = Rig(api: storefrontServer(), canPlayCatalog: false)
        #expect(await rig.connected() == .noSubscription)
        #expect(rig.model.message(for: .noSubscription) == .firstRunNoSubscriptionMessage)
    }
}
