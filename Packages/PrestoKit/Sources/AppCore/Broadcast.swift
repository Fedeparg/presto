import Foundation

/// Reparte valores entre quienes los estén escuchando. Se deja de repartir a quien deja de escuchar.
///
/// `LibraryRouteLoader` y `SidebarFeed` llevan su propia lista: guardan además una tarea por cada uno.
@MainActor
final class Broadcast<Value: Sendable> {
    private var listeners: [Int: AsyncStream<Value>.Continuation] = [:]
    private var next = 0
    private let bufferingPolicy: AsyncStream<Value>.Continuation.BufferingPolicy

    /// - Parameter bufferingPolicy: qué se guarda para quien aún no ha recogido lo anterior. Lo normal es que
    ///   solo importe lo último; los avisos, en cambio, tienen que llegar todos.
    init(bufferingPolicy: AsyncStream<Value>.Continuation.BufferingPolicy = .bufferingNewest(1)) { self.bufferingPolicy = bufferingPolicy }

    /// No hay nadie escuchando.
    var isIdle: Bool { listeners.isEmpty }

    /// - Parameter first: lo que recibe nada más apuntarse, si hay algo que decirle.
    func stream(startingWith first: Value? = nil) -> AsyncStream<Value> {
        let id = next
        next += 1
        let (stream, continuation) = AsyncStream<Value>.makeStream(bufferingPolicy: bufferingPolicy)
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { @MainActor in self?.listeners[id] = nil } }
        if let first { continuation.yield(first) }
        return stream
    }

    func send(_ value: Value) { listeners.values.forEach { $0.yield(value) } }

    /// No habrá más: los que escuchan terminan.
    func finish() {
        let all = listeners
        listeners = [:]
        all.values.forEach { $0.finish() }
    }
}
