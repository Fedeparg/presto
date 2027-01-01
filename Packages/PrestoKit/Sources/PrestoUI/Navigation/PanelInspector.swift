import SwiftUI

/// Lleva la cuenta de lo que se le ha pedido a la columna lateral y de lo que ella contesta.
///
/// `inspector` escribe en su `Binding` al acabar cada animación, no solo cuando el usuario cierra la
/// columna. Si entretanto se ha vuelto a pulsar el botón, esa respuesta es de la animación anterior:
/// tomarla por una orden cierra un panel recién abierto, o deja abierta la columna de uno cerrado.
///
/// Y a veces contesta que está abierta cuando la acaba de recoger: con varias animaciones a medias, su cuenta y
/// la columna no acaban igual. Por eso se mira además dónde está.
struct PanelPresentation: Equatable {
    enum Report: Equatable {
        case nothing
        /// Nadie había pedido nada: la ha cerrado el usuario arrastrando su borde.
        case closedByUser
        /// Respuesta atrasada: hay que volver a pedir lo que toca.
        case outdated
        /// Dice que está abierta y no se ve. Puede faltarle colocarse: hay que mirarlo otra vez y llamar a `check`.
        case doubtful
    }

    /// Lo que se le dice al sistema.
    private(set) var isPresented = false
    private var wanted = false
    /// Se ha pedido un cambio y la columna aún no ha dicho que haya llegado.
    private var isWaiting = false
    private var isDoubtful = false
    /// Ya se ha vuelto a abrir por no verse. Una vez por cada orden: si no cabe, insistir no acabaría nunca.
    private var hasReopened = false
    /// Se le ha dicho que se cierre para volver a abrirla, y aún no ha contestado.
    private var isReopening = false

    mutating func want(_ isVisible: Bool) {
        guard isVisible != wanted else { return }
        (wanted, isPresented, isWaiting) = (isVisible, isVisible, true)
        (isDoubtful, hasReopened, isReopening) = (false, false, false)
    }

    /// - Parameter isOffWindow: la columna está ahora mismo recogida, fuera de la ventana.
    mutating func report(_ isVisible: Bool, isOffWindow: Bool = false) -> Report {
        (isPresented, isReopening) = (isVisible, false)
        isDoubtful = isVisible && wanted && isOffWindow && !hasReopened
        if isDoubtful {
            isWaiting = true
            return .doubtful
        }
        if isVisible == wanted {
            isWaiting = false
            return .nothing
        }
        if isWaiting || isVisible { return .outdated }
        wanted = false
        return .closedByUser
    }

    /// Después de una respuesta dudosa, con todo ya colocado. Si desde entonces ha pasado algo, no hace nada.
    mutating func check(isOffWindow: Bool) {
        guard isDoubtful else { return }
        isDoubtful = false
        if isOffWindow {
            // Decirle que está abierta no sería un cambio: primero cerrada y, cuando conteste, `insist` la abre. Las
            // dos cosas seguidas son lo que la deja mal.
            (isPresented, isReopening, hasReopened) = (false, true, true)
        } else {
            isWaiting = false
        }
    }

    /// Tras una respuesta atrasada.
    mutating func insist() {
        if !isReopening { isPresented = wanted }
    }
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
    @State private var column = Column()
    @State private var lookingAgain: Task<Void, Never>?

    /// Dónde empieza la columna en la ventana. En una clase para que moverse no vuelva a evaluar nada.
    private final class Column { var minX: CGFloat? }

    private var isOffWindow: Bool { column.minX.map { $0 >= root.windowWidth } ?? false }

    func body(content: Content) -> some View {
        content
            .inspector(isPresented: Binding { presentation.isPresented } set: { report($0) }) {
                panel.onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { [column] in column.minX = $0 }
            }
            .onChange(of: root.isPanelVisible, initial: true) { atOnce { presentation.want(root.isPanelVisible) } }
            // Tras una respuesta atrasada. Aquí el sistema ya ha pintado con su valor, así que
            // el nuevo es un cambio; puesto a la vez que el suyo, no se enteraría.
            .onChange(of: presentation) { atOnce { presentation.insist() } }
    }

    /// El movimiento lo pone `PanelMotion`: animado por el sistema, recolocaba la página en cada fotograma.
    private func atOnce(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    private func report(_ isVisible: Bool) {
        switch presentation.report(isVisible, isOffWindow: isOffWindow) {
        case .closedByUser: root.closePanel()
        case .doubtful:
            lookingAgain?.cancel()
            lookingAgain = Task {
                try? await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled { presentation.check(isOffWindow: isOffWindow) }
            }
        case .nothing, .outdated: break
        }
        // Fuera de la respuesta del sistema: dentro, la cápsula se puede repintar antes de que el cambio esté hecho, y
        // se quedaba donde estaba, encima de la barra lateral recién vuelta.
        if !isVisible { Task { if !root.isPanelVisible { root.panelColumnClosed() } } }
    }
}
