import Dispatch
import MusicKit

/// Hace que las funciones asíncronas que no están atadas a ningún actor corran en el hilo principal.
///
/// `await player.play()` no se queda en el hilo de quien llama: Swift manda las funciones así a un hilo
/// cualquiera. Con `withTaskExecutorPreference` y este ejecutor van al principal, ellas y lo que esperen dentro.
final class MainThreadExecutor: TaskExecutor {
    static let shared = MainThreadExecutor()

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        DispatchQueue.main.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }

    /// Da a `target` una orden asíncrona sin que salga del hilo principal.
    @MainActor
    static func run<Target>(_ target: Target, _ order: @Sendable (Target) async throws -> Void) async throws {
        // No sale del hilo principal, que es donde está: el compilador no puede saberlo.
        nonisolated(unsafe) let target = target
        try await withTaskExecutorPreference(shared) { try await order(target) }
    }
}

extension ApplicationMusicPlayer {
    /// La única manera de llamar a una función asíncrona del reproductor. El porqué, en `MusicKitBackend.player`.
    @MainActor
    package func onMainThread(_ order: @Sendable (ApplicationMusicPlayer) async throws -> Void) async throws {
        try await MainThreadExecutor.run(self, order)
    }
}
