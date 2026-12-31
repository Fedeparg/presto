import Foundation

/// Si el reproductor del sistema tiene ya apuntada la posición, para no preguntársela.
///
/// MediaPlayer guarda la última que le ha dado el servicio de audio y la extrapola con el reloj: leerla así cuesta
/// microsegundos. Cada orden (sonar, pausar, saltar) la borra, y hasta que el servicio manda otra, leer la posición
/// es preguntarla y esperar la respuesta con el hilo parado. El servicio la manda solo, y tarda lo mismo.
///
/// `serverTimeSnapshot` no está en las cabeceras públicas. Si Apple la quita, `isKnown` es siempre `true`: todo
/// funciona igual, pero la ventana puede pararse un momento tras cada orden (medido: hasta 81 ms).
@MainActor
final class SavedPosition {
    private static let shared = Selector(("applicationMusicPlayer"))
    private static let getter = Selector(("serverTimeSnapshot"))
    private let player: NSObject?

    /// Hay que crearlo después que `ApplicationMusicPlayer.shared`, que es quien arranca el servicio.
    init(className: String = CrossfadeControl.playerClassName, variable: String = "_underlyingPlayerController") {
        guard let type = NSClassFromString(className) as? NSObject.Type, type.responds(to: Self.shared), class_getInstanceVariable(type, variable) != nil,
              let wrapper = type.perform(Self.shared)?.takeUnretainedValue() as? NSObject,
              let player = wrapper.value(forKey: variable) as? NSObject, player.responds(to: Self.getter)
        else {
            self.player = nil
            return
        }
        self.player = player
    }

    var isAvailable: Bool { player != nil }
    var isKnown: Bool { player.map { $0.perform(Self.getter) != nil } ?? true }
}
