import AppKit
import SwiftUI

/// Dónde va la ventana del minirreproductor. Medidas de AppKit: el origen está abajo a la izquierda de la pantalla principal, y
/// las demás pantallas pueden quedar en negativo. De cada una cuenta lo que dejan libre la barra de menús y el Dock.
enum MiniPlayerPlace {
    /// Hasta los bordes de la pantalla, la primera vez.
    static let margin: CGFloat = 20
    static let key = "miniPlayer.place"

    /// Al abrirla: donde se dejó o, la primera vez, arriba a la derecha de la pantalla en la que está la ventana principal.
    /// Siempre entera.
    ///
    /// - Parameter minimumHeight: lo menos que puede medir de alto. Si no cabe, se encoge hasta ahí.
    static func opening(size: CGSize, minimumHeight: CGFloat = 0, saved: CGRect?, main: CGRect?, screens: [CGRect]) -> CGRect? {
        if let saved, let screen = screen(of: saved, in: screens) { return fitted(anchored(size, to: saved), in: screen, minimumHeight) }
        guard let screen = main.flatMap({ screen(of: $0, in: screens) }) ?? screens.first else { return nil }
        return fitted(CGRect(origin: CGPoint(x: screen.maxX - margin - size.width, y: screen.maxY - margin - size.height), size: size), in: screen, minimumHeight)
    }

    /// Ya abierta, al cambiar lo que mide: un panel, la letra más grande. Crece hacia abajo desde donde la dejó el usuario, y
    /// sube lo justo si no cabe. Lo que él haya sacado de la pantalla se respeta: no se sale más de lo que estaba.
    static func resized(to size: CGSize, minimumHeight: CGFloat = 0, from home: CGRect, screens: [CGRect]) -> CGRect {
        let frame = anchored(size, to: home)
        return screen(of: home, in: screens).map { fitted(frame, in: $0.union(home), minimumHeight) } ?? frame
    }

    /// Con el borde de arriba en su sitio y centrada, que es como crece la ventana.
    private static func anchored(_ size: CGSize, to frame: CGRect) -> CGRect {
        CGRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height)
    }

    /// Movida lo mínimo para que quepa, y más baja si no cabe de ninguna manera. Si ni así, manda la esquina de arriba a la
    /// izquierda, donde están los botones de la ventana.
    private static func fitted(_ frame: CGRect, in screen: CGRect, _ minimumHeight: CGFloat) -> CGRect {
        let height = min(frame.height, max(screen.height, minimumHeight))
        let x = max(screen.minX, min(frame.minX, screen.maxX - frame.width)), top = min(screen.maxY, max(frame.maxY, screen.minY + height))
        return CGRect(x: x.rounded(), y: (top - height).rounded(), width: frame.width, height: height)
    }

    /// Aquella en la que está la mayor parte de la ventana y, si no toca ninguna, la más cercana.
    private static func screen(of frame: CGRect, in screens: [CGRect]) -> CGRect? {
        func overlap(_ screen: CGRect) -> CGFloat {
            let shared = screen.intersection(frame)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        func distance(_ screen: CGRect) -> CGFloat {
            hypot(max(screen.minX - frame.midX, frame.midX - screen.maxX, 0), max(screen.minY - frame.midY, frame.midY - screen.maxY, 0))
        }
        return screens.max { (overlap($0), -distance($0)) < (overlap($1), -distance($1)) }
    }

    /// Como guarda el sistema los marcos de las demás ventanas: cuatro números.
    static func text(of frame: CGRect) -> String { [frame.minX, frame.minY, frame.width, frame.height].map { "\(Int($0.rounded()))" }.joined(separator: " ") }

    /// `nil` si lo guardado no sirve.
    static func frame(from text: String?) -> CGRect? {
        let numbers = (text ?? "").split(separator: " ").compactMap { Int($0) }.map(CGFloat.init)
        guard numbers.count == 4, numbers[2] > 0, numbers[3] > 0, numbers.allSatisfy({ abs($0) < 1e6 }) else { return nil }
        return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    }
}

/// Coloca la ventana cada vez que se abre, antes de que se vea, y apunta dónde la deja el usuario.
///
/// Excepción de AppKit: `defaultWindowPlacement` solo cuenta la primera vez, no al volver a abrirla ni cuando crece, y de dónde la
/// han dejado SwiftUI no dice nada.
struct MiniPlayerPlacer: NSViewControllerRepresentable {
    func makeNSViewController(context: Context) -> Placer { Placer() }
    func updateNSViewController(_ controller: Placer, context: Context) {}

    final class Placer: NSViewController {
        private let defaults: UserDefaults
        private let screens: @MainActor () -> [CGRect]
        private let main: @MainActor () -> CGRect?
        /// Donde la dejó el usuario, con lo que medía entonces. `nil` si no la ha movido nunca. Con un panel abierto puede estar más
        /// arriba, y al cerrarlo vuelve.
        private var home: CGRect?
        /// La ha movido desde que se abrió: lo que haya sacado de la pantalla se queda fuera.
        private var isHeld = false
        /// Dónde estaba la ventana principal al abrir esta.
        private var mainFrame: CGRect?
        /// El último marco, para saber si lo que ha cambiado es el sitio o la medida.
        private var last = CGRect.zero

        init(
            defaults: UserDefaults = .standard, screens: @escaping @MainActor () -> [CGRect] = { UIAutomation.miniPlayerScreens ?? NSScreen.screens.map(\.visibleFrame) },
            main: @escaping @MainActor () -> CGRect? = { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(MiniPlayerScene.mainWindowID) == true }?.frame }
        ) {
            self.defaults = defaults
            self.screens = screens
            self.main = main
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func loadView() { view = Empty() }

        override func viewWillAppear() {
            super.viewWillAppear()
            guard let window = view.window else { return }
            let center = NotificationCenter.default
            center.removeObserver(self)
            center.addObserver(self, selector: #selector(moved), name: NSWindow.didMoveNotification, object: window)
            center.addObserver(self, selector: #selector(resized), name: NSWindow.didResizeNotification, object: window)
            (home, mainFrame, isHeld) = (home ?? MiniPlayerPlace.frame(from: defaults.string(forKey: MiniPlayerPlace.key)), main(), false)
            place(window)
        }

        /// Cerrada, encoge, y eso no es moverla.
        override func viewWillDisappear() {
            super.viewWillDisappear()
            NotificationCenter.default.removeObserver(self)
        }

        private func place(_ window: NSWindow) {
            let size = window.frame.size, minimumHeight = window.frameRect(forContentRect: CGRect(origin: .zero, size: window.contentMinSize)).height, screens = screens()
            let frame = if isHeld, let home { MiniPlayerPlace.resized(to: size, minimumHeight: minimumHeight, from: home, screens: screens) } else {
                MiniPlayerPlace.opening(size: size, minimumHeight: minimumHeight, saved: home, main: mainFrame, screens: screens)
            }
            last = frame ?? window.frame
            if window.frame != last { window.setFrame(last, display: false) }
        }

        @objc private func moved() {
            guard let window = view.window, window.frame.size == last.size, window.frame.origin != last.origin else { return }
            keep(window.frame)
        }

        @objc private func resized() {
            guard let window = view.window, window.frame.size != last.size else { return }
            // Estirándola por un borde, manda quien la estira.
            if window.inLiveResize { keep(window.frame) } else { place(window) }
        }

        private func keep(_ frame: CGRect) {
            (home, last, isHeld) = (frame, frame, true)
            defaults.set(MiniPlayerPlace.text(of: frame), forKey: MiniPlayerPlace.key)
        }
    }

    private final class Empty: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
