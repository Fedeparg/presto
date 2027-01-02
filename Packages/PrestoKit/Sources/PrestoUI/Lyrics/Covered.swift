import SwiftUI

/// Lo que queda debajo de la letra a pantalla completa. No basta con que no reciba el ratón: el tabulador, las
/// flechas y VoiceOver seguían en ello, y se podía reproducir otra canción a ciegas.
struct Covered: ViewModifier {
    let isCovered: Bool
    /// Desde que empieza a taparse hasta que empieza a destaparse. Apagado se ve distinto: eso, cuando ya no se ve.
    let isHidden: Bool
    /// Lo que esconde `CoveredFocus` ya no se alcanza de ninguna manera.
    var isDisabled = true

    func body(content: Content) -> some View {
        content.disabled(isCovered && isDisabled).accessibilityHidden(isHidden)
    }
}

/// Esconde la barra lateral, la página y el panel mientras no se ven, y suelta y devuelve el foco del teclado.
///
/// Esconder una vista no repinta nada. Con `.disabled`, al cerrar cambiaba de aspecto todo lo que hay en la página justo antes
/// de empezar a moverse: de 20 a 30 ms.
///
/// Con AppKit: una `List` desactivada sigue siendo una parada del tabulador (comprobado), y con las flechas
/// se cambiaría de sección. Y SwiftUI no dice qué tiene el foco, para poder devolvérselo.
struct CoveredFocus: NSViewRepresentable {
    let isCovered: Bool

    func makeNSView(context: Context) -> Keeper { Keeper() }
    func updateNSView(_ view: Keeper, context: Context) { view.isCovered = isCovered }

    final class Keeper: NSView {
        private weak var saved: NSResponder?
        /// La barra lateral, la página y el panel, mientras están escondidos.
        private weak var page: NSView?
        /// Las listas que había al taparla. La cola de la pantalla completa se crea después, y sí lo admite.
        private var lists: [NSTableView] = []

        var isCovered = false {
            didSet {
                guard isCovered != oldValue, let window else { return }
                if !isCovered {
                    page?.isHidden = false
                    page = nil
                }
                if isCovered {
                    let focused = window.firstResponder
                    saved = focused === window ? nil : focused
                    lists = window.contentView.map(Self.lists) ?? []
                }
                for list in lists { list.refusesFirstResponder = isCovered }
                if !isCovered { lists = [] }
                // Fuera de la actualización de SwiftUI, que mueve el foco por su cuenta.
                DispatchQueue.main.async { [weak self] in
                    self?.move(in: window)
                    self?.hidePage(in: window)
                }
            }
        }

        private static func lists(in view: NSView) -> [NSTableView] {
            ((view as? NSTableView).map { [$0] } ?? []).filter { !$0.refusesFirstResponder } + view.subviews.flatMap(lists)
        }

        private func hidePage(in window: NSWindow) {
            func split(in view: NSView) -> NSView? { view is NSSplitView ? view : view.subviews.lazy.compactMap(split).first }
            guard isCovered, page == nil, var view = window.contentView.flatMap(split) else { return }
            while let parent = view.superview, !isDescendant(of: parent) { view = parent }
            view.isHidden = true
            page = view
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
