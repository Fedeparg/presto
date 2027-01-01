import AppKit
import SwiftUI

/// Dónde va una ventana que se abre aparte de la principal: el minirreproductor y «Ahora suena». Medidas de AppKit: el origen
/// está abajo a la izquierda de la pantalla principal, y las demás pantallas pueden quedar en negativo. De cada una cuenta lo que
/// dejan libre la barra de menús y el Dock.
enum WindowPlace {
    /// Hasta los bordes de la pantalla, la primera vez.
    static let margin: CGFloat = 20

    /// Dónde sale la primera vez, en la pantalla en la que está la ventana principal.
    enum Start { case topTrailing, center }

    /// Al abrirla: donde se dejó o, la primera vez, donde diga `start`. Siempre entera.
    ///
    /// - Parameter minimumHeight: lo menos que puede medir de alto. Si no cabe, se encoge hasta ahí.
    static func opening(size: CGSize, minimumHeight: CGFloat = 0, saved: CGRect?, main: CGRect?, screens: [CGRect], start: Start = .topTrailing) -> CGRect? {
        if let saved, let screen = screen(of: saved, in: screens) { return fitted(anchored(size, to: saved), in: screen, minimumHeight) }
        guard let screen = main.flatMap({ screen(of: $0, in: screens) }) ?? screens.first else { return nil }
        let origin = switch start {
        case .topTrailing: CGPoint(x: screen.maxX - margin - size.width, y: screen.maxY - margin - size.height)
        case .center: CGPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2)
        }
        return fitted(CGRect(origin: origin, size: size), in: screen, minimumHeight)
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

    /// La medida que se le puede dar a una ventana que el usuario estira: la que tenía, o la de la primera vez, sin pasar de la
    /// pantalla ni quedarse por debajo de su mínimo.
    static func size(_ size: CGSize, minimum: CGSize, saved: CGRect?, main: CGRect?, screens: [CGRect]) -> CGSize {
        let size = saved?.size ?? size
        guard let screen = (saved ?? main).flatMap({ screen(of: $0, in: screens) }) ?? screens.first else { return size }
        return CGSize(width: max(minimum.width, min(size.width, screen.width)), height: max(minimum.height, min(size.height, screen.height)))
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
struct WindowPlacer: NSViewControllerRepresentable {
    /// Con qué nombre se guarda.
    let key: String
    /// Lo que mide la primera vez, si luego la estira el usuario: también se recuerda, y sale en el centro. Sin ella, el tamaño lo
    /// pone el contenido.
    var size: CGSize?

    func makeNSViewController(context: Context) -> Placer { Placer(key: key, size: size) }
    func updateNSViewController(_ controller: Placer, context: Context) {}

    final class Placer: NSViewController {
        private let key: String
        private let size: CGSize?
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
        /// La ventana está abierta y se sigue.
        private var isOpen = false
        /// El último marco, para saber si lo que ha cambiado es el sitio o la medida.
        private var last = CGRect.zero

        init(
            key: String, size: CGSize? = nil, defaults: UserDefaults = .standard, screens: @escaping @MainActor () -> [CGRect] = { UIAutomation.windowScreens ?? NSScreen.screens.map(\.visibleFrame) },
            main: @escaping @MainActor () -> CGRect? = { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(MiniPlayerScene.mainWindowID) == true }?.frame }
        ) {
            self.key = key
            self.size = size
            self.defaults = defaults
            self.screens = screens
            self.main = main
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func loadView() {
            let empty = Empty()
            empty.moved = { [weak self] in self?.open() }
            view = empty
        }

        override func viewWillAppear() {
            super.viewWillAppear()
            open()
        }

        /// La primera vez, SwiftUI anuncia que va a verse antes de ponerla en su ventana.
        private func open() {
            guard !isOpen, let window = view.window else { return }
            isOpen = true
            let center = NotificationCenter.default
            center.removeObserver(self)
            center.addObserver(self, selector: #selector(moved), name: NSWindow.didMoveNotification, object: window)
            center.addObserver(self, selector: #selector(resized), name: NSWindow.didResizeNotification, object: window)
            (home, mainFrame, isHeld) = (home ?? WindowPlace.frame(from: defaults.string(forKey: key)), main(), false)
            place(window)
        }

        /// Cerrada, encoge, y eso no es moverla.
        override func viewWillDisappear() {
            super.viewWillDisappear()
            isOpen = false
            NotificationCenter.default.removeObserver(self)
        }

        private func place(_ window: NSWindow) {
            let minimum = window.frameRect(forContentRect: CGRect(origin: .zero, size: window.contentMinSize)).size, minimumHeight = minimum.height, screens = screens()
            let size = size.map { WindowPlace.size($0, minimum: minimum, saved: home, main: mainFrame, screens: screens) } ?? window.frame.size
            let frame = if isHeld, let home { WindowPlace.resized(to: size, minimumHeight: minimumHeight, from: home, screens: screens) } else {
                WindowPlace.opening(size: size, minimumHeight: minimumHeight, saved: home, main: mainFrame, screens: screens, start: self.size == nil ? .topTrailing : .center)
            }
            last = frame ?? window.frame
            if window.frame != last { window.setFrame(last, display: false) }
        }

        @objc private func moved() {
            guard let window = view.window, !isFullScreen(window), window.frame.size == last.size, window.frame.origin != last.origin else { return }
            keep(window.frame)
        }

        @objc private func resized() {
            guard let window = view.window, !isFullScreen(window), window.frame.size != last.size else { return }
            // Estirándola por un borde, manda quien la estira. Si su medida no la pone el contenido, también con las órdenes del
            // menú Ventana; antes de verse y al cerrarse, es cosa de SwiftUI.
            if window.inLiveResize || (size != nil && window.isVisible) { keep(window.frame) } else { place(window) }
        }

        /// Ahí el marco es la pantalla, y al salir vuelve al suyo.
        private func isFullScreen(_ window: NSWindow) -> Bool { window.styleMask.contains(.fullScreen) }

        private func keep(_ frame: CGRect) {
            (home, last, isHeld) = (frame, frame, true)
            defaults.set(WindowPlace.text(of: frame), forKey: key)
        }
    }

    private final class Empty: NSView {
        var moved: () -> Void = {}

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            moved()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
