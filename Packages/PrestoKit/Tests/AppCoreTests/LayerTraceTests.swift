// El diagnóstico no existe en la compilación de publicación.
#if !PRESTO_PUBLICA
import AppKit
import Testing
@testable import AppCore

/// Solo apunta lo que se pinta muchas veces seguidas, y dice qué capa es.
@MainActor
@Suite("Diagnóstico de capas", .serialized)
struct LayerTraceTests {
    @Test func apuntaUnaRachaYQuéHaCambiado() async throws {
        LayerTrace.shared.start()
        let window = NSWindow(contentRect: CGRect(x: -3000, y: -3000, width: 200, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 200, height: 100)), moving = CALayer()
        view.wantsLayer = true
        window.contentView = view
        moving.bounds = CGRect(x: 0, y: 0, width: 37, height: 11)
        view.layer?.addSublayer(moving)
        window.orderFrontRegardless()
        for step in 0..<25 {
            CATransaction.setDisableActions(true)
            moving.position.x = CGFloat(step)
            try await Task.sleep(for: .milliseconds(10))
        }
        let isReported = { LayerTrace.shared.lastReport.contains { $0.contains("37×11 CALayer") && $0.contains("posición") } }
        for _ in 0..<100 where !isReported() { try await Task.sleep(for: .milliseconds(50)) }
        #expect(isReported(), "\(LayerTrace.shared.lastReport)")
        #expect(LayerTrace.shared.lastReport.first?.hasPrefix("racha de ") == true)
    }
}
#endif
