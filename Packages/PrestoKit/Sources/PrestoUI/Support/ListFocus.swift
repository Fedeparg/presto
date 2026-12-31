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
/// Es una vista aparte, y vacía, porque es la que mira lo elegido: si lo mira el modificador que envuelve la
/// página, cada clic la rehace entera.
struct SelectionFocus: View {
    let page: PageModel
    let isFocused: FocusState<Bool>.Binding

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .onChange(of: page.selectedTrack) { _, new in
                ListFocus.follow(selection: new, isFocused: isFocused.wrappedValue) { isFocused.wrappedValue = true }
            }
    }
}
