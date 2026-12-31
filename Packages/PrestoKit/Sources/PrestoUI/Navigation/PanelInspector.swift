import SwiftUI

/// Lleva la cuenta de lo que se le ha pedido a la columna lateral y de lo que ella contesta.
///
/// `inspector` escribe en su `Binding` al acabar cada animación, no solo cuando el usuario cierra la
/// columna. Si entretanto se ha vuelto a pulsar el botón, esa respuesta es de la animación anterior:
/// tomarla por una orden cierra un panel recién abierto, o deja abierta la columna de uno cerrado.
struct PanelPresentation: Equatable {
    enum Report: Equatable {
        case nothing
        /// Nadie había pedido nada: la ha cerrado el usuario arrastrando su borde.
        case closedByUser
        /// Respuesta atrasada: hay que volver a pedir lo que toca.
        case outdated
    }

    /// Lo que se le dice al sistema.
    private(set) var isPresented = false
    private var wanted = false
    /// Se ha pedido un cambio y la columna aún no ha dicho que haya llegado.
    private var isWaiting = false

    mutating func want(_ isVisible: Bool) {
        guard isVisible != wanted else { return }
        (wanted, isPresented, isWaiting) = (isVisible, isVisible, true)
    }

    mutating func report(_ isVisible: Bool) -> Report {
        isPresented = isVisible
        if isVisible == wanted {
            isWaiting = false
            return .nothing
        }
        if isWaiting || isVisible { return .outdated }
        wanted = false
        return .closedByUser
    }

    /// Tras una respuesta atrasada.
    mutating func insist() { isPresented = wanted }
}

extension View {
    /// La columna lateral del sistema con la cola o la letra, según diga `root`.
    func panelInspector(root: RootModel, @ViewBuilder content: () -> some View) -> some View {
        modifier(PanelInspector(root: root, panel: content()))
    }
}

private struct PanelInspector<Panel: View>: ViewModifier {
    let root: RootModel
    let panel: Panel

    @State private var presentation = PanelPresentation()

    func body(content: Content) -> some View {
        content
            .inspector(isPresented: Binding { presentation.isPresented } set: { report($0) }) { panel }
            .onChange(of: root.isPanelVisible, initial: true) { presentation.want(root.isPanelVisible) }
            // Tras una respuesta atrasada. Aquí el sistema ya ha pintado con su valor, así que
            // el nuevo es un cambio; puesto a la vez que el suyo, no se enteraría.
            .onChange(of: presentation) { presentation.insist() }
    }

    private func report(_ isVisible: Bool) {
        if presentation.report(isVisible) == .closedByUser { root.closePanel() }
        // Fuera de la respuesta del sistema: dentro, la cápsula se puede repintar antes de que el cambio esté hecho, y
        // se quedaba donde estaba, encima de la barra lateral recién vuelta.
        if !isVisible { Task { if !root.isPanelVisible { root.panelColumnClosed() } } }
    }
}
