import Foundation
import Metrics
import MusicAPI
import Store

/// Mantiene la biblioteca local al día con la de Apple Music. Solo lee de Apple: nunca escribe en
/// la cuenta del usuario.
///
///     let sync = LibrarySynchronizer(library: store.library, transport: client)
///     Task { for await event in sync.events() { … } }
///     try await sync.useAccount(id)
///     await sync.keepUpdated()
public actor LibrarySynchronizer {
    public enum Mode: Int, Sendable, Comparable {
        /// Continúa la lectura inicial si no terminó; si no, comprueba si hay cambios y trae solo esos.
        case changes
        /// Vuelve a leer toda la biblioteca. Recoge también lo que la comprobación no puede ver,
        /// como un título corregido por Apple.
        case full

        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    private let library: LibraryStore
    private let transport: any LibraryTransport
    private let hub = LibraryEventHub()

    private var current: (mode: Mode, task: SharedTask<LibrarySyncSummary>)?
    private var playlists: [String: SharedTask<Bool>] = [:]
    private var failures = PlaylistFailures()
    private let now: @Sendable () -> Date

    private let sleep: @Sendable (Duration) async throws -> Void

    /// `now` y `sleep` son el reloj, para las pruebas.
    public init(
        library: LibraryStore, transport: any LibraryTransport,
        now: @escaping @Sendable () -> Date = { Date() }, sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.library = library
        self.transport = transport
        self.now = now
        self.sleep = sleep
    }

    // MARK: - Avisos

    /// Avisos a partir de ahora, y el avance si hay una lectura inicial en marcha. Cada llamada da
    /// un flujo independiente, que termina cuando se libera el sincronizador.
    public nonisolated func events() -> AsyncStream<LibrarySyncEvent> { hub.subscribe() }

    /// Avance de la lectura inicial. `nil` si no hay ninguna en marcha.
    public nonisolated var progress: LibrarySyncProgress? { hub.progress }

    // MARK: - Sincronizar

    /// Pone la biblioteca al día y termina cuando está todo, también las pistas de las playlists.
    ///
    /// Nunca hay dos a la vez: si ya hay una en marcha, espera a esa. Si falla o se cancela, lo
    /// guardado se queda y la siguiente continúa desde ahí. Los errores son los del transporte.
    @discardableResult
    public func sync(_ mode: Mode = .changes) async throws -> LibrarySyncSummary {
        while let running = current {
            if running.mode >= mode, running.task.join() { return try await running.task.value() }
            // La que hay es menos completa que esta, o se está cancelando.
            await running.task.finished()
        }
        try Task.checkCancellation()
        let task = SharedTask(Task(priority: .utility) { try await self.run(mode) })
        _ = task.join()
        current = (mode, task)
        return try await task.value()
    }

    /// Como `sync`, pero sin darse por satisfecha con la que ya esté en marcha, que puede haber leído antes del
    /// cambio por el que se pide esta.
    @discardableResult
    public func syncAfterCurrent() async throws -> LibrarySyncSummary {
        if let running = current { await running.task.finished() }
        return try await sync()
    }

    private func run(_ mode: Mode) async throws -> LibrarySyncSummary {
        defer { current = nil }
        let interval = Metrics.begin("library.sync", "\(mode)")
        do {
            let run = try SyncRun(library: library, transport: transport, mode: mode, failures: failures, now: now, send: { [hub] in hub.send($0) }) { [self] in
                try await refreshDuringSync($0)
            }
            let summary = try await run()
            interval.end(summary.changes.isEmpty ? "sin cambios" : "\(summary.changes.count) cambios")
            hub.send(.finished(summary))
            return summary
        } catch {
            // Si la biblioteca ha cambiado de dueño a la mitad, este trabajo ya no interesa a nadie.
            let isCancelled = error is CancellationError || (error as? StoreError) == .libraryChangedOwner
            interval.end(isCancelled ? "cancelada" : "error")
            hub.send(isCancelled ? .cancelled : .failed(error))
            throw isCancelled ? CancellationError() : error
        }
    }

    /// Cada cuánto se vuelve a leer la biblioteca entera. La comprobación de cada vuelta solo ve altas y
    /// bajas: un título corregido por Apple o una carátula nueva no cambian ni el total ni lo más reciente.
    /// Son unas 130 peticiones con 3.000 canciones y 30 playlists (17 s en segundo plano, medido).
    static let fullSyncInterval: TimeInterval = 7 * 86_400

    /// Toca leerlo todo otra vez. Si el reloj ha ido hacia atrás no se sabe cuánto hace, así que también.
    private func isFullSyncDue() throws -> Bool {
        guard try library.isComplete(Set(LibraryKind.allCases)) else { return false }
        guard let last = try library.fullSyncDate() else { return true }
        return !(0..<Self.fullSyncInterval).contains(now().timeIntervalSince(last))
    }

    /// Sincroniza ahora y cada `interval` hasta que se cancele la tarea. Los fallos se avisan por
    /// `events()` y se reintentan antes: sin red o sin sesión de Apple Music, cada `retryInterval`,
    /// porque probar no molesta a nadie y al volver no hay que esperar cinco minutos; si es Apple la que
    /// falla, la espera se dobla cada vez hasta llegar a `interval`.
    /// - Parameter prepare: se llama antes de cada vuelta, por ejemplo para comprobar de quién es la
    ///   cuenta. Si falla, esa vuelta no sincroniza.
    public func keepUpdated(
        every interval: Duration = .seconds(300), retryAfter retryInterval: Duration = .seconds(30), prepare: @Sendable () async throws -> Void = {}
    ) async {
        var retry = retryInterval
        while !Task.isCancelled {
            let wait: Duration
            do {
                try await prepare()
                // Primero lo nuevo, que es lo que se espera ver al abrir la app.
                try await sync()
                if try isFullSyncDue() { try await sync(.full) }
                wait = interval
                retry = retryInterval
            } catch MusicAPIError.rateLimited(let seconds) {
                // Apple ha pedido calma: insistir antes lo empeora.
                wait = max(interval, .seconds(seconds ?? 0))
            } catch where !Self.isAppleFailing(error) {
                wait = retryInterval
            } catch {
                wait = min(retry, interval)
                retry = min(retry * 2, interval)
            }
            try? await sleep(wait)
        }
    }

    /// Apple contesta mal. No lo es quedarse sin red, ni que el Mac no dé el token del usuario porque no hay
    /// sesión o permiso.
    private static func isAppleFailing(_ error: any Error) -> Bool {
        switch error {
        case is URLError: false
        case MusicAPIError.transport, MusicAPIError.userTokenUnavailable: false
        case MusicAPIError.developerTokenUnavailable(let reason): !(reason is URLError)
        default: true
        }
    }

    // MARK: - Una playlist

    /// Pone al día las pistas de una playlist que se acaba de abrir. No espera a la sincronización
    /// general. Devuelve si ha cambiado algo; en ese caso avisa además con `.playlist(id:)`.
    ///
    /// Si parece igual que la guardada, cuesta una sola petición. «Parece» quiere decir misma fecha
    /// de modificación en la última comprobación, mismo total y mismas primeras 100 pistas.
    /// - Parameter always: la vuelve a leer entera aunque parezca igual.
    @discardableResult
    public func refreshPlaylist(id: String, always: Bool = false) async throws -> Bool {
        try await refresh(playlist: id, always: always)
    }

    /// Las pistas de una playlist dentro de la sincronización general. Si es esa playlist la que Apple no
    /// sabe dar, se apunta y se sigue con las demás.
    private func refreshDuringSync(_ playlist: LibraryPlaylistSyncState) async throws -> Bool {
        let epoch = try library.epoch()
        do {
            return try await refresh(playlist: playlist.id, always: true)
        } catch {
            // Un 404 suele ser que se ha borrado mientras tanto: la próxima comprobación la quitará.
            guard await transport.isOnlyAbout(theItem: error) else { throw error }
            try Task.checkCancellation()
            Metrics.event("library.playlist", "no se puede leer: \(error)")
            failures.add(playlist.id, revision: playlist.lastModified, at: now())
            // Queda escrito: al reabrir la app, la biblioteca no se da por no leída.
            try await library.write(ifEpoch: epoch) { try $0.noteUnreadableTracks(ofPlaylist: playlist.id) }
            return false
        }
    }

    private func refresh(playlist id: String, always: Bool) async throws -> Bool {
        while let running = playlists[id] {
            if running.join() { return try await running.value() }
            await running.finished()
        }
        try Task.checkCancellation()
        let task = SharedTask(Task { try await self.load(playlist: id, always: always) })
        _ = task.join()
        playlists[id] = task
        return try await task.value()
    }

    private func load(playlist id: String, always: Bool) async throws -> Bool {
        defer { playlists[id] = nil }
        do {
            let changed = try await PlaylistReader(library: library, transport: transport, epoch: library.epoch()).refresh(id, always: always)
            failures.remove(id)
            if changed { hub.send(.changed([.playlist(id: id)])) }
            return changed
        } catch StoreError.libraryChangedOwner {
            throw CancellationError()
        }
    }

    // MARK: - Parar y cambiar de cuenta

    /// Cancela todo lo que esté en marcha y espera a que pare.
    public func cancel() async {
        current?.task.cancel()
        playlists.values.forEach { $0.cancel() }
        await current?.task.finished()
        for task in Array(playlists.values) { await task.finished() }
    }

    /// Asocia la biblioteca a una cuenta. Si lo guardado es de otra, cancela lo que esté en marcha y
    /// la vacía; devuelve si había algo. Hay que llamarla antes de la primera sincronización, y
    /// después de un cambio de cuenta hay que pedir otra con `sync()`.
    /// - Parameter id: identificador opaco; solo se guarda y se compara.
    @discardableResult
    public func useAccount(_ id: String) async throws -> Bool {
        guard try library.accountID() != id else { return false }
        await cancel()
        let hadData = try await library.useAccount(id)
        if hadData { hub.send(.changed([.albums, .songs, .artists, .playlists])) }
        return hadData
    }

    /// La sesión se ha cerrado: cancela lo que esté en marcha y vacía la biblioteca.
    public func forgetAccount() async throws {
        await cancel()
        try await library.removeAll()
        hub.send(.changed([.albums, .songs, .artists, .playlists]))
    }
}
