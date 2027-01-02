import SwiftUI

/// Controles en la barra de título de la ventana: a la derecha de los semáforos y en la otra punta. Están
/// mientras esté esta vista.
///
/// Son accesorios de la barra de título, del sistema. Puestos en el contenido, debajo de ella, se verían igual,
/// pero los clics los recibe la barra. Y como elementos de la barra de herramientas no llegan al lado de los
/// semáforos: ahí empieza donde acaba la barra lateral, aunque la letra la tape.
struct TitlebarControls<Leading: View, Trailing: View>: NSViewRepresentable {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    func makeNSView(context: Context) -> TitlebarHolder { TitlebarHolder() }

    func updateNSView(_ view: TitlebarHolder, context: Context) {
        view.show([(AnyView(leading), .leading), (AnyView(trailing), .trailing)])
    }

    static func dismantleNSView(_ view: TitlebarHolder, coordinator: ()) { view.remove() }
}

final class TitlebarHolder: NSView {
    /// Dónde los pone el sistema: el primero detrás de los semáforos, y centrados en el alto de la barra.
    static let leadingInset: CGFloat = 88
    static let height: CGFloat = 52

    private var accessories: [NSTitlebarAccessoryViewController] = []

    func show(_ controls: [(view: AnyView, edge: NSLayoutConstraint.Attribute)]) {
        if accessories.isEmpty {
            accessories = controls.map { control in
                let accessory = NSTitlebarAccessoryViewController()
                accessory.layoutAttribute = control.edge
                let host = NSHostingView(rootView: control.view)
                // La letra a pantalla completa es siempre oscura, y la ventana puede no serlo.
                host.appearance = NSAppearance(named: .darkAqua)
                accessory.view = host
                return accessory
            }
            add()
        } else {
            for (accessory, control) in zip(accessories, controls) { (accessory.view as? NSHostingView<AnyView>)?.rootView = control.view }
        }
    }

    override func viewDidMoveToWindow() { add() }

    private func add() {
        // Sin barra de título no hay dónde ponerlos.
        guard let window, window.styleMask.contains(.titled) else { return }
        for accessory in accessories where accessory.parent == nil {
            accessory.view.setFrameSize(accessory.view.fittingSize)
            window.addTitlebarAccessoryViewController(accessory)
        }
    }

    func remove() {
        for accessory in accessories { accessory.leave() }
        accessories = []
    }
}

extension NSTitlebarAccessoryViewController {
    /// Leaves the title bar on the next turn of the main loop, out of sight until then.
    ///
    /// Removing it lays the whole window out at once. From `dismantleNSView` that happens while SwiftUI is still taking the page
    /// apart, and the system closes the app: signing out could do it.
    func leave() {
        view.isHidden = true
        DispatchQueue.main.async { self.removeFromParent() }
    }
}
