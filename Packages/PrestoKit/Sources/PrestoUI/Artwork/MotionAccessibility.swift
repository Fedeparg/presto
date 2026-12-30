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

extension MotionAccessibility {
    /// De dónde sale cada ajuste. En una sola lista, y sustituible en pruebas: SwiftUI no deja
    /// cambiar dos de los tres.
    struct Keys {
        var reducesMotion: KeyPath<EnvironmentValues, Bool> = \.accessibilityReduceMotion
        var autoplaysAnimatedImages: KeyPath<EnvironmentValues, Bool> = \.accessibilityPlayAnimatedImages
        var dimsFlashingLights: KeyPath<EnvironmentValues, Bool> = \.accessibilityDimFlashingLights
    }

    init(_ values: EnvironmentValues, keys: Keys = Keys()) {
        self.init(
            reducesMotion: values[keyPath: keys.reducesMotion], autoplaysAnimatedImages: values[keyPath: keys.autoplaysAnimatedImages],
            dimsFlashingLights: values[keyPath: keys.dimsFlashingLights]
        )
    }
}

extension EnvironmentValues {
    /// Para pruebas de una vista ya montada.
    @Entry var motionAccessibilityOverride: MotionAccessibility?

    /// El único sitio en el que se leen del sistema.
    var motionAccessibility: MotionAccessibility { motionAccessibilityOverride ?? MotionAccessibility(self) }
}
