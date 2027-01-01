/// Le pregunta al sistema por la cuenta y la red, sin fiarse de que conteste: pasado el plazo, se sigue sin saberlo.
@MainActor
final class AccountInquiry {
    static let limit = Duration.milliseconds(1500)

    private(set) var isDone = false
    private(set) var problem: PlayerError?
    private var timer: Task<Void, Never>?
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ backend: any PlayerBackend, clock: EngineClock) {
        Task { finish(await backend.accountProblem()) }
        timer = Task {
            try? await clock.sleep(for: Self.limit)
            finish(nil)
        }
    }

    func answer() async -> PlayerError? {
        if !isDone { await withCheckedContinuation { waiting.append($0) } }
        return problem
    }

    private func finish(_ problem: PlayerError?) {
        guard !isDone else { return }
        (isDone, self.problem) = (true, problem)
        timer?.cancel()
        waiting.forEach { $0.resume() }
        waiting = []
    }
}
