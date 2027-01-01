import Darwin
import Testing
@testable import Metrics

/// El búfer de medidas es de todo el proceso, donde corren también las pruebas de los demás: cada una busca las
/// suyas por un nombre que no usa nadie más, y ninguna lo vacía.
@Suite(.serialized) struct MetricsTests {
    private func last(_ name: String) throws -> Metrics.Sample {
        try #require(Metrics.recent.last { $0.name == name })
    }

    @Test func intervalIsRecorded() async throws {
        let interval = Metrics.begin("prueba.intervalo", "detalle")
        try await Task.sleep(for: .milliseconds(5))
        let ms = interval.end("extra")
        #expect(ms >= 4)
        let sample = try last("prueba.intervalo")
        #expect(sample.detail == "detalle · extra")
    }

    /// Los fallos no se pierden entre las medidas: el panel los enseña aunque se siga usando la app.
    @Test func failuresOutliveTheMeasurements() {
        Metrics.failure("prueba.fallo", "detalle")
        #expect(Metrics.recent.contains { $0.name == "prueba.fallo" })
        for _ in 0..<400 { Metrics.event("prueba.relleno") }
        #expect(!Metrics.recent.contains { $0.name == "prueba.fallo" })
        #expect(Metrics.failures.contains { $0.name == "prueba.fallo" && $0.detail == "detalle" })
    }

    /// Conectar el reproductor o la ubicación puede tardar lo que sea: desde el hilo principal se apunta, con su motivo si lo hay.
    /// Desde otro hilo no deja rastro.
    @Test func waitingForAServiceIsNotedOnlyOnTheMainThread() async {
        func waits(_ what: String) -> [MainThreadWait.Wait] { MainThreadWait.recent.filter { $0.what == what } }
        await Task.detached { MainThreadWait.watch(.service, "prueba.fuera") {} }.value
        #expect(waits("prueba.fuera").isEmpty)
        await MainActor.run {
            MainThreadWait.watch(.service, "prueba.dentro") {}
            MainThreadWait.allow("porque sí") { MainThreadWait.watch(.service, "prueba.admitida") {} }
        }
        #expect(waits("prueba.dentro").map(\.kind) == [.service] && waits("prueba.dentro").first?.reason == nil)
        #expect(waits("prueba.admitida").map(\.reason) == ["porque sí"])
    }

    @Test func cpuTimeOfTheSameThread() throws {
        Metrics.begin("prueba.cpu").end()
        #expect(try #require(try last("prueba.cpu").cpuMilliseconds) >= 0)
    }

    @Test func aClockBehindGivesNothing() throws {
        #expect(elapsedNanoseconds(from: 5, to: 7) == 2 && elapsedNanoseconds(from: 7, to: 7) == 0)
        #expect(elapsedNanoseconds(from: 7, to: 5) == nil && elapsedNanoseconds(from: .max, to: 0) == nil)
        let start = ThreadCPUTime(thread: 1, nanoseconds: 2_000_000)
        #expect(ThreadCPUTime(thread: 1, nanoseconds: 5_000_000).milliseconds(since: start) == 3)
        #expect(ThreadCPUTime(thread: 1, nanoseconds: 1).milliseconds(since: start) == nil)
        #expect(ThreadCPUTime(thread: 2, nanoseconds: 5_000_000).milliseconds(since: start) == nil)

        // Y en una medida de verdad, cuyo reloj de salida va muy por delante.
        var interval = Metrics.begin("prueba.reloj")
        interval.cpuStart = ThreadCPUTime(thread: try #require(ThreadCPUTime.now()).thread, nanoseconds: .max)
        interval.end()
        #expect(try last("prueba.reloj").cpuMilliseconds == nil)
    }

    /// El fallo que cerraba la app: la medida empieza en un hilo que acaba, y la termina otro que
    /// ha heredado su dirección. Con el reloj por detrás, la resta no cabe; por delante, sale un
    /// número que no es de nadie.
    @Test(arguments: [false, true]) func aThreadWithAReusedAddressIsAnotherThread(isAhead: Bool) throws {
        /// Gasta procesador hasta que el reloj del hilo pasa de ahí.
        func spend(_ nanoseconds: UInt64) { while clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) < nanoseconds {} }
        var hasReused = false
        for _ in 0..<500 where !hasReused {
            let (interval, first) = onANewThread {
                spend(1_000_000)
                return (Metrics.begin("prueba.hilo"), UInt(bitPattern: pthread_self()))
            }
            hasReused = onANewThread {
                if isAhead { spend(5_000_000) }
                interval.end()
                return UInt(bitPattern: pthread_self()) == first
            }
            #expect(try last("prueba.hilo").cpuMilliseconds == nil)
        }
        try #require(hasReused, "ningún hilo ha heredado la dirección del anterior: no se ha probado nada")
    }

    @Test func framesOutsideTheStackAreNotRead() {
        let stack = StackBounds(top: 0x2000, size: 0x1000)
        #expect(stack.holdsFrame(at: 0x1000) && stack.holdsFrame(at: 0x1FF0))
        #expect(!stack.holdsFrame(at: 0xFF8) && !stack.holdsFrame(at: 0x1FF8) && !stack.holdsFrame(at: 0x2000) && !stack.holdsFrame(at: 0x1004))
        #expect(!stack.holdsFrame(at: UInt.max - 7), "sumarle dieciséis da la vuelta")
        #expect(StackBounds(top: 0x1000, size: 0x2000).low == 0 && !StackBounds(top: 0x1000, size: 0x2000).holdsFrame(at: 0))
    }

    @Test func processorTimeFitsAndNeverDividesByZero() {
        #expect(MemoryProbe.milliseconds(user: 2_000_000, system: 1_000_000, base: .init(numer: 125, denom: 3)) == 125)
        #expect(MemoryProbe.milliseconds(user: .max, system: .max, base: .init(numer: 1, denom: 1)) > 0)
        #expect(MemoryProbe.milliseconds(user: 1, system: 1, base: .init(numer: 1, denom: 0)) == 0)
    }

    @Test func bufferIsBounded() {
        var buffer = Metrics.Buffer(capacity: 3)
        for i in 0..<5 { buffer.append(name: "n", detail: "\(i)", milliseconds: 1, cpuMilliseconds: nil) }
        #expect(buffer.samples.map(\.detail) == ["2", "3", "4"])
        #expect(buffer.samples.map(\.id) == [3, 4, 5])
        buffer.removeAll()
        #expect(buffer.samples.isEmpty)
    }

    @Test func ownFootprintIsPositive() {
        #expect(MemoryProbe.footprintMB() > 1)
        // El nombre del propio proceso de pruebas tiene que encontrarse a sí mismo.
        var buffer = [CChar](repeating: 0, count: 256)
        #expect(proc_name(getpid(), &buffer, UInt32(buffer.count)) > 0)
        let ownName = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        #expect(MemoryProbe.pids(named: ownName).contains(getpid()))
    }
}

private final class Job {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
}

/// Hace algo en un hilo recién creado y espera a que el hilo haya acabado del todo.
private func onANewThread<T>(_ work: @escaping () -> T) -> T {
    var result: T?
    let job = Job { result = work() }
    var thread: pthread_t?
    let status = pthread_create(&thread, nil, {
        Unmanaged<Job>.fromOpaque($0).takeUnretainedValue().run()
        return nil
    }, Unmanaged.passUnretained(job).toOpaque())
    precondition(status == 0 && pthread_join(thread!, nil) == 0)
    withExtendedLifetime(job) {}
    return result!
}
