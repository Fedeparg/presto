import Darwin

/// Lo que va de un reloj a otro, o nada si el de llegada va por detrás. Restar sin mirar cierra
/// la app: son enteros sin signo.
func elapsedNanoseconds(from start: UInt64, to end: UInt64) -> UInt64? {
    let (elapsed, overflow) = end.subtractingReportingOverflow(start)
    return overflow ? nil : elapsed
}

/// Procesador gastado por un hilo hasta un momento dado.
///
/// Cada hilo tiene su propio reloj, así que dos lecturas solo se pueden restar si son del mismo.
/// El hilo se reconoce por su número, que el sistema no repite; la dirección que da
/// `pthread_self()` no vale, porque pasa a otro hilo en cuanto el primero acaba.
struct ThreadCPUTime: Sendable {
    let thread: UInt64
    let nanoseconds: UInt64

    /// La del hilo que lo pide.
    static func now() -> ThreadCPUTime? {
        var thread: UInt64 = 0
        guard pthread_threadid_np(nil, &thread) == 0 else { return nil }
        let nanoseconds = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        // Cero es la respuesta del sistema cuando no puede leer el reloj.
        return nanoseconds == 0 ? nil : ThreadCPUTime(thread: thread, nanoseconds: nanoseconds)
    }

    /// Nada si son de hilos distintos o si el reloj va hacia atrás.
    func milliseconds(since start: ThreadCPUTime) -> Double? {
        guard thread == start.thread, let elapsed = elapsedNanoseconds(from: start.nanoseconds, to: nanoseconds) else { return nil }
        return Double(elapsed) / 1e6
    }
}

/// Los límites de la pila de un hilo.
struct StackBounds: Sendable {
    let low: UInt
    let top: UInt

    init(top: UInt, size: UInt) {
        self.top = top
        low = size > top ? 0 : top - size
    }

    /// Si en esa dirección puede haber un marco: dos palabras, enteras dentro de la pila. Un
    /// registro con cualquier otra cosa puede traer un número enorme, y sumarle daría la vuelta.
    func holdsFrame(at address: UInt) -> Bool {
        address != 0 && address >= low && address < top && top - address >= 16 && address & 7 == 0
    }
}
