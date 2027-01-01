import Foundation
import MusicKit

/// Hace que las funciones asíncronas que no están atadas a ningún actor corran en el hilo principal, y que empiecen en el acto.
///
/// `await player.play()` no se queda en el hilo de quien llama: Swift manda las funciones así a un hilo
/// cualquiera. Con `withTaskExecutorPreference` y este ejecutor van al principal, ellas y lo que esperen dentro.
///
/// Hasta su primera espera corre sin soltar el hilo: la orden sale en la misma vuelta que el clic. Dejándola para la
/// siguiente, antes se pintaba, y con el Mac ocupado cada pintado son de 65 a 190 ms (medido: «siguiente» tardaba hasta
/// 543 en salir). Lo de después de esa espera sí va en su propia vuelta: seguir dentro del aviso del sistema que la acaba
/// sería volver a entrar en él.
final class MainThreadExecutor: TaskExecutor {
    /// Aún no ha llegado a su primera espera. Solo se toca desde el hilo principal.
    nonisolated(unsafe) private var isStarting = true

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        guard Thread.isMainThread, isStarting else {
            return DispatchQueue.main.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
        }
        job.runSynchronously(on: asUnownedTaskExecutor())
        isStarting = false
    }

    /// Da a `target` una orden asíncrona sin que salga del hilo principal.
    @MainActor
    static func run<Target>(_ target: Target, _ order: @Sendable (Target) async throws -> Void) async throws {
        // No sale del hilo principal, que es donde está: el compilador no puede saberlo.
        nonisolated(unsafe) let target = target
        let executor = MainThreadExecutor()
        defer { withExtendedLifetime(executor) {} }
        try await withTaskExecutorPreference(executor) { try await order(target) }
    }
}

extension ApplicationMusicPlayer {
    /// La única manera de llamar a una función asíncrona del reproductor. El porqué, en `MusicKitBackend.player`.
    @MainActor
    package func onMainThread(_ order: @Sendable (ApplicationMusicPlayer) async throws -> Void) async throws {
        try await MainThreadExecutor.run(self, order)
    }
}
