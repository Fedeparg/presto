import Synchronization

/// Trabajo que comparten todos los que lo piden mientras está en marcha.
///
/// Solo se cancela cuando se han cancelado todos los que esperaban. Quien se cancela mientras
/// otros siguen esperando no vuelve hasta que el trabajo acaba.
final class SharedTask<Value: Sendable>: Sendable {
    private let task: Task<Value, any Error>
    /// Cuántos esperan. `nil`: ya no queda nadie y se está cancelando.
    private let waiters = Mutex<Int?>(0)

    init(_ task: Task<Value, any Error>) { self.task = task }

    /// Apunta a alguien más. Devuelve `false` si el trabajo ya se está cancelando. Si devuelve
    /// `true`, hay que llamar a `value()`.
    func join() -> Bool {
        waiters.withLock { count in
            guard let current = count else { return false }
            count = current + 1
            return true
        }
    }

    func value() async throws -> Value {
        try await withTaskCancellationHandler { try await task.value } onCancel: {
            let isLast = waiters.withLock { count in
                guard let current = count else { return false }
                count = current > 1 ? current - 1 : nil
                return count == nil
            }
            if isLast { task.cancel() }
        }
    }

    func cancel() {
        waiters.withLock { $0 = nil }
        task.cancel()
    }

    func finished() async { _ = await task.result }
}
