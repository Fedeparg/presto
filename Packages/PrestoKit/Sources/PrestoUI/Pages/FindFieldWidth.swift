import AppKit
import SwiftUI

/// El ancho del campo de buscar en la página, que `searchable` no deja elegir: el de Música. Si el texto de ayuda no cabe,
/// lo que pida. En una ventana estrecha el sistema lo sigue encogiendo.
struct FindFieldWidth: NSViewRepresentable {
    static let standard: CGFloat = 217

    let prompt: String

    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) {
        // El campo cambia de texto después de esta vuelta.
        view.prompt = prompt
    }

    /// Con sitio a los lados para la lupa y el botón de borrar.
    static func width(prompt: String, font: NSFont?) -> CGFloat {
        let text = (prompt as NSString).size(withAttributes: [.font: font ?? .systemFont(ofSize: NSFont.systemFontSize)]).width
        return max(standard, (text + 60).rounded(.up))
    }

    final class Finder: NSView {
        var prompt = "" { didSet { if prompt != oldValue { fit() } } }
        private var observer: (any NSObjectProtocol)?
        private var limit: NSLayoutConstraint?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observer.map(NotificationCenter.default.removeObserver)
            observer = nil
            guard let toolbar = window?.toolbar else { return }
            // SwiftUI pone el campo después que esta vista, y otra vez si cambia la barra.
            observer = NotificationCenter.default.addObserver(forName: NSToolbar.willAddItemNotification, object: toolbar, queue: .main) { [weak self] note in
                let item = note.userInfo?["item"] as? NSSearchToolbarItem
                MainActor.assumeIsolated { item.map { self?.fit($0) } }
            }
            fit()
        }

        private func fit() {
            for case let item as NSSearchToolbarItem in window?.toolbar?.items ?? [] { fit(item) }
        }

        private func fit(_ item: NSSearchToolbarItem) {
            let width = FindFieldWidth.width(prompt: prompt, font: item.searchField.font)
            guard limit?.firstItem !== item.searchField || limit?.constant != width else { return }
            // Este solo cuenta con el teclado dentro; si no, el sistema le da 325.
            item.preferredWidthForSearchField = width
            limit?.isActive = false
            limit = item.searchField.widthAnchor.constraint(lessThanOrEqualToConstant: width)
            limit?.isActive = true
        }
    }
}
