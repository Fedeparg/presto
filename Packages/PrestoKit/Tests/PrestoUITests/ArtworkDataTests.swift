import Combine
import Foundation
import Synchronization
import Testing
@testable import PrestoUI

/// Cuenta los bytes que se liberan mientras la prueba todavía los sujeta.
private final class Witness: Sendable {
    let isHeld = Atomic<Bool>(true)
    let tooSoon: Mutex<Int>

    init() { tooSoon = Mutex(0) }

    func data() -> Data {
        let bytes = malloc(64)!
        memset(bytes, 7, 64)
        return Data(bytesNoCopy: bytes, count: 64, deallocator: .custom { [self] bytes, _ in
            if isHeld.load(ordering: .sequentiallyConsistent) { tooSoon.withLock { $0 += 1 } } else { free(bytes) }
        })
    }
}

private final class Load: @unchecked Sendable { var running: AnyCancellable? }

@Suite struct ArtworkDataTests {
    /// Con `Future` la prueba entera se cerraba antes de un segundo.
    @Test func losBytesNoSeSueltanDeMas() async {
        let queue = DispatchQueue(label: "ArtworkDataTests", qos: .userInitiated)
        let wrong = Mutex(0)
        await withTaskGroup(of: Int.self) { group in
            for _ in 0..<64 {
                group.addTask {
                    var wrong = 0
                    for _ in 0..<2_000 {
                        let witness = Witness(), bytes = witness.data(), load = Load()
                        let received: Data? = await withCheckedContinuation { done in
                            queue.async {
                                let got = Mutex<Data?>(nil)
                                load.running = ReducedArtworkStore.publisher { bytes }.sink { _ in
                                    let data = got.withLock { $0 }
                                    queue.async { load.running = nil; done.resume(returning: data) }
                                } receiveValue: { data in got.withLock { $0 = data } }
                            }
                        }
                        if received != bytes || witness.tooSoon.withLock({ $0 }) > 0 { wrong += 1 }
                        withExtendedLifetime(bytes) { witness.isHeld.store(false, ordering: .sequentiallyConsistent) }
                    }
                    return wrong
                }
            }
            for await count in group { wrong.withLock { $0 += count } }
        }
        #expect(wrong.withLock { $0 } == 0)
    }

    @Test func cancelarParaElTrabajoYNoEntregaNada() async throws {
        let (started, start) = AsyncStream.makeStream(of: Void.self), (stopped, stop) = AsyncStream.makeStream(of: Bool.self)
        let delivered = Mutex(0)
        let running = ReducedArtworkStore.publisher {
            start.yield()
            try? await Task.sleep(for: .seconds(20))
            stop.yield(Task.isCancelled)
            return Data([1])
        }.sink { _ in delivered.withLock { $0 += 1 } } receiveValue: { _ in delivered.withLock { $0 += 1 } }
        for await _ in started { break }
        running.cancel()
        for await isCancelled in stopped { #expect(isCancelled); break }
        try await Task.sleep(for: .milliseconds(50))
        #expect(delivered.withLock { $0 } == 0)
    }

    @Test func elErrorLlega() async {
        let failure: (any Error)? = await withCheckedContinuation { done in
            let load = Load()
            load.running = ReducedArtworkStore.publisher { throw URLError(.timedOut) }.sink { end in
                if case .failure(let error) = end { done.resume(returning: error) } else { done.resume(returning: nil) }
                _ = load
            } receiveValue: { _ in }
        }
        #expect((failure as? URLError)?.code == .timedOut)
    }
}
