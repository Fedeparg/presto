import SwiftUI
import Testing
@testable import PrestoUI

/// El botón del panel de rendimiento es para quien desarrolla: en la app que se publica no sale.
@MainActor
@Suite("Botón del panel de rendimiento", .alone)
struct DebugPanelButtonTests {
    private func toolbar(showsDebugPanel: Bool) async throws -> (labels: [String], height: CGFloat) {
        _ = NSApplication.shared
        let mounted = Mounted(RootView(source: RecordingSource(), showsDebugPanel: showsDebugPanel), size: CGSize(width: 900, height: 600), styleMask: [.titled, .fullSizeContentView], isAccessible: true)
        defer { mounted.close() }
        await mounted.settle(20)
        // La barra de herramientas está en el marco de la ventana, no en su contenido.
        let frame = try #require(mounted.window.contentView?.superview)
        return (mounted.elements(in: frame).map(\.label), mounted.window.frame.height - mounted.window.contentLayoutRect.height)
    }

    @Test func soloSaleSiSePideYLaBarraMideLoMismo() async throws {
        let hidden = try await toolbar(showsDebugPanel: false), shown = try await toolbar(showsDebugPanel: true)
        #expect(shown.labels.contains(L10n.debugPanel.text) && !hidden.labels.contains(L10n.debugPanel.text))
        #expect(hidden.height == shown.height && hidden.height > 40, "\(hidden.height), \(shown.height)")
    }
}
