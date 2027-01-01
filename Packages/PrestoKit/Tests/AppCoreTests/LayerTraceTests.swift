// El diagnóstico no existe en la compilación de publicación.
#if !PRESTO_PUBLICA
import AppKit
import Testing
@testable import AppCore

/// Solo apunta lo que se pinta muchas veces seguidas, y dice qué capa es.
@MainActor
@Suite("Diagnóstico de capas", .serialized)
struct LayerTraceTests {
    /// El reloj lo lleva la prueba y no hay ninguna espera: entre que se mueve la capa y se mira lo apuntado no corre nada más.
    @Test func apuntaUnaRachaYQuéHaCambiado() {
        var time = 100.0
        let trace = LayerTrace(now: { time }), moving = CALayer()
        LayerTrace.start()
        LayerTrace.current = trace
        defer { LayerTrace.current = .shared }
        let window = NSWindow(contentRect: CGRect(x: -3000, y: -3000, width: 200, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        view.wantsLayer = true
        window.contentView = view
        moving.bounds = CGRect(x: 0, y: 0, width: 37, height: 11)
        view.layer?.addSublayer(moving)
        window.orderFrontRegardless()
        CATransaction.flush()

        /// Una vuelta del hilo principal en la que la capa se mueve y se envía. Los tiempos son potencias de dos, que se suman sin
        /// redondeos: 24 vueltas de 1/64 + 1/256 y 1/256 más.
        func turn(after pause: Double) {
            time += pause
            trace.turnBegan()
            CATransaction.setDisableActions(true)
            moving.position.x += 1
            CATransaction.flush()
            time += 1 / 256
            trace.turnEnded()
        }
        // Menos de ocho y una pausa: no es una racha.
        for _ in 0..<(LayerTrace.minimum - 1) { turn(after: 1 / 64) }
        turn(after: 1)
        #expect(trace.lastReport.isEmpty, "\(trace.lastReport)")
        // Con la de después de la pausa, veinticinco seguidas.
        for _ in 0..<24 { turn(after: 1 / 64) }
        turn(after: 1)
        #expect(trace.lastReport.first?.contains("25 vueltas en 472 ms, la más larga 3 ms") == true, "\(trace.lastReport)")
        #expect(trace.lastReport.contains { $0.contains("37×11 CALayer") && $0.contains("posición") }, "\(trace.lastReport)")
    }
}
#endif
