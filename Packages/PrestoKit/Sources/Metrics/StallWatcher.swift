// No existe en la compilación de publicación: detener hilos no es algo que deba ir en lo que se reparte.
#if !PRESTO_PUBLICA
import Darwin
import Foundation
import os

/// Vigila desde fuera cuánto tarda en contestar el hilo principal y, si se queda parado, apunta qué estaba haciendo
/// cada hilo de la app.
///
/// El muestreador (`MainThreadProfiler`) solo mira el hilo principal. Cuando está parado esperando un candado, lo que
/// hace falta saber es quién lo tiene.
public final class StallWatcher: @unchecked Sendable {
    public struct Stall: Sendable {
        /// Segundos desde que se empezó a vigilar.
        public var at: Double
        public var milliseconds: Double
        /// Las pilas de los hilos a mitad del parón, si se han pedido.
        public var threads: [String]
    }

    private let threshold: Double
    private let snapshotsAfter: Double?
    private let started = ContinuousClock.now
    private let state = OSAllocatedUnfairLock(initialState: (stalls: [Stall](), answered: true, isRunning: true))

    /// - Parameters:
    ///   - threshold: desde cuántos milisegundos cuenta.
    ///   - snapshotsAfter: a los cuántos milisegundos de parón se apuntan los hilos. `nil`, nunca: hay que detenerlos.
    public init(threshold: Double = 100, snapshotsAfter: Double? = nil) {
        self.threshold = threshold
        self.snapshotsAfter = snapshotsAfter
        let thread = Thread { [self] in watch() }
        thread.qualityOfService = .userInteractive
        thread.name = "Presto: vigilante"
        thread.start()
    }

    public var stalls: [Stall] { state.withLock { $0.stalls } }
    public func reset() { state.withLock { $0.stalls = [] } }
    public func stop() { state.withLock { $0.isRunning = false } }
    public var elapsed: Double { milliseconds(since: started) / 1000 }

    private func watch() {
        while state.withLock({ $0.isRunning }) {
            usleep(10_000)
            let asked = ContinuousClock.now
            state.withLock { $0.answered = false }
            DispatchQueue.main.async { [self] in state.withLock { $0.answered = true } }
            var threads: [String] = []
            while !state.withLock({ $0.answered }) {
                usleep(2000)
                if let snapshotsAfter, threads.isEmpty, milliseconds(since: asked) > snapshotsAfter { threads = ThreadStacks.all() }
            }
            let late = milliseconds(since: asked)
            if late > threshold {
                let stall = Stall(at: elapsed - late / 1000, milliseconds: late, threads: threads)
                state.withLock { $0.stalls.append(stall) }
            }
        }
    }

    private func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let duration = ContinuousClock.now - start
        return Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }
}

/// La pila de cada hilo del proceso en este instante.
enum ThreadStacks {
    private static let maximumDepth = 80

    static func all() -> [String] {
        var list: thread_act_array_t?
        var count = mach_msg_type_number_t(0)
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return [] }
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(count) * MemoryLayout<thread_t>.stride)) }
        let own = mach_thread_self()
        defer { mach_port_deallocate(mach_task_self_, own) }
        let frames = UnsafeMutablePointer<UInt>.allocate(capacity: maximumDepth)
        defer { frames.deallocate() }
        var result: [String] = []
        for index in 0..<Int(count) {
            let thread = list[index]
            defer { mach_port_deallocate(mach_task_self_, thread) }
            guard thread != own else { continue }
            let depth = copy(thread, into: frames)
            var name = [CChar](repeating: 0, count: 128)
            if let pthread = pthread_from_mach_thread_np(thread) { pthread_getname_np(pthread, &name, name.count) }
            let title = String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            result.append("— \(index == 0 ? "principal" : title.isEmpty ? "hilo \(index)" : title)\n" + (0..<depth).map { "    " + Symbolicator.name(of: frames[$0]) }.joined(separator: "\n"))
        }
        return result
    }

    /// Detiene el hilo, copia su pila y lo reanuda. Mientras está detenido no se puede reservar memoria ni tomar
    /// candados: podría tenerlos él.
    private static func copy(_ thread: thread_t, into frames: UnsafeMutablePointer<UInt>) -> Int {
        guard thread_suspend(thread) == KERN_SUCCESS else { return 0 }
        defer { thread_resume(thread) }
        var registers = arm_thread_state64_t()
        var size = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &registers) {
            $0.withMemoryRebound(to: natural_t.self, capacity: Int(size)) { thread_get_state(thread, ARM_THREAD_STATE64, $0, &size) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        frames[0] = UInt(registers.__pc) & 0x0000_7FFF_FFFF_FFFF
        var depth = 1
        var frame = UInt(registers.__fp)
        while depth < maximumDepth, frame != 0, frame & 7 == 0 {
            // Por el sistema y no por el puntero: no se sabe dónde acaba la pila de un hilo ajeno.
            var pair: (UInt, UInt) = (0, 0)
            var read = vm_size_t(0)
            let copied = withUnsafeMutablePointer(to: &pair) {
                vm_read_overwrite(mach_task_self_, vm_address_t(frame), 16, vm_address_t(UInt(bitPattern: $0)), &read)
            }
            let caller = pair.1 & 0x0000_7FFF_FFFF_FFFF
            guard copied == KERN_SUCCESS, caller != 0 else { break }
            frames[depth] = caller
            depth += 1
            if pair.0 <= frame { break }
            frame = pair.0
        }
        return depth
    }
}
#endif
