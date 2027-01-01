import Foundation
import Synchronization
import Testing
@testable import AppCore

@Suite("Esperar a quien contesta con una función")
struct FirstAnswerTests {
    private struct Failure: Error {}
    private typealias Answer = @Sendable (Result<String, any Error>) -> Void

    @Test func valeLaPrimeraRespuesta() async throws {
        let name = try await FirstAnswer.wait { answer in
            answer(.success("Puerto Claro"))
            answer(.success("Villa Serena"))
        } onCancel: {}
        #expect(name == "Puerto Claro")
        await #expect(throws: Failure.self) { _ = try await FirstAnswer.wait { (answer: Answer) in answer(.failure(Failure())) } onCancel: {} }
    }

    /// Mapas puede no contestar nunca: al apagar la ubicación no se queda nadie esperando.
    @Test func cancelarNoEsperaAQuienNoContesta() async throws {
        let pending = Mutex<Answer?>(nil), cancelled = Mutex(0)
        let task = Task { try await FirstAnswer.wait { answer in pending.withLock { $0 = answer } } onCancel: { cancelled.withLock { $0 += 1 } } }
        #expect(await eventually { pending.withLock { $0 != nil } })
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(cancelled.withLock { $0 } == 1)
        // Contestar tarde no molesta a nadie.
        pending.withLock { $0 }?(.success("Puerto Claro"))
    }

    @Test func canceladoDeAntemanoNiPregunta() async {
        let asked = Mutex(false)
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return try await FirstAnswer.wait { (_: Answer) in asked.withLock { $0 = true } } onCancel: {}
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(!asked.withLock { $0 })
    }
}
