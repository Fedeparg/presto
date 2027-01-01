import AppKit
import SwiftUI

/// El botón verde del minirreproductor abre el reproductor a pantalla completa, como en Música.
///
/// Excepción de AppKit: esta ventana no tiene pantalla completa propia ni se amplía, así que SwiftUI deja el botón
/// apagado, y no hay modificador para cambiar lo que hace.
struct FullScreenButton: NSViewRepresentable {
    /// `nil`: no hay nada que enseñar, y el botón se apaga.
    let action: (@MainActor () -> Void)?

    func makeNSView(context: Context) -> Setter { Setter() }
    func updateNSView(_ view: Setter, context: Context) { view.action = action }

    final class Setter: NSView {
        var action: (@MainActor () -> Void)? { didSet { apply() } }
        /// SwiftUI vuelve a poner el estilo de la ventana cada vez que cambian sus medidas.
        private var watch: NSKeyValueObservation?

        override func viewDidMoveToWindow() {
            watch = window?.observe(\.styleMask) { [weak self] _, _ in MainActor.assumeIsolated { self?.apply() } }
            apply()
        }

        private func apply() {
            guard let window, let button = window.standardWindowButton(.zoomButton) else { return }
            (button.target, button.action) = (self, #selector(press))
            // En una ventana de tamaño fijo el sistema no deja encenderlo. Con esto sí, y el tamaño sigue fijo: lo
            // sujetan el mínimo y el máximo del contenido, que son iguales.
            if action != nil, !window.styleMask.contains(.resizable) { window.styleMask.insert(.resizable) }
            button.isEnabled = action != nil
        }

        @objc private func press() { action?() }
    }
}
