import Darwin
import Foundation
import Synchronization
import os

#if PRESTO_PUBLICA
/// En la compilación de publicación no hay muestreador: escribiría su informe donde dijera quien abre la app,
/// y detener el hilo principal no es algo que deba ir en lo que se reparte.
public enum MainThreadProfiler {
    public static func startIfRequested(environment: [String: String] = [:]) {}
    public static func writeReport() {}
    static var isRunning: Bool { false }
    static func intervalBegan(_ name: String) -> UInt64? { nil }
    static func intervalEnded(_ name: String, detail: String, start: UInt64) {}
}
#else
/// Muestreador del hilo principal, dentro del propio proceso.
///
/// Dice en qué funciones se va el tiempo mientras dura una medida (por defecto `page.paint`).
/// Existe porque las herramientas del sistema (`sample`, Instruments, `lldb`) se adjuntan al
/// proceso desde fuera y necesitan una autorización que no siempre está; esto no necesita nada.
///
/// Se activa con `PRESTO_PROFILE=/ruta/informe.txt` y no cuesta nada si no se pide.
/// `PRESTO_PROFILE_METRICS=nombre1,nombre2` elige otras medidas.
///
/// Un hilo aparte detiene el principal cada medio milisegundo, copia su pila y lo reanuda.
/// Mientras el principal está detenido no se puede reservar memoria ni tomar cerrojos (podría
/// tenerlos él): por eso todo se copia a memoria reservada de antemano.
public enum MainThreadProfiler {
    private static let active = Atomic<Int>(0)
    private static let state = OSAllocatedUnfairLock<Session?>(initialState: nil)

    private struct Session: Sendable {
        let output: URL
        let names: Set<String>
        let sampler: Sampler
        var intervals: [(label: String, start: UInt64, end: UInt64)] = []
    }

    /// Hay que llamarla desde el hilo principal, al arrancar.
    public static func startIfRequested(environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard let path = environment["PRESTO_PROFILE"], !path.isEmpty, Thread.isMainThread, !isRunning else { return }
        let names = Set((environment["PRESTO_PROFILE_METRICS"] ?? "page.paint,launch.profile").split(separator: ",").map(String.init))
        let sampler = Sampler()
        state.withLock { $0 = Session(output: URL(fileURLWithPath: path), names: names, sampler: sampler) }
        sampler.start()
    }

    static var isRunning: Bool { state.withLock { $0 != nil } }

    /// Una medida vigilada empieza: el muestreador se pone a trabajar.
    static func intervalBegan(_ name: String) -> UInt64? {
        guard state.withLock({ $0?.names.contains(name) == true }) else { return nil }
        active.add(1, ordering: .relaxed)
        return clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    static func intervalEnded(_ name: String, detail: String, start: UInt64) {
        let end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        active.subtract(1, ordering: .relaxed)
        state.withLock { $0?.intervals.append((detail.isEmpty ? name : "\(name) \(detail)", start, end)) }
    }

    /// Escribe el informe y el fichero `.folded` (una pila por línea, para un gráfico de llamas).
    public static func writeReport() {
        guard let session = state.withLock({ $0 }) else { return }
        session.sampler.stop()
        let samples = session.sampler.samples()
        var groups: [String: [Int]] = [:]
        var durations: [String: (count: Int, nanos: UInt64)] = [:]
        for interval in session.intervals {
            guard let nanos = elapsedNanoseconds(from: interval.start, to: interval.end) else { continue }
            // «page.paint home · cache» cuenta también en «page.paint * · cache».
            var labels = [interval.label]
            if let dot = interval.label.range(of: " · ", options: .backwards), let space = interval.label.firstIndex(of: " ") {
                labels.append(interval.label[..<space] + " *" + interval.label[dot.lowerBound...])
            }
            let inside = samples.indices.filter { samples[$0].time >= interval.start && samples[$0].time <= interval.end }
            for label in labels {
                groups[label, default: []].append(contentsOf: inside)
                durations[label, default: (0, 0)].count += 1
                durations[label, default: (0, 0)].nanos += nanos
            }
        }
        var symbols: [UInt: String] = [:]
        func name(_ address: UInt) -> String {
            if let known = symbols[address] { return known }
            let resolved = Symbolicator.name(of: address)
            symbols[address] = resolved
            return resolved
        }
        var text = "Muestras del hilo principal (una cada ~0,5 ms). «Dentro» cuenta la función y todo lo que llama; «propio», solo ella.\n"
        var folded = ""
        for label in groups.keys.sorted() {
            let indices = groups[label]!
            let duration = durations[label]!
            let total = max(indices.count, 1)
            let msEach = Double(duration.nanos) / 1e6 / Double(max(duration.count, 1))
            text += "\n== \(label): \(duration.count) veces, \(String(format: "%.1f", msEach)) ms de media, \(indices.count) muestras ==\n"
            var inclusive: [String: Int] = [:]
            var own: [String: Int] = [:]
            var stacks: [String: Int] = [:]
            for index in indices {
                let frames = samples[index].frames.map(name)
                guard let leaf = frames.first else { continue }
                own[leaf, default: 0] += 1
                for symbol in Set(frames) { inclusive[symbol, default: 0] += 1 }
                if !label.contains(" *") { stacks[frames.reversed().joined(separator: ";"), default: 0] += 1 }
            }
            func table(_ counts: [String: Int], limit: Int) -> String {
                counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(limit)
                    .map { String(format: "  %5.1f %%  %@", Double($0.value) * 100 / Double(total), String($0.key.prefix(170))) }
                    .joined(separator: "\n")
            }
            text += "Propio:\n" + table(own, limit: 30) + "\nDentro:\n" + table(inclusive, limit: 90) + "\n"
            for (stack, count) in stacks { folded += "\(label);\(stack) \(count)\n" }
        }
        try? text.write(to: session.output, atomically: true, encoding: .utf8)
        try? folded.write(to: session.output.appendingPathExtension("folded"), atomically: true, encoding: .utf8)
    }

    /// Hilo que copia la pila del principal.
    ///
    /// `@unchecked`: `storage` y `used` solo los toca ese hilo mientras está en marcha, y quien los lee
    /// (`samples()`) llama antes a `stop()`, que espera en el semáforo a que termine. Lo demás no cambia o es atómico.
    private final class Sampler: @unchecked Sendable {
        struct Sample {
            let time: UInt64
            let frames: [UInt]
        }

        private static let maximumDepth = 160
        private static let capacity = 3_000_000
        private let storage = UnsafeMutablePointer<UInt>.allocate(capacity: Sampler.capacity)
        private var used = 0
        private let running = Atomic<Bool>(false)
        private let finished = DispatchSemaphore(value: 0)
        private let main = pthread_mach_thread_np(pthread_self())
        private let stack = StackBounds(top: UInt(bitPattern: pthread_get_stackaddr_np(pthread_self())), size: UInt(pthread_get_stacksize_np(pthread_self())))

        func start() {
            running.store(true, ordering: .relaxed)
            let thread = Thread { [self] in
                while running.load(ordering: .relaxed) {
                    if MainThreadProfiler.active.load(ordering: .relaxed) > 0 { capture() }
                    usleep(500)
                }
                finished.signal()
            }
            thread.qualityOfService = .userInteractive
            thread.name = "Presto: muestreador"
            thread.start()
        }

        func stop() {
            guard running.exchange(false, ordering: .relaxed) else { return }
            finished.wait()
        }

        /// Formato en `storage`: instante, número de marcos, marcos (del más interno al más externo).
        private func capture() {
            guard used + Self.maximumDepth + 2 <= Self.capacity else { return }
            let slot = storage + used
            var count = 0
            guard thread_suspend(main) == KERN_SUCCESS else { return }
            // Desde aquí hasta `thread_resume`, nada que reserve memoria o tome cerrojos.
            var registers = arm_thread_state64_t()
            var size = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
            let result = withUnsafeMutablePointer(to: &registers) {
                $0.withMemoryRebound(to: natural_t.self, capacity: Int(size)) { thread_get_state(main, ARM_THREAD_STATE64, $0, &size) }
            }
            if result == KERN_SUCCESS {
                slot[2] = UInt(registers.__pc) & 0x0000_7FFF_FFFF_FFFF
                count = 1
                var frame = UInt(registers.__fp)
                while count < Self.maximumDepth, stack.holdsFrame(at: frame), let pointer = UnsafePointer<UInt>(bitPattern: frame) {
                    let caller = pointer[1] & 0x0000_7FFF_FFFF_FFFF
                    let next = pointer[0]
                    if caller == 0 { break }
                    slot[2 + count] = caller
                    count += 1
                    // La pila crece hacia abajo: el marco de quien llama está siempre más arriba.
                    if next <= frame { break }
                    frame = next
                }
            }
            thread_resume(main)
            guard count > 0 else { return }
            slot[0] = UInt(clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
            slot[1] = UInt(count)
            used += count + 2
        }

        func samples() -> [Sample] {
            var result: [Sample] = []
            var offset = 0
            while offset < used {
                let count = Int(storage[offset + 1])
                result.append(Sample(time: UInt64(storage[offset]), frames: (0..<count).map { storage[offset + 2 + $0] }))
                offset += count + 2
            }
            return result
        }
    }
}

/// De una dirección de código al nombre de su función.
private enum Symbolicator {
    static func name(of address: UInt) -> String {
        var info = Dl_info()
        guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0 else { return "?" }
        let image = info.dli_fname.map { URL(fileURLWithPath: String(cString: $0)).lastPathComponent } ?? "?"
        guard let symbol = info.dli_sname else { return image }
        return "\(image)  \(demangle(String(cString: symbol)))"
    }

    private static func demangle(_ symbol: String) -> String {
        guard symbol.hasPrefix("$s") || symbol.hasPrefix("_$s") else { return symbol }
        guard let demangled = swift_demangle(symbol, UInt(symbol.utf8.count), nil, nil, 0) else { return symbol }
        defer { free(demangled) }
        return String(cString: demangled)
    }
}

@_silgen_name("swift_demangle")
private func swift_demangle(
    _ mangledName: UnsafePointer<CChar>?, _ mangledNameLength: UInt, _ outputBuffer: UnsafeMutablePointer<CChar>?,
    _ outputBufferSize: UnsafeMutablePointer<UInt>?, _ flags: UInt32
) -> UnsafeMutablePointer<CChar>?
#endif
