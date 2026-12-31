import Foundation
import LibrarySync
import Metrics
import MusicAPI
import PrestoUI
import Store
import Synchronization

/// La biblioteca local dentro de la app: arranca la sincronización, la mantiene al día, vigila de
/// qué cuenta es y avisa a las pantallas de lo que cambia.
@MainActor
final class LibraryService {
    /// Resultado de la última sincronización, para el informe de medición.
    struct LastSync: Sendable, Equatable {
        enum Outcome: String, Sendable { case finished, cancelled, failed }
        var isInitial: Bool
        var outcome: Outcome
        var milliseconds: Double
        /// Milisegundos desde que nació el proceso hasta que acabó.
        var finishedAt: Double
        /// Peticiones hechas mientras duraba, contando las playlists que se hayan abierto.
        var requests: Int
        var changedParts: Int
    }

    /// Por qué hay que olvidar lo que se sabía de la cuenta.
    enum AccountChange: Sendable, Equatable {
        /// Es otra.
        case another
        /// No se sabe si es otra, porque no tiene emisora personal. `isNewToken`: el sistema ha
        /// cambiado de token con la app abierta. La biblioteca local se queda.
        case unknown(isNewToken: Bool)
        /// No hay sesión.
        case closed
    }

    nonisolated let store: LibraryStore
    private let synchronizer: LibrarySynchronizer
    private let transport: CountingTransport
    private let tokens: UserTokenWatch
    private let window: Duration

    private var keepingUpdated: Task<Void, Never>?
    private var listening: Task<Void, Never>?
    /// Valor de `tokens.changes` cuando se comprobó la cuenta. `nil`: aún no se ha comprobado.
    private var verifiedTokens: Int?
    /// Valor de `tokens.switches` en ese momento.
    private var verifiedSwitches = 0
    /// Valor de `tokens.switches` cuando Apple no aceptó la cuenta y se olvidó la anterior.
    private var refusedSwitches: Int?
    /// La comprobación en marcha, para que quien llegue mientras tanto no haga otra.
    private var verifying: Task<Void, any Error>?
    /// Valor de `tokens.changes` al empezarla.
    private var verifyingTokens = 0
    /// La sincronización pedida fuera de su vuelta: una como mucho, y si hace falta otra se repite al acabar.
    private var syncingSoon: Task<Void, Never>?
    private var mustSyncAgain = false
    /// Lo que se está olvidando por haberse cerrado la sesión.
    private var closing: Task<Void, Never>?

    private var pending: Set<LibraryChange> = []
    private var delivery: Task<Void, Never>?
    private var lastDelivery: ContinuousClock.Instant?

    private var requestsBeforeSync = 0
    private var running: (start: ContinuousClock.Instant, isInitial: Bool)?
    private(set) var lastSync: LastSync?

    /// Cambia con cada aviso, y con cada orden de `LibraryEditor`.
    let revision = LibraryRevision()
    /// Avisos de cambio ya agrupados.
    var onChange: (@MainActor (Set<LibraryChange>) -> Void)?
    /// Ya se ha avisado de todo y no hay ninguna sincronización en marcha: el momento de lo que no conviene
    /// repetir con cada aviso.
    var onSettled: (@MainActor () -> Void)?
    /// Hay que olvidar la cuenta. Se espera a que termine antes de vaciar la biblioteca y de apuntar la
    /// nueva: es el momento de borrar lo guardado de la anterior.
    var willForgetAccount: (@MainActor (AccountChange) async -> Void)?
    /// La biblioteca ya no tiene nada de la anterior: el momento de soltar lo que haya en pantalla.
    var didForgetAccount: (@MainActor (AccountChange) async -> Void)?
    /// Antes de cada vuelta de la sincronización, con la cuenta ya comprobada: el momento de poner al
    /// día lo que es de la cuenta y no está en la biblioteca local.
    var onRound: (@MainActor () -> Void)?
    /// Avance de la primera lectura, para enseñarlo. `nil`: no hay nada que contar.
    var onSyncStatus: (@MainActor (LibrarySyncStatus?) -> Void)?
    /// El sistema ha dejado de dar token, o vuelve a dar uno. Si se ha cerrado, avisa con todo ya olvidado.
    var onSession: (@MainActor (UserTokenWatch.Change) -> Void)?
    private(set) var syncStatus: LibrarySyncStatus? {
        didSet { if syncStatus != oldValue { onSyncStatus?(syncStatus) } }
    }

    /// Antes de cada sincronización, la pida quien la pida: el momento de guardar lo que no se pudo.
    var beforeSync: (@MainActor () async -> Void)?
    private let sleep: @Sendable (Duration) async throws -> Void

    /// - Parameters:
    ///   - window: tiempo mínimo entre dos avisos a las pantallas.
    ///   - sleep: cómo se espera para `syncSoon(after:)`; lo cambian las pruebas.
    init(
        store: LibraryStore, transport: some LibraryTransport, tokens: UserTokenWatch = UserTokenWatch(), window: Duration = .milliseconds(500),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.store = store
        self.tokens = tokens
        self.window = window
        self.sleep = sleep
        self.transport = CountingTransport(base: transport)
        synchronizer = LibrarySynchronizer(library: store, transport: self.transport)
        let events = synchronizer.events()
        listening = Task { [weak self] in
            for await event in events { self?.receive(event) }
        }
        tokens.onChange { [weak self] change in
            Task { @MainActor in self?.tokenChanged(change) }
        }
    }

    deinit {
        listening?.cancel()
        keepingUpdated?.cancel()
        delivery?.cancel()
    }

    // MARK: Sincronizar

    /// Sincroniza ahora y cada cierto tiempo hasta `stop()`. Se puede llamar más de una vez.
    func start() {
        guard keepingUpdated == nil else { return }
        keepingUpdated = Task(priority: .utility) { [weak self, synchronizer] in
            await synchronizer.keepUpdated { [weak self] in try await self?.prepareSync() }
        }
    }

    /// Cancela lo que esté en marcha sin esperar. Lo guardado está siempre entero: cada página se
    /// escribe en una transacción junto con el punto por el que se va.
    func stop() {
        keepingUpdated?.cancel()
        keepingUpdated = nil
        verifying?.cancel()
    }

    private func prepareSync() async throws {
        await beforeSync?()
        try await verifyAccount()
        onRound?()
        // Se apunta aquí y no al recibir `.started`: el aviso puede llegar con peticiones ya hechas.
        requestsBeforeSync = transport.count
    }

    /// Pone al día las pistas de una playlist que se acaba de abrir.
    func refreshPlaylist(id: String) async throws {
        let id = store.canonicalPlaylistID(id)
        // Aún no existe en Apple: no hay nada que pedir.
        guard !id.hasPrefix(MusicID.local) else { return }
        try await synchronizer.refreshPlaylist(id: id)
    }

    /// Comprueba los cambios porque lo ha pedido el usuario: si no se puede, lanza el error.
    func sync() async throws {
        await beforeSync?()
        try await verifyAccount()
        try await synchronizer.sync()
    }

    /// Comprueba los cambios sin esperar a la próxima vuelta, por ejemplo tras añadir algo, para
    /// traer sus identificadores de verdad. Sin la sincronización en marcha, no hace nada.
    /// - Parameter delay: cuánto se espera antes.
    func syncSoon(after delay: Duration = .zero) {
        guard keepingUpdated != nil else { return }
        guard delay == .zero else {
            Task(priority: .utility) { [weak self, sleep] in
                try? await sleep(delay)
                self?.syncSoon()
            }
            return
        }
        mustSyncAgain = true
        guard syncingSoon == nil else { return }
        syncingSoon = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            while mustSyncAgain, keepingUpdated != nil {
                mustSyncAgain = false
                // Sin saber de quién es la cuenta no se sincroniza.
                guard (try? await prepareSync()) != nil else { continue }
                await synchronizer.currentFinished()
                // Esperar puede llevar minutos, y la cuenta puede ser ya otra. Si no lo es, no cuesta nada.
                guard (try? await verifyAccount()) != nil else { continue }
                _ = try? await synchronizer.sync()
            }
            syncingSoon = nil
        }
    }

    // MARK: Cuenta

    /// Comprueba de quién es la cuenta: una petición por arranque, y otra si el sistema cambia de
    /// token. Si es distinta de la guardada, vacía la biblioteca. Si no se puede preguntar, lanza un
    /// error y esa vuelta no sincroniza: lo guardado se sigue viendo y no se toca. Si lo que pasa es que Apple
    /// no acepta la cuenta, mira `accountRefused`.
    func verifyAccount() async throws {
        // La que ya está en marcha puede haber empezado antes del último cambio: después se vuelve a mirar, y
        // si ha fallado (por ejemplo, porque la sesión se cerró y ya ha vuelto) no dice nada de ahora.
        while let verifying {
            let started = verifyingTokens
            do { try await verifying.value } catch where tokens.changes != started {}
        }
        guard closing != nil || verifiedTokens == nil || verifiedTokens != tokens.changes else { return }
        verifyingTokens = tokens.changes
        let task = Task {
            defer { verifying = nil }
            try await checkAccount()
        }
        verifying = task
        try await task.value
        try Task.checkCancellation()
    }

    private func checkAccount() async throws {
        while let closing {
            await closing.value
            if self.closing == closing { self.closing = nil }
        }
        let previous = verifiedTokens
        guard previous == nil || previous != tokens.changes else { return }
        var account: String?
        var asked: Int
        // Si el token cambia mientras se pregunta, la respuesta puede ser de la cuenta de antes.
        repeat {
            asked = tokens.changes
            do { account = try await AccountIdentity.current(from: transport) } catch {
                if case MusicAPIError.unauthorized(let reason, _) = error { await accountRefused(reason) }
                throw error
            }
        } while asked != 0 && asked != tokens.changes
        let verified = tokens.changes, switches = tokens.switches

        if let account {
            if let known = try store.accountID(), known != account {
                Metrics.event("library.account", "changed")
                await willForgetAccount?(.another)
                try await synchronizer.useAccount(account)
                await didForgetAccount?(.another)
            } else if try await synchronizer.useAccount(account) {
                // Lo guardado no tenía dueño: lo demás tampoco se sabe de quién es.
                await willForgetAccount?(.another)
                await didForgetAccount?(.another)
            }
        } else {
            // Sin emisora personal no se sabe de quién es. La biblioteca se da por buena, porque leerla
            // entera cuesta; lo que lleva nombre se vuelve a pedir, que son unas pocas peticiones.
            Metrics.event("library.account", "unknown")
            let change = AccountChange.unknown(isNewToken: previous != nil)
            await willForgetAccount?(change)
            await didForgetAccount?(change)
        }
        (verifiedTokens, verifiedSwitches, refusedSwitches) = (verified, switches, nil)
    }

    /// Apple contesta, pero no acepta la cuenta del Mac. Con una cuenta sin suscripción, o si el sistema ha
    /// cambiado de token con la app abierta, lo guardado puede ser de otra persona: se olvida como si se
    /// hubiera cerrado la sesión. En los demás casos lo más probable es un fallo pasajero con la cuenta de
    /// siempre, y borrar la biblioteca obligaría a leerla entera otra vez: se conserva.
    ///
    /// Se olvida una sola vez hasta que el sistema vuelva a cambiar de token. Los que renueva Presto cada pocos
    /// minutos son de la misma cuenta, y cada olvido para la música y quita la página que se esté viendo.
    private func accountRefused(_ reason: AuthorizationFailure) async {
        let isAnother = switch reason {
        case .subscription: true
        case .userToken, .forbidden: tokens.switches != verifiedSwitches
        case .developerToken: false
        }
        guard isAnother, refusedSwitches != tokens.switches else { return }
        refusedSwitches = tokens.switches
        verifiedTokens = nil
        Metrics.event("library.account", "refused")
        await willForgetAccount?(.closed)
        try? await synchronizer.forgetAccount()
        // Una lectura en pausa era de la cuenta que se ha olvidado.
        syncStatus = nil
        await didForgetAccount?(.closed)
    }

    private func tokenChanged(_ change: UserTokenWatch.Change) {
        switch change {
        case .another:
            // Con otra ya pedida, `syncSoon()` solo la apunta, y puede estar esperando a que acabe la que está en
            // marcha, que seguiría leyendo con el token nuevo. Si la cuenta es otra, comprobarlo la cancela.
            if syncingSoon != nil { Task { try? await verifyAccount() } }
            syncSoon()
            onSession?(.another)
        case .closed:
            let previous = closing
            closing = Task {
                await previous?.value
                Metrics.event("library.account", "closed")
                await willForgetAccount?(.closed)
                // Si no se puede borrar, el almacén lo apunta y crea la base de nuevo en el próximo arranque.
                try? await synchronizer.forgetAccount()
                // Una lectura en pausa era de la sesión que se ha cerrado.
                syncStatus = nil
                await didForgetAccount?(.closed)
                // Olvidar tarda: si mientras tanto ha vuelto a haber sesión, el aviso ya no vale.
                if tokens.isClosed { onSession?(.closed) }
            }
        }
    }

    // MARK: Avisos

    private func receive(_ event: LibrarySyncEvent) {
        switch event {
        case .started(let isInitial): running = (.now, isInitial)
        // Solo llega cuando de verdad se está leyendo algo por primera vez.
        case .progress(let progress): syncStatus = .reading(.init(progress.phase), completed: progress.completed, total: progress.total)
        case .changed(let changes): enqueue(changes)
        case .finished(let summary):
            syncStatus = nil
            finish(.finished, changedParts: summary.changes.count)
        case .cancelled:
            syncStatus = nil
            finish(.cancelled)
        case .failed:
            // Sin avance a la vista no hay nada que dar por pausado: lo dicen las propias páginas.
            if syncStatus != nil { syncStatus = .paused }
            finish(.failed)
        }
    }

    private func finish(_ outcome: LastSync.Outcome, changedParts: Int = 0) {
        guard let running else { return }
        self.running = nil
        let elapsed = running.start.duration(to: .now)
        lastSync = LastSync(
            isInitial: running.isInitial, outcome: outcome, milliseconds: elapsed.milliseconds,
            finishedAt: AppBootstrap.millisecondsSinceProcessStart(), requests: transport.count - requestsBeforeSync, changedParts: changedParts
        )
        settleIfIdle()
    }

    /// El primer aviso sale enseguida; los siguientes se juntan hasta que pase `window` desde el
    /// anterior. La lectura inicial manda uno por página.
    private func enqueue(_ changes: Set<LibraryChange>) {
        pending.formUnion(changes)
        guard delivery == nil else { return }
        let wait = lastDelivery.map { window - $0.duration(to: .now) } ?? .zero
        delivery = Task { [weak self] in
            if wait > .zero { try? await Task.sleep(for: wait) }
            guard let self, !Task.isCancelled else { return }
            let changes = pending
            pending = []
            delivery = nil
            lastDelivery = .now
            revision.bump()
            onChange?(changes)
            settleIfIdle()
        }
    }

    private func settleIfIdle() {
        if running == nil, delivery == nil { onSettled?() }
    }
}

/// El cliente de la API, tal como esté configurado en cada momento, visto por la sincronización.
struct AppLibraryTransport: LibraryTransport, LibraryWriteTransport {
    let access: APIAccess

    func data<Response>(for request: APIRequest<Response>) async throws -> Data {
        try await access.ready().client.data(for: request)
    }

    func send<Response>(_ request: APIWriteRequest<Response>) async throws -> Data {
        try await access.ready().client.send(request)
    }
}

private final class CountingTransport: LibraryTransport {
    private let base: any LibraryTransport
    private let requests = Mutex(0)

    init(base: any LibraryTransport) { self.base = base }

    var count: Int { requests.withLock { $0 } }

    func data<Response>(for request: APIRequest<Response>) async throws -> Data {
        requests.withLock { $0 += 1 }
        return try await base.data(for: request)
    }
}
