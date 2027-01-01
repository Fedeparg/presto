import Foundation
import os

/// Avisa de lo que el hilo principal espera al disco o a otro proceso.
///
/// Por aquí pasan las lecturas y escrituras de la base de datos, los archivos, la consulta del permiso y lo que se pide a otros
/// servicios del sistema, que pueden tardar lo que sea: conectar el reproductor y la ubicación. Fuera del hilo principal no
/// hace nada. En él, apunta qué ha sido y cuánto ha tardado, y la primera vez dice también desde dónde:
///
///     log stream --predicate 'subsystem == "app.presto.Presto" && category == "Esperas"'
///
/// Lo que se ha decidido dejar en el hilo principal va dentro de `allow`, con su motivo. En la compilación de
/// publicación no queda nada de esto.
public enum MainThreadWait {
    public enum Kind: String, Sendable {
        case read = "lee la base de datos"
        case write = "escribe en la base de datos"
        case file = "toca un archivo"
        case permission = "pregunta por el permiso"
        case service = "espera a otro servicio del sistema"
    }

    public struct Wait: Sendable {
        public let kind: Kind
        public let what: String
        public let milliseconds: Double
        /// Por qué se admite. `nil`: no debería estar ahí.
        public let reason: String?
    }

    @inlinable
    public static func watch<T>(_ kind: Kind, _ what: @autoclosure () -> String, _ body: () throws -> T) rethrows -> T {
#if PRESTO_PUBLICA
        return try body()
#else
        guard pthread_main_np() != 0 else { return try body() }
        let start = ContinuousClock.now
        defer { note(kind, what(), start.duration(to: .now).milliseconds) }
        return try body()
#endif
    }

    /// Lo de dentro puede esperar en el hilo principal, y aquí se dice por qué.
    @inlinable
    public static func allow<T>(_ reason: StaticString, _ body: () throws -> T) rethrows -> T {
#if PRESTO_PUBLICA
        return try body()
#else
        guard pthread_main_np() != 0 else { return try body() }
        let previous = push(reason)
        defer { pop(previous) }
        return try body()
#endif
    }

#if !PRESTO_PUBLICA
    private struct State {
        var reason: StaticString?
        var waits: [Wait] = []
        var seen: Set<String> = []
    }

    private static let state = OSAllocatedUnfairLock(uncheckedState: State())
    private static let logger = Logger(subsystem: "app.presto.Presto", category: "Esperas")
    /// Las que se guardan para mirarlas en las pruebas.
    private static let capacity = 500

    @usableFromInline
    static func push(_ reason: StaticString) -> StaticString? {
        state.withLockUnchecked { state in
            defer { state.reason = reason }
            return state.reason
        }
    }

    @usableFromInline
    static func pop(_ previous: StaticString?) { state.withLockUnchecked { $0.reason = previous } }

    @usableFromInline
    static func note(_ kind: Kind, _ what: String, _ milliseconds: Double) {
        let (reason, isNew) = state.withLockUnchecked { state in
            let reason = state.reason.map { "\($0)" }
            if state.waits.count >= capacity { state.waits.removeFirst(capacity / 2) }
            state.waits.append(Wait(kind: kind, what: what, milliseconds: milliseconds, reason: reason))
            return (reason, reason == nil && state.seen.insert("\(kind.rawValue) \(what)").inserted)
        }
        let time = String(format: "%.2f", milliseconds)
        if isNew {
            // Las cuatro primeras líneas son de aquí.
            let callers = Thread.callStackSymbols.dropFirst(4).prefix(14).map { $0.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true).last.map(String.init) ?? $0 }
            logger.warning("El hilo principal \(kind.rawValue, privacy: .public): \(what, privacy: .public), \(time, privacy: .public) ms\n\(callers.joined(separator: "\n"), privacy: .public)")
        } else if milliseconds >= 4 {
            logger.warning("El hilo principal \(kind.rawValue, privacy: .public): \(what, privacy: .public), \(time, privacy: .public) ms (\(reason ?? "sin motivo", privacy: .public))")
        }
    }

    /// Las últimas, de la más antigua a la más reciente.
    public static var recent: [Wait] { state.withLockUnchecked { $0.waits } }
    public static func reset() { state.withLockUnchecked { $0.waits.removeAll() } }
#endif
}
