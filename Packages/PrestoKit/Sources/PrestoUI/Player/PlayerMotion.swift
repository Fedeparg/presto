import SwiftUI

/// Animaciones del reproductor y sus paneles. Son las del sistema; aquí solo se decide cuál toca.
///
/// Acompañan al cambio, que empieza en el mismo fotograma que el clic, y se pueden interrumpir.
/// Con «Reducir movimiento» nada se desplaza ni cambia de tamaño: solo se funde.
@MainActor
enum PlayerMotion {
    /// La cola que aparece o se va, y la cápsula que se aparta para dejarle sitio.
    static var panel: Animation? { system(.smooth) }
    /// Otra canción en la cápsula.
    static var song: Animation? { system(.smooth) }
    /// Un botón que cambia de estado, o el deslizador de volumen que se abre.
    static var control: Animation? { system(.snappy) }

    private static func system(_ animation: Animation) -> Animation? { UIAutomation.disablesAnimations ? nil : animation }

    /// El deslizador de volumen: sale del altavoz.
    static func volumeTransition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .scale(scale: 0, anchor: .trailing).combined(with: .opacity)
    }

    /// Título y artista.
    static func songTransition(reduceMotion: Bool) -> AnyTransition { reduceMotion ? .opacity : AnyTransition(.blurReplace) }
}
