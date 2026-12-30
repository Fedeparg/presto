import Foundation

/// Qué hacer con el vídeo de una carátula.
enum MotionPlan: Hashable, Sendable {
    /// Que se vea y se mueva.
    case play
    /// Pararlo ya y, si en ese tiempo no vuelve a hacer falta, soltar el reproductor.
    case pause(releaseAfter: Duration)
    /// Dejarlo moverse un rato más y soltarlo.
    case linger(Duration)
    /// Soltarlo ya, o no llegar a crearlo.
    case off
}

/// Todo lo que decide si una carátula se mueve.
struct MotionConditions: Hashable, Sendable {
    var hasVideo = true
    /// Interruptor general.
    var isEnabled = true
    /// Ajuste de accesibilidad «Reducir movimiento».
    var reducesMotion = false
    /// Ajuste de accesibilidad «Reproducir automáticamente las imágenes animadas».
    var autoplaysAnimatedImages = true
    var isLowPower = false
    /// El sistema ha avisado hace poco de que falta memoria.
    var isMemoryShort = false
    var isOnScreen = true
    var isWindowVisible = true
    var isAppActive = true

    /// Lo justo para que un desplazamiento corto o una ventana que pasa por delante no obliguen a
    /// descargar otra vez el vídeo.
    static let hiddenGrace = Duration.seconds(2)
    /// Mirar Presto un momento mientras se escribe en otra app no la congela.
    static let inactiveGrace = Duration.seconds(10)

    var plan: MotionPlan {
        guard hasVideo, isEnabled, !reducesMotion, autoplaysAnimatedImages, !isLowPower, !isMemoryShort else { return .off }
        guard isOnScreen, isWindowVisible else { return .pause(releaseAfter: Self.hiddenGrace) }
        return isAppActive ? .play : .linger(Self.inactiveGrace)
    }
}
