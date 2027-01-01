import AppKit
import PreferencesTestSupport
import SwiftUI
import Testing
@testable import PrestoUI

/// Las pantallas puestas en una ventana que no se llega a enseñar: se mide dónde queda cada cosa.
@MainActor
@Suite("Primera ejecución: la ventana", .alone)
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
        let defaults = ScratchPreferences.name()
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

    /// El aviso va en la barra de herramientas de la ventana: dentro del contenido tapaba el título de la página.
    @Test func elAvisoDeSincronizaciónVaEnLaBarraDeHerramientasYNoTapaLaPágina() async throws {
        let defaults = ScratchPreferences.name()
        defer { UserDefaults.standard.removePersistentDomain(forName: defaults) }
        var retries = 0
        let model = FirstRunModel(session: AccountSession(defaults: UserDefaults(suiteName: defaults)!), probes: FirstRunProbes(
            permission: { .authorized }, requestPermission: { .authorized }, hasConnected: { true }, connect: { nil }, canPlayCatalog: { true },
            retrySync: {
                retries += 1
                return true
            }
        ))
        // Ya puesto al montar: un cambio se anuncia, y los anuncios son de todo el proceso, donde otras
        // pruebas que van a la vez los oyen.
        model.sync = .paused
        let mounted = Mounted(
            FirstRunGate(model: model) { RootView(source: RecordingSource()) },
            size: CGSize(width: 900, height: 600), styleMask: [.titled, .fullSizeContentView], isAccessible: true
        )
        defer { mounted.close() }
        mounted.window.contentView?.layoutSubtreeIfNeeded()
        // Sin esperar a nada desde que ha aparecido: otra prueba que vaya a la vez puede montar la suya.
        let root = try #require(UIAutomation.root)
        await mounted.settle(20)
        // La barra de herramientas está en el marco de la ventana, no en su contenido.
        let frame = try #require(mounted.window.contentView?.superview)
        let toolbarHeight = mounted.window.frame.height - mounted.window.contentLayoutRect.height
        func retry() -> Mounted.Element? { mounted.elements(in: frame).first { $0.label == L10n.retry.text } }
        #expect(await mounted.until { retry() != nil })
        let button = try #require(retry())
        let position = try #require(button.object.value(forKey: "accessibilityFrame") as? NSValue).rectValue
        #expect(position.minY >= mounted.window.frame.maxY - toolbarHeight, "por debajo de la barra: \(position), \(mounted.window.frame)")
        button.press()
        #expect(await mounted.until { retries == 1 })

        // La letra a pantalla completa esconde el resto de la barra: el aviso no se queda encima.
        root.toggleLyricsFullScreen()
        #expect(await mounted.until { retry() == nil })
        root.toggleLyricsFullScreen()
        #expect(await mounted.until { retry() != nil })

        model.sync = nil
        #expect(await mounted.until { retry() == nil })
        #expect(mounted.window.frame.height - mounted.window.contentLayoutRect.height == toolbarHeight, "la barra no cambia de alto")
    }
}
