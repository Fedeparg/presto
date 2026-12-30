import SwiftUI

/// Las animaciones de la interfaz, todas con muelles del sistema. Acompañan a un cambio que ya se
/// ha hecho: nada espera a que terminen.
@MainActor
enum Motion {
    /// Algo que deja su sitio a otra cosa: el esqueleto, la letra a pantalla completa. Tarda alrededor
    /// de medio segundo en asentarse. Las páginas no la usan: cambian de golpe.
    static var replace: Animation? { animation(.smooth(duration: 0.25)) }
    /// El fundido de lo anterior. La animación va en la transición y no en la vista que la contiene:
    /// así lo de dentro nace ya en su sitio.
    static var fade: AnyTransition { .opacity.animation(replace) }
    /// Algo que aparece o se va: flechas, avisos.
    static var appear: Animation? { animation(.snappy) }
    /// Desplazamiento que no ha hecho el usuario. Con «Reducir movimiento» se salta al sitio.
    static func scroll(reduceMotion: Bool) -> Animation? { reduceMotion ? nil : animation(.smooth) }

    /// Algo que se mueve de sitio porque ha cambiado lo de alrededor. Con «Reducir movimiento» se salta.
    static func shift(reduceMotion: Bool) -> Animation? { reduceMotion ? nil : replace }

    /// Por dónde entra un aviso. Con «Reducir movimiento», por ninguna parte.
    nonisolated static func noticeEdge(_ edge: Edge = .top, reduceMotion: Bool) -> Edge? { reduceMotion ? nil : edge }

    private static func animation(_ animation: Animation) -> Animation? {
        UIAutomation.disablesAnimations ? nil : animation
    }
}

extension AnyTransition {
    /// Entra desde un borde. Con «Reducir movimiento», solo un fundido.
    static func notice(from edge: Edge = .top, reduceMotion: Bool) -> AnyTransition {
        guard let edge = Motion.noticeEdge(edge, reduceMotion: reduceMotion) else { return .opacity }
        return .move(edge: edge).combined(with: .opacity)
    }
}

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
