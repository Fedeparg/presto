import Foundation

/// Cuánto de despacio va el Mac, con un trabajo que es siempre el mismo: unas cuentas repartidas entre todos los
/// núcleos. Nota que haya otras cosas en marcha y que el procesador vaya frenado. No hay que esperar mucho: la interfaz
/// pasa delante de lo demás, y con cuatro compilaciones a la vez tarda un 10 % más; las teclas del buscador, entre un
/// 10 y un 20 %.
enum LoadGauge {
    /// Milisegundos en el Mac con el que se midió todo (M1 Pro) sin nada más en marcha. En uno más rápido manda la
    /// mejor vez de la pasada.
    private static let calm = 2.8
    /// Por debajo de esto son vaivenes de un Mac tranquilo.
    static let limit = 1.1

    static func samples(_ count: Int) async -> [Double] {
        var result: [Double] = []
        for _ in 0..<count {
            result.append(await work())
            try? await Task.sleep(for: .milliseconds(5))
        }
        return result
    }

    /// Cuántas veces más de lo normal tardaba, con las muestras tomadas mientras se medía lo otro.
    static func slowdown(_ samples: [Double]) -> Double {
        guard let best = samples.min() else { return 1 }
        return samples.sorted()[samples.count / 2] / min(best, calm)
    }

    /// Lo que lleva hecho la app, en instrucciones. Repetir lo mismo cuesta las mismas con el Mac tranquilo o cargado.
    static func instructions() -> Double {
        var info = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return Double(info.ri_instructions)
    }

    /// How many times slower than at full speed this thread goes right now. Alone on a quiet Mac the processor does not
    /// bother to speed up for something short, and the same work takes up to twice as long as with the Mac busy.
    static func drowsiness() -> Double {
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        for _ in 0..<3 where chunk() == 0 { print("") }
        return max(1, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6 / awake)
    }
    /// Milliseconds of those sums at full speed, on the same Mac as `calm`.
    private static let awake = 0.6

    private static func work() async -> Double {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInteractive).async {
                let start = ContinuousClock.now
                DispatchQueue.concurrentPerform(iterations: 100) { _ in
                    // El resultado se usa: si no, el compilador se salta la cuenta.
                    if chunk() == 0 { print("") }
                }
                done.resume(returning: start.duration(to: .now) / .milliseconds(1))
            }
        }
    }

    private static func chunk() -> UInt64 {
        var value: UInt64 = 88_172_645_463_325_252
        for _ in 0..<100_000 {
            value ^= value << 13
            value ^= value >> 7
            value ^= value << 17
        }
        return value
    }
}
