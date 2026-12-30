import Foundation

/// Cuenta cuántas veces se evalúa el `body` de una vista, para comprobar que un cambio solo
/// repinta lo que debe. Solo cuenta en depuración; en la versión final no hace nada.
@MainActor
public enum BodyCount {
    public private(set) static var counts: [String: Int] = [:]

    public static func reset() { counts = [:] }

    /// Con `PRESTO_BODY_COUNT=1` cuenta también en Release (para los bancos de pruebas).
    nonisolated(unsafe) public static var countsInRelease = ProcessInfo.processInfo.environment["PRESTO_BODY_COUNT"] == "1"

    @inline(__always)
    static func add(_ view: StaticString) {
        #if DEBUG
        counts["\(view)", default: 0] += 1
        #else
        if countsInRelease { counts["\(view)", default: 0] += 1 }
        #endif
    }

    /// Si la compilación cuenta de verdad.
    public static var isEnabled: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }
}
