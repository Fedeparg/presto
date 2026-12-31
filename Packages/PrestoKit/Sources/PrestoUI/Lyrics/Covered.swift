import SwiftUI

/// Lo que queda debajo de la letra a pantalla completa. No basta con que no reciba el ratón: el tabulador, las
/// flechas y VoiceOver seguían en ello, y se podía reproducir otra canción a ciegas.
struct Covered: ViewModifier {
    let isCovered: Bool

    func body(content: Content) -> some View {
        content.disabled(isCovered).accessibilityHidden(isCovered)
    }
}

/// Suelta el foco del teclado de lo que se tapa y lo devuelve al destaparlo.
struct CoveredFocus: NSViewRepresentable {
    let isCovered: Bool

    func makeNSView(context: Context) -> Keeper { Keeper() }
    func updateNSView(_ view: Keeper, context: Context) { view.isCovered = isCovered }

    final class Keeper: NSView {
        private weak var saved: NSResponder?

        var isCovered = false {
            didSet {
                guard isCovered != oldValue, let window else { return }
                if isCovered {
                    let focused = window.firstResponder
                    saved = focused === window ? nil : focused
                }
                // Fuera de la actualización de SwiftUI, que mueve el foco por su cuenta.
                DispatchQueue.main.async { [weak self] in self?.move(in: window) }
            }
        }

        private func move(in window: NSWindow) {
            guard let saved else { return }
            if isCovered {
                // Si ya se lo ha quedado la letra, ahí está bien.
                if window.firstResponder === saved { window.makeFirstResponder(nil) }
            } else {
                self.saved = nil
                // Lo que tuviera el foco dentro ya no está. Si se ha pulsado en otra parte, no se le quita.
                guard window.firstResponder === window, (saved as? NSView)?.window === window else { return }
                window.makeFirstResponder(saved)
            }
        }
    }
}
