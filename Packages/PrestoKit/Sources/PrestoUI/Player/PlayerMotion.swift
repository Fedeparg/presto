import SwiftUI

/// Animaciones del reproductor y sus paneles. Son las del sistema; aquí solo se decide cuál toca.
///
/// Acompañan al cambio, que empieza en el mismo fotograma que el clic, y se pueden interrumpir. Cambiar de canción no es
/// una de ellas: va de golpe, como en Música (`docs/fases/fase-10-hilo-principal.md`).
/// Con «Reducir movimiento» nada se desplaza ni cambia de tamaño: solo se funde.
@MainActor
enum PlayerMotion {
    /// La cola que aparece o se va, y los botones de la cápsula que lo dicen.
    static var panel: Animation? { system(.smooth) }
    /// Algo que se aparta, se añade o se quita en la barra y en la cola.
    static var control: Animation? { system(.snappy) }
    /// El deslizador de volumen que se abre.
    static var volume: Animation? { system(.snappy(duration: 0.3)) }

    private static func system(_ animation: Animation) -> Animation? { UIAutomation.disablesAnimations ? nil : animation }

    /// Para lo que se desplaza o cambia de tamaño, que con «Reducir movimiento» no se anima.
    static func moving(_ animation: Animation?, reduceMotion: Bool) -> Animation? { reduceMotion ? nil : animation }

    /// El deslizador de volumen: sale del altavoz. Con «Reducir movimiento» se abre sin animar.
    static var volumeTransition: AnyTransition { .scale(scale: 0, anchor: .trailing).combined(with: .opacity) }
}
