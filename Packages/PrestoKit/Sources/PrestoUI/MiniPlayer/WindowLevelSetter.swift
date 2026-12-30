import AppKit
import SwiftUI

/// Pone la ventana delante de las demás, o la devuelve a su sitio, sin cerrarla.
///
/// Excepción de AppKit: el modificador `windowLevel(_:)` de las escenas solo se aplica al abrir la
/// ventana. Cambiar su valor, o volver a llamar a `openWindow`, no mueve una que ya está abierta
/// (comprobado en macOS 27.3).
struct WindowLevelSetter: NSViewRepresentable {
    let staysOnTop: Bool

    func makeNSView(context: Context) -> Setter { Setter() }
    func updateNSView(_ view: Setter, context: Context) { view.staysOnTop = staysOnTop }

    final class Setter: NSView {
        var staysOnTop = false { didSet { apply() } }

        override func viewDidMoveToWindow() { apply() }

        private func apply() { window?.level = staysOnTop ? .floating : .normal }
    }
}
