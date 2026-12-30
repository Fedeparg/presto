import Foundation

/// Qué hacer con el vídeo de una carátula.
enum MotionPlan: Hashable, Sendable {
    /// Que se vea y se mueva.
    case play
    /// No se ve: pararlo ya y, si en ese tiempo no vuelve a hacer falta, soltar el reproductor.
    case pause(releaseAfter: Duration)
    /// Se ve, pero con otra app delante: frenarlo poco a poco y, si sigue así, soltarlo.
    case brake(releaseAfter: Duration)
    /// Que se funda con la carátula fija y se suelte, o no llegar a crearlo.
    case off
}

/// Todo lo que decide si una carátula se mueve.
struct MotionConditions: Hashable, Sendable {
    var hasVideo = true
    /// Interruptor general.
    var isEnabled = true
    var accessibility = MotionAccessibility()
    var isLowPower = false
    /// El sistema ha avisado hace poco de que falta memoria.
    var isMemoryShort = false
    var isOnScreen = true
    var isWindowVisible = true
    var isAppActive = true

    /// Lo justo para que un desplazamiento corto o una ventana que pasa por delante no obliguen a
    /// cargar otra vez el vídeo.
    static let hiddenGrace = Duration.seconds(2)
    /// Desde que termina de frenar. Ir a otra app y volver enseguida no lo descarga.
    static let inactiveGrace = Duration.seconds(5)

    var plan: MotionPlan {
        guard hasVideo, isEnabled, accessibility.allowsMotion, !isLowPower, !isMemoryShort else { return .off }
        guard isOnScreen, isWindowVisible else { return .pause(releaseAfter: Self.hiddenGrace) }
        return isAppActive ? .play : .brake(releaseAfter: Self.inactiveGrace)
    }
}
