import AppKit
import SwiftUI

/// Cuándo una lista de canciones pide el foco del teclado al cambiar su selección.
enum ListFocus {
    /// Solo si no lo tiene ya: volver a pedirlo lo suelta y lo recupera, y un clic que llegue entre
    /// medias (el segundo de un doble clic) se puede perder.
    ///
    /// - Parameter request: pone a `true` el `@FocusState` de la lista. Aparte, para poder contarlo.
    static func follow<Selection>(selection: Selection?, isFocused: Bool, request: () -> Void) {
        if selection != nil, !isFocused { request() }
    }
}

/// Le da el teclado a una lista de canciones al elegir una fila.
///
/// También al volver a pulsar la que ya lo estaba, si el teclado se había ido a otro sitio.
///
/// Es una vista aparte, y vacía, porque es la que mira lo elegido: si lo mira el modificador que envuelve la
/// página, cada clic la rehace entera.
struct SelectionFocus: View {
    let page: PageModel
    let isFocused: FocusState<Bool>.Binding

    private struct Touch: Equatable { let row: Int?, count: Int }

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .onChange(of: Touch(row: page.selectedTrack, count: page.touches)) { _, new in
                ListFocus.follow(selection: new.row, isFocused: isFocused.wrappedValue) { isFocused.wrappedValue = true }
            }
    }
}

extension View {
    /// ⌘A en una lista que tiene el teclado. Llega por «Seleccionar todo» del menú Edición y, si ese menú no lo
    /// atiende, por la tecla. SwiftUI no tiene nombre para esa orden: es la de `NSResponder`.
    ///
    /// ⇧⌘A chooses none, as in Music.
    ///
    /// - Parameter action: devuelve `false` si no hay nada que elegir.
    /// - Parameter deselect: `false` if nothing was chosen.
    func onSelectAll(_ action: @escaping () -> Bool, deselect: @escaping () -> Bool) -> some View {
        // With ⇧, the key can arrive in capitals.
        onCommand(#selector(NSResponder.selectAll(_:))) { _ = action() }
            .onKeyPress(keys: ["a", "A"]) { press in
                if TrackKeys.isSelectAll(press.modifiers) { return action() ? .handled : .ignored }
                return TrackKeys.isDeselectAll(press.modifiers) && deselect() ? .handled : .ignored
            }
    }
}
