import SwiftUI

/// Al volver la barra lateral, que sean las demás columnas las que le dejen sitio. Por su cuenta, el sistema ensancha
/// la ventana lo que mide la barra: con `PanelRoom`, cada panel que se cerrara la dejaría más ancha.
///
/// Excepción de AppKit: SwiftUI no deja elegirlo. Es una propiedad pública de la columna,
/// `NSSplitViewItem.collapseBehavior`, y se llega a ella desde dentro de la propia barra. Si algún día no se
/// encontrara, lo único que pasa es que la ventana crece.
///
/// Desde aquí se llega también a la columna para `SidebarWidth`.
struct SidebarFoldsInPlace: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Finder() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for case let split as NSSplitView in sequence(first: self as NSView, next: \.superview) {
                (split.delegate as? NSSplitViewController)?.splitViewItems.first?.collapseBehavior = .useConstraints
                // Con el ancho recordado ya puesto.
                if split.isVertical { DispatchQueue.main.async { SidebarWidth.adopt(in: split) } }
            }
        }
    }
}
