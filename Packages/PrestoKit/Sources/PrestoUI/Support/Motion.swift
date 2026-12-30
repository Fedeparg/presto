import SwiftUI

/// Las animaciones de la interfaz, todas con muelles del sistema. Acompañan a un cambio que ya se
/// ha hecho: nada espera a que terminen.
@MainActor
enum Motion {
    /// Algo que ocupa el sitio de otra cosa: páginas, contenido por esqueleto, letra a pantalla completa.
    static var replace: Animation? { animation(.smooth(duration: 0.25)) }
    /// El fundido de lo anterior. La animación va en la transición y no en la vista que la contiene:
    /// así lo de dentro nace ya en su sitio. Si no, una página que recupera su scroll iría hasta él
    /// animada, y se guardaría una posición a medio camino.
    static var fade: AnyTransition { .opacity.animation(replace) }
    /// Algo que aparece o se va: flechas, avisos.
    static var appear: Animation? { animation(.snappy) }
    /// Desplazamiento que no ha hecho el usuario. Con «Reducir movimiento» se salta al sitio.
    static func scroll(reduceMotion: Bool) -> Animation? { reduceMotion ? nil : animation(.smooth) }

    private static func animation(_ animation: Animation) -> Animation? {
        UIAutomation.disablesAnimations ? nil : animation
    }
}

extension AnyTransition {
    /// Entra desde arriba. Con «Reducir movimiento», solo un fundido.
    static func notice(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)
    }
}
