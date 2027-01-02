/// How a load has ended. Several orders can wait for the same one, and only the first answer counts: the system's, or that it is not
/// going to come. A `Task` is no use for that, because whoever waits for it waits for as long as the system takes.
@MainActor
final class LoadAnswer {
    private var result: Result<Void, any Error>?
    private var waiting: [CheckedContinuation<Void, any Error>] = []

    func give(_ result: Result<Void, any Error>) {
        guard self.result == nil else { return }
        self.result = result
        for continuation in waiting { continuation.resume(with: result) }
        waiting = []
    }

    func value() async throws {
        if let result { return try result.get() }
        try await withCheckedThrowingContinuation { waiting.append($0) }
    }
}
