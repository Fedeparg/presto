import Testing
@testable import AppCore

@MainActor
@Suite("Reparto de valores")
struct BroadcastTests {
    @Test func cadaUnoRecibeLoSuyoDesdeQueSeApunta() async {
        let broadcast = Broadcast<Int>(bufferingPolicy: .unbounded)
        #expect(broadcast.isIdle)
        let first = broadcast.stream()
        broadcast.send(1)
        let second = broadcast.stream(startingWith: 0)
        broadcast.send(2)
        broadcast.finish()
        #expect(broadcast.isIdle)
        #expect(await collect(first) { _ in false } == [1, 2])
        #expect(await collect(second) { _ in false } == [0, 2])
    }

    /// A quien va atrasado solo le interesa lo último.
    @Test func porDefectoSoloSeGuardaLoÚltimo() async {
        let broadcast = Broadcast<Int>()
        let stream = broadcast.stream(startingWith: 0)
        (1...3).forEach(broadcast.send)
        broadcast.finish()
        #expect(await collect(stream) { _ in false } == [3])
    }

    @Test func quienDejaDeEscucharSeOlvida() async {
        let broadcast = Broadcast<Int>()
        let stream = broadcast.stream()
        let listening = Task { for await _ in stream {} }
        #expect(!broadcast.isIdle)
        listening.cancel()
        #expect(await eventually { @MainActor in broadcast.isIdle })
    }
}
