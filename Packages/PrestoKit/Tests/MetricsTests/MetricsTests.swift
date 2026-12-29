import Darwin
import Testing
@testable import Metrics

@Suite(.serialized) struct MetricsTests {
    @Test func intervalIsRecorded() async throws {
        Metrics.reset()
        let interval = Metrics.begin("prueba", "detalle")
        try await Task.sleep(for: .milliseconds(5))
        let ms = interval.end("extra")
        #expect(ms >= 4)
        let last = try #require(Metrics.recent.last)
        #expect(last.name == "prueba")
        #expect(last.detail == "detalle · extra")
    }

    @Test func bufferIsBounded() {
        Metrics.reset()
        for i in 0..<400 { Metrics.record(name: "n", detail: "\(i)", milliseconds: 1) }
        #expect(Metrics.recent.count == 300)
        #expect(Metrics.recent.last?.detail == "399")
    }

    @Test func ownFootprintIsPositive() {
        #expect(MemoryProbe.footprintMB() > 1)
        // El nombre del propio proceso de pruebas tiene que encontrarse a sí mismo.
        var buffer = [CChar](repeating: 0, count: 256)
        #expect(proc_name(getpid(), &buffer, UInt32(buffer.count)) > 0)
        #expect(MemoryProbe.pids(named: String(cString: buffer)).contains(getpid()))
    }
}
