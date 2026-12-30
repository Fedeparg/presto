import SwiftUI

extension View {
    /// Cambio de un símbolo por otro (reproducir y pausa, estrella vacía y llena) con el efecto del
    /// sistema. Con «Reducir movimiento», un fundido.
    func symbolReplaceTransition() -> some View { modifier(SymbolReplaceTransition()) }
}

private struct SymbolReplaceTransition: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
    }
}
