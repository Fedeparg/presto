import AppKit
import SwiftUI

/// Al abrirse la ventana, ningún botón sale elegido.
///
/// Con la «Navegación con teclado» de macOS, al enseñar una ventana en la que nadie tiene el foco, el sistema se lo da al
/// primer control que lo admite: en Inicio, el título de la segunda fila, que es el primero que lleva a «ver todo». Aquí se
/// le quita antes de que se pinte. El primer tabulador empieza entonces por el principio de la página, y el recorrido es el
/// de siempre.
///
/// Con AppKit: SwiftUI no dice quién tiene el foco, y `defaultFocus` solo sabe dárselo a otro.
struct OpeningFocus: NSViewControllerRepresentable {
    func makeNSViewController(context: Context) -> Watcher { Watcher() }
    func updateNSViewController(_ controller: Watcher, context: Context) {}

    final class Watcher: NSViewController {
        /// Con VoiceOver el foco se queda donde lo pone el sistema: es por donde empieza a leer.
        private let usesVoiceOver: @MainActor () -> Bool
        /// Nadie tenía el foco antes de enseñarla.
        private var wasFree = false

        init(usesVoiceOver: @escaping @MainActor () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled }) {
            self.usesVoiceOver = usesVoiceOver
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func loadView() { view = Empty() }

        /// Cada vez que se abre, justo antes de que se vea.
        override func viewWillAppear() {
            super.viewWillAppear()
            wasFree = view.window.map { $0.firstResponder === $0 } ?? false
        }

        override func viewDidAppear() {
            super.viewDidAppear()
            guard wasFree, let window = view.window, !usesVoiceOver(), !Self.isQuiet(window.firstResponder) else { return }
            window.makeFirstResponder(nil)
        }

        /// Una lista o un campo lo reciben también sin la navegación con teclado, y no llevan el anillo: así las flechas mueven la
        /// barra lateral desde el principio, como en cualquier app.
        private static func isQuiet(_ responder: NSResponder?) -> Bool { responder is NSTableView || responder is NSText || responder is NSWindow }
    }

    private final class Empty: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
