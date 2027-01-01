import Foundation
import os

/// Medición de la app: cada intervalo sale en Instruments (os_signpost) y queda
/// en un búfer en memoria que lee el panel de depuración.
public enum Metrics {
    public struct Sample: Sendable, Identifiable, Hashable {
        public let id: UInt64
        public let name: String
        public let detail: String
        public let milliseconds: Double
        public let date: Date
        /// Procesador gastado por el hilo que abrió y cerró la medida, si fue el mismo. No depende
        /// de lo ocupado que esté el resto del Mac, así que sirve para comparar variantes.
        public var cpuMilliseconds: Double?
    }

    /// Intervalo abierto. Hay que llamar a `end()` exactamente una vez.
    public struct Interval: Sendable {
        let name: StaticString
        let detail: String
        let start: ContinuousClock.Instant
        let state: OSSignpostIntervalState
        /// Solo con el muestreador en marcha y si esta medida es de las que vigila.
        var profiled: UInt64?
        /// La medida puede cruzar un `await` y acabar en otro hilo: `end()` lo comprueba.
        var cpuStart: ThreadCPUTime?

        /// `label` se puede leer en el registro del sistema: de qué clase era, nunca un nombre ni un identificador.
        @discardableResult
        public func end(_ extra: String = "", label: String? = nil) -> Double {
            if let label {
                let cpu = cpuStart.flatMap { start in ThreadCPUTime.now()?.milliseconds(since: start) }.map { Int($0.rounded()) } ?? -1
                signposter.endInterval(name, state, "\(label, privacy: .public), \(cpu) ms de procesador")
            } else {
                signposter.endInterval(name, state)
            }
            if let profiled { MainThreadProfiler.intervalEnded("\(name)", detail: extra.isEmpty ? detail : (detail.isEmpty ? extra : detail + " · " + extra), start: profiled) }
            let elapsed = start.duration(to: .now)
            let ms = elapsed.milliseconds
            let text = extra.isEmpty ? detail : (detail.isEmpty ? extra : detail + " · " + extra)
            let cpu = cpuStart.flatMap { start in ThreadCPUTime.now()?.milliseconds(since: start) }
            Metrics.record(name: "\(name)", detail: text, milliseconds: ms, cpuMilliseconds: cpu)
            return ms
        }
    }

    /// Las últimas medidas, hasta un tope. Aparte para probar el tope sin tocar las de la app.
    struct Buffer: Sendable {
        let capacity: Int
        private(set) var samples: [Sample] = []
        private var next: UInt64 = 0

        init(capacity: Int) { self.capacity = capacity }

        mutating func append(name: String, detail: String, milliseconds: Double, cpuMilliseconds: Double?) {
            next += 1
            samples.append(Sample(id: next, name: name, detail: detail, milliseconds: milliseconds, date: Date(), cpuMilliseconds: cpuMilliseconds))
            if samples.count > capacity { samples.removeFirst(samples.count - capacity) }
        }

        mutating func removeAll() { samples.removeAll() }
    }

    static let signposter = OSSignposter(subsystem: "app.presto.Presto", category: .pointsOfInterest)
    private static let buffer = OSAllocatedUnfairLock(initialState: Buffer(capacity: 300))
    /// Los fallos, además, aparte: entre las medidas los empujaría fuera lo que se mide al seguir usando la app.
    private static let failureBuffer = OSAllocatedUnfairLock(initialState: Buffer(capacity: 20))

    public static func begin(_ name: StaticString, _ detail: String = "") -> Interval {
        let state = signposter.beginInterval(name, id: signposter.makeSignpostID())
        let profiled = MainThreadProfiler.isRunning ? MainThreadProfiler.intervalBegan("\(name)") : nil
        return Interval(name: name, detail: detail, start: .now, state: state, profiled: profiled, cpuStart: .now())
    }

    public static func measure<T>(_ name: StaticString, _ detail: String = "", _ operation: () async throws -> T) async rethrows -> T {
        let interval = begin(name, detail)
        defer { interval.end() }
        return try await operation()
    }

    public static func measureSync<T>(_ name: StaticString, _ detail: String = "", _ operation: () throws -> T) rethrows -> T {
        let interval = begin(name, detail)
        defer { interval.end() }
        return try operation()
    }

    /// Apunta una medida ya tomada (por ejemplo, el tiempo de arranque).
    public static func record(name: String, detail: String = "", milliseconds: Double, cpuMilliseconds: Double? = nil) {
        buffer.withLock { $0.append(name: name, detail: detail, milliseconds: milliseconds, cpuMilliseconds: cpuMilliseconds) }
#if !PRESTO_PUBLICA
        NetworkLog.sample(name: name, detail: detail, milliseconds: milliseconds)
#endif
    }

    public static func event(_ name: StaticString, _ detail: String = "") {
        signposter.emitEvent(name)
        record(name: "\(name)", detail: detail, milliseconds: 0)
    }

    /// Algo que ha salido mal. `detail` se enseña en el panel tal cual: sin títulos ni datos de la cuenta.
    public static func failure(_ name: StaticString, _ detail: String) {
        event(name, detail)
        failureBuffer.withLock { $0.append(name: "\(name)", detail: detail, milliseconds: 0, cpuMilliseconds: nil) }
    }

    /// Los últimos fallos, del más antiguo al más reciente.
    public static var failures: [Sample] { failureBuffer.withLock { $0.samples } }

    /// Últimas medidas, de la más antigua a la más reciente.
    public static var recent: [Sample] { buffer.withLock { $0.samples } }

    public static func reset() {
        buffer.withLock { $0.removeAll() }
        failureBuffer.withLock { $0.removeAll() }
    }
}
