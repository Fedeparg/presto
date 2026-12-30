import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Las pantallas puestas en una ventana que no se llega a enseñar: se mide dónde queda cada cosa.
@MainActor
@Suite("Primera ejecución: la ventana")
struct FirstRunLayoutTests {
    /// La ventana más pequeña, sin la barra de título.
    private static let smallest = CGSize(width: 760, height: 428)

    private func host(_ view: some View) async -> NSView {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: Self.smallest)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        return host
    }

    private func views(named name: String, in view: NSView) -> [NSView] {
        view.subviews.flatMap { (String(describing: type(of: $0)) == name ? [$0] : []) + views(named: name, in: $0) }
    }

    @Test(arguments: [FirstRunStep.welcome, .permissionDenied, .noSession], [1.0, 2.0] as [CGFloat])
    func losBotonesSeVenEnLaVentanaMásBaja(step: FirstRunStep, textScale: CGFloat) async {
        let defaults = "presto.tests.firstrun.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: defaults) }
        let model = FirstRunModel(session: AccountSession(defaults: UserDefaults(suiteName: defaults)!), probes: FirstRunProbes(
            permission: { .denied }, requestPermission: { .denied }, hasConnected: { false }, connect: { nil }, canPlayCatalog: { true }
        ))
        let screen = await host(FirstRunScreen(step: step, model: model).environment(\.textScale, textScale))
        // AppKit pone un aro de foco encima de cada botón: es lo único que dice dónde están sin árbol de accesibilidad.
        let buttons = views(named: "_FocusRingView", in: screen)
        #expect(buttons.count == step.actions.count)
        for button in buttons {
            let frame = button.convert(button.bounds, to: screen)
            #expect(screen.bounds.contains(frame), "\(frame)")
        }
        // Con el tamaño normal cabe todo y queda centrado, como antes; solo si no cabe se desplaza.
        #expect(views(named: "HostingScrollView", in: screen).isEmpty == (textScale == 1), "\(views(named: "HostingScrollView", in: screen).count)")
    }
}
