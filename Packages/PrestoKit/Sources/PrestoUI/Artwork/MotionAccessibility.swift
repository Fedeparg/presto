import SwiftUI

/// Los ajustes de accesibilidad del sistema que deciden si algo puede moverse solo.
struct MotionAccessibility: Hashable, Sendable {
    /// «Reducir movimiento».
    var reducesMotion = false
    /// «Reproducir automáticamente las imágenes animadas». macOS no tiene un ajuste aparte para vídeo.
    var autoplaysAnimatedImages = true
    /// «Atenuar luces intermitentes». No se sabe si un vídeo tiene destellos.
    var dimsFlashingLights = false

    var allowsMotion: Bool { !reducesMotion && autoplaysAnimatedImages && !dimsFlashingLights }
}

extension EnvironmentValues {
    /// Para pruebas: SwiftUI no deja cambiar dos de los tres ajustes.
    @Entry var motionAccessibilityOverride: MotionAccessibility?

    /// El único sitio en el que se leen del sistema.
    var motionAccessibility: MotionAccessibility {
        motionAccessibilityOverride ?? MotionAccessibility(
            reducesMotion: accessibilityReduceMotion, autoplaysAnimatedImages: accessibilityPlayAnimatedImages, dimsFlashingLights: accessibilityDimFlashingLights
        )
    }
}
