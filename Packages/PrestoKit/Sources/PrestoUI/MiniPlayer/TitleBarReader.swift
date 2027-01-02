import AppKit
import SwiftUI

/// Dice lo que mide la barra de título de la ventana, y avisa cuando cambia.
///
/// Excepción de AppKit: `safeAreaInsets` lo dice desde una vista, y la vista se mueve. Mientras la ventana se ajusta a
/// una medida nueva, SwiftUI centra el contenido en ella y cada lectura daba otra altura: con una barra de
/// herramientas, que es más alta, la app llegó a quedarse colgada. La ventana da siempre la buena.
struct TitleBarReader: NSViewRepresentable {
    let action: @MainActor (CGFloat) -> Void

    func makeNSView(context: Context) -> Reader { Reader() }
    func updateNSView(_ view: Reader, context: Context) { view.action = action }

    final class Reader: NSView {
        var action: (@MainActor (CGFloat) -> Void)?
        private var height: CGFloat?
        private var watch: NSKeyValueObservation?

        override func viewDidMoveToWindow() {
            watch = window?.observe(\.contentLayoutRect) { [weak self] _, _ in MainActor.assumeIsolated { self?.read() } }
            // Later: SwiftUI is still placing this view.
            Task { [weak self] in self?.read() }
        }

        /// A new height is told at once, while the toolbar comes or goes: SwiftUI measures the window again right after, and told
        /// later it did so with the old one. The window jumped the difference and came back.
        private func read() {
            guard let window else { return }
            let height = window.frame.height - window.contentLayoutRect.height
            guard height != self.height else { return }
            self.height = height
            action?(height)
        }
    }
}
