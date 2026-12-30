import Foundation

/// Cuenta cuántas veces se evalúa el `body` de una vista, para comprobar que un cambio solo
/// repinta lo que debe. Cuenta en depuración y, en Release, solo en el autotest o si se pide; en
/// la app que usa la gente no hace nada.
@MainActor
public enum BodyCount {
    public private(set) static var counts: [String: Int] = [:]

    public static func reset() { counts = [:] }

    /// En Release cuenta con `PRESTO_BODY_COUNT=1` y en el autotest (`PRESTO_SELFTEST`), que es como
    /// lo pasa todo el mundo: sin esto, las comprobaciones de «no se repinta de más» no se
    /// ejecutaban nunca con la orden de la guía. `PRESTO_BODY_COUNT=0` lo apaga.
    nonisolated(unsafe) public static var countsInRelease = countsInRelease(ProcessInfo.processInfo.environment)

    nonisolated static func countsInRelease(_ environment: [String: String]) -> Bool {
#if PRESTO_PUBLICA
        false
#else
        switch environment["PRESTO_BODY_COUNT"] {
        case "1": true
        case "0": false
        default: environment["PRESTO_SELFTEST"]?.isEmpty == false
        }
#endif
    }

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
        countsInRelease
        #endif
    }
}
