import Foundation
import LibrarySync
import Metrics
import MusicAPI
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

    nonisolated let store: LibraryStore
    private let synchronizer: LibrarySynchronizer
    private let transport: CountingTransport
    private let tokens: UserTokenWatch
    private let window: Duration

    private var keepingUpdated: Task<Void, Never>?
    private var listening: Task<Void, Never>?
    /// Valor de `tokens.changes` cuando se comprobó la cuenta. `nil`: aún no se ha comprobado.
    private var verifiedTokens: Int?

    private var pending: Set<LibraryChange> = []
    private var delivery: Task<Void, Never>?
    private var lastDelivery: ContinuousClock.Instant?

    private var requestsBeforeSync = 0
    private var running: (start: ContinuousClock.Instant, isInitial: Bool)?
    private(set) var lastSync: LastSync?

    /// Avisos de cambio ya agrupados.
    var onChange: (@MainActor (Set<LibraryChange>) -> Void)?
    /// La cuenta es otra. Se espera a que termine antes de vaciar la biblioteca: es el momento de
    /// olvidar lo que hubiera guardado de la anterior.
    var onAccountChange: (@MainActor () async -> Void)?
    /// Antes de cada vuelta de la sincronización, con la cuenta ya comprobada: el momento de poner al
    /// día lo que es de la cuenta y no está en la biblioteca local.
    var onRound: (@MainActor () -> Void)?

    /// - Parameter window: tiempo mínimo entre dos avisos a las pantallas.
    init(store: LibraryStore, transport: some LibraryTransport, tokens: UserTokenWatch = UserTokenWatch(), window: Duration = .milliseconds(500)) {
        self.store = store
        self.tokens = tokens
        self.window = window
        self.transport = CountingTransport(base: transport)
        synchronizer = LibrarySynchronizer(library: store, transport: self.transport)
        let events = synchronizer.events()
        listening = Task { [weak self] in
            for await event in events { self?.receive(event) }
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
    }

    private func prepareSync() async throws {
        try await verifyAccount()
        onRound?()
        // Se apunta aquí y no al recibir `.started`: el aviso puede llegar con peticiones ya hechas.
        requestsBeforeSync = transport.count
    }

    /// Pone al día las pistas de una playlist que se acaba de abrir.
    func refreshPlaylist(id: String) async throws {
        let id = store.canonicalPlaylistID(id)
        // Aún no existe en Apple: no hay nada que pedir.
        guard !id.hasPrefix(LibraryEditor.localPrefix) else { return }
        try await synchronizer.refreshPlaylist(id: id)
    }

    /// Comprueba los cambios sin esperar a la próxima vuelta, por ejemplo tras añadir algo, para
    /// traer sus identificadores de verdad. Sin la sincronización en marcha, no hace nada.
    func syncSoon() {
        guard keepingUpdated != nil else { return }
        Task(priority: .utility) { [weak self] in
            guard let self else { return }
            try? await verifyAccount()
            _ = try? await synchronizer.sync()
        }
    }

    /// Comprueba de quién es la cuenta: una petición por arranque, y otra si el sistema cambia de
    /// token. Si es distinta de la guardada, vacía la biblioteca. Si no se puede preguntar, lanza un
    /// error y esa vuelta no sincroniza: lo guardado se sigue viendo y no se toca.
    func verifyAccount() async throws {
        guard verifiedTokens == nil || verifiedTokens != tokens.changes else { return }
        guard let account = try await AccountIdentity.current(from: transport) else {
            // Sin emisora personal no se sabe de quién es: se da por buena la guardada.
            Metrics.event("library.account", "unknown")
            verifiedTokens = tokens.changes
            return
        }
        if let known = try store.accountID(), known != account {
            Metrics.event("library.account", "changed")
            await onAccountChange?()
        }
        try await synchronizer.useAccount(account)
        verifiedTokens = tokens.changes
    }

    // MARK: Avisos

    private func receive(_ event: LibrarySyncEvent) {
        switch event {
        case .started(let isInitial): running = (.now, isInitial)
        case .progress: break
        case .changed(let changes): enqueue(changes)
        case .finished(let summary): finish(.finished, changedParts: summary.changes.count)
        case .cancelled: finish(.cancelled)
        case .failed: finish(.failed)
        }
    }

    private func finish(_ outcome: LastSync.Outcome, changedParts: Int = 0) {
        guard let running else { return }
        self.running = nil
        let elapsed = running.start.duration(to: .now)
        lastSync = LastSync(
            isInitial: running.isInitial, outcome: outcome, milliseconds: Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15,
            finishedAt: AppBootstrap.millisecondsSinceProcessStart(), requests: transport.count - requestsBeforeSync, changedParts: changedParts
        )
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
            onChange?(changes)
        }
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
