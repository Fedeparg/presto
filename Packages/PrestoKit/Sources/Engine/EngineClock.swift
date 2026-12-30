/// La hora y las esperas del motor. En la app son las del sistema; en las pruebas, las de un reloj que
/// se adelanta a mano: así no dependen de lo cargada que esté la máquina ni esperan de verdad.
struct EngineClock {
    var time: @MainActor () -> ContinuousClock.Instant = { .now }
    var wait: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    @MainActor var now: ContinuousClock.Instant { time() }

    /// Lanza `CancellationError` si se cancela la tarea que espera.
    @MainActor func sleep(for duration: Duration) async throws { try await wait(duration) }
}
