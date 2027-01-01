import CoreLocation
import MapKit
import PrestoUI
import Synchronization

/// Cómo se llama el sitio donde está el Mac, según Mapas de Apple. Para eso se le da la posición, la aproximada que da macOS, y
/// Presto no la guarda.
enum MapPlaces {
    /// `nil`: ahí no hay ninguna ciudad. Fuera del hilo principal, que no espera ni a que se cree la petición.
    @concurrent static func name(of location: CLLocation) async throws -> String? {
        guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
        request.preferredLocale = Strings.locale
        // Después de pedirlo solo se usa para cancelarlo, y eso lo hace quien apaga la ubicación: el hilo principal, que es donde
        // contesta.
        nonisolated(unsafe) let pending = request
        return try await FirstAnswer.wait { answer in
            pending.getMapItems { items, error in
                answer(error.map(Result.failure) ?? .success(items?.first?.addressRepresentations?.cityWithContext(.full)))
            }
        } onCancel: { pending.cancel() }
    }
}

/// Espera a algo que contesta con una función, o a que se cancele, lo que ocurra antes. Lo que llegue después se pierde.
enum FirstAnswer {
    static func wait<Value: Sendable>(
        for ask: (@escaping @Sendable (Result<Value, any Error>) -> Void) -> Void, onCancel: @escaping @Sendable () -> Void
    ) async throws -> Value {
        let box = Box<Value>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let isCancelled = box.state.withLock { state in
                    guard state == nil else { return true }
                    state = .waiting(continuation)
                    return false
                }
                if isCancelled { continuation.resume(throwing: CancellationError()) } else { ask { box.finish($0) } }
            }
        } onCancel: {
            box.finish(.failure(CancellationError()))
            onCancel()
        }
    }

    private final class Box<Value: Sendable>: Sendable {
        enum State { case waiting(CheckedContinuation<Value, any Error>), finished }
        /// `nil`: aún no se ha empezado a esperar.
        let state = Mutex<State?>(nil)

        func finish(_ result: Result<Value, any Error>) {
            let continuation: CheckedContinuation<Value, any Error>? = state.withLock {
                defer { $0 = .finished }
                if case .waiting(let continuation) = $0 { return continuation }
                return nil
            }
            continuation?.resume(with: result)
        }
    }
}
