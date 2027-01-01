import Foundation
@testable import Engine

/// Reloj que solo avanza cuando se lo piden. El motor, el reproductor de mentira y el coordinador
/// comparten uno, y lo que en la app dura segundos se prueba en milisegundos y siempre igual.
@MainActor
final class ManualClock {
    private struct Sleeper {
        let id: Int
        let deadline: ContinuousClock.Instant
        let continuation: CheckedContinuation<Void, any Error>
    }

    private(set) var now = ContinuousClock.now
    private let start: ContinuousClock.Instant
    private let startDate: Date
    private var sleepers: [Sleeper] = []
    private var lastID = 0

    init(startDate: Date = Date(timeIntervalSinceReferenceDate: 800_000_000)) {
        start = now
        self.startDate = startDate
    }

    /// La misma hora, en fecha.
    var date: Date { startDate + (now - start).seconds }
    var engineClock: EngineClock { EngineClock(time: { self.now }, wait: { try await self.sleep(for: $0) }) }
    /// Cuántas esperas hay en marcha. Ninguna quiere decir que nadie va a hacer nada por su cuenta.
    var pendingSleeps: Int { sleepers.count }

    func sleep(for duration: Duration) async throws {
        lastID += 1
        let id = lastID
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    sleepers.append(Sleeper(id: id, deadline: now + duration, continuation: continuation))
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancel(id) }
        }
    }

    private func cancel(_ id: Int) {
        guard let i = sleepers.firstIndex(where: { $0.id == id }) else { return }
        sleepers.remove(at: i).continuation.resume(throwing: CancellationError())
    }

    /// Adelanta el reloj parándose en cada espera que venza, en orden.
    func advance(by duration: Duration) async {
        let end = now + duration
        await settle()
        while let next = sleepers.min(by: { ($0.deadline, $0.id) < ($1.deadline, $1.id) }), next.deadline <= end {
            now = max(now, next.deadline)
            sleepers.removeAll { $0.id == next.id }
            next.continuation.resume()
            await settle()
        }
        now = end
        await settle()
    }

    func advance(milliseconds: Int) async { await advance(by: .milliseconds(milliseconds)) }

    /// Hasta que la orden en curso acabe, bien o mal.
    func finishOrder(of engine: PlayerEngine) async {
        await settle()
        // Ninguna orden dura más que su plazo; el resto es margen para las que se rehacen.
        for _ in 0..<4000 where engine.hasPendingOrder { await advance(by: .milliseconds(10)) }
    }

    /// Hasta que se cumpla algo que depende de otros hilos, como un servidor de mentira. Mientras, el reloj avanza.
    /// El plazo es de verdad, pero solo evita quedarse colgado: con el Mac muy cargado no se llega a él.
    func wait(until condition: () -> Bool) async {
        let limit = ContinuousClock.now + .seconds(60)
        while !condition(), ContinuousClock.now < limit {
            await advance(milliseconds: 10)
            if !condition() { try? await Task.sleep(for: .milliseconds(2)) }
        }
    }

    /// Deja correr lo que ya está listo. Todo pasa en el hilo principal, que atiende por turnos: cada vuelta a su cola deja
    /// dar un paso a cada tarea. `Task.yield()` no vale: vuelve por los hilos de todos, y con el Mac cargado puede adelantar
    /// a una cadena larga de tareas, que aún no habría apuntado su espera cuando el reloj salta.
    func settle() async {
        for _ in 0..<20 {
            await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        }
    }
}
