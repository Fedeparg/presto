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
        var cpuStart: UInt64 = 0
        var thread: UInt = 0

        @discardableResult
        public func end(_ extra: String = "") -> Double {
            signposter.endInterval(name, state)
            if let profiled { MainThreadProfiler.intervalEnded("\(name)", detail: extra.isEmpty ? detail : (detail.isEmpty ? extra : detail + " · " + extra), start: profiled) }
            let elapsed = start.duration(to: .now)
            let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
            let text = extra.isEmpty ? detail : (detail.isEmpty ? extra : detail + " · " + extra)
            let cpu = thread == UInt(bitPattern: pthread_self()) ? Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpuStart) / 1e6 : nil
            Metrics.record(name: "\(name)", detail: text, milliseconds: ms, cpuMilliseconds: cpu)
            return ms
        }
    }

    static let signposter = OSSignposter(subsystem: "app.presto.Presto", category: .pointsOfInterest)
    private static let capacity = 300
    private static let buffer = OSAllocatedUnfairLock(initialState: (samples: [Sample](), next: UInt64(0)))

    public static func begin(_ name: StaticString, _ detail: String = "") -> Interval {
        let state = signposter.beginInterval(name, id: signposter.makeSignpostID())
        let profiled = MainThreadProfiler.isRunning ? MainThreadProfiler.intervalBegan("\(name)") : nil
        return Interval(name: name, detail: detail, start: .now, state: state, profiled: profiled, cpuStart: clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID), thread: UInt(bitPattern: pthread_self()))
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
        buffer.withLock { state in
            state.next += 1
            state.samples.append(Sample(id: state.next, name: name, detail: detail, milliseconds: milliseconds, date: Date(), cpuMilliseconds: cpuMilliseconds))
            if state.samples.count > capacity { state.samples.removeFirst(state.samples.count - capacity) }
        }
    }

    public static func event(_ name: StaticString, _ detail: String = "") {
        signposter.emitEvent(name)
        record(name: "\(name)", detail: detail, milliseconds: 0)
    }

    /// Últimas medidas, de la más antigua a la más reciente.
    public static var recent: [Sample] { buffer.withLock { $0.samples } }

    public static func reset() { buffer.withLock { $0.samples.removeAll() } }
}
