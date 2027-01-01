import Foundation

/// Si el reproductor del sistema tiene ya apuntada la posición, para no preguntársela.
///
/// MediaPlayer guarda la última que le ha dado el servicio de audio y la extrapola con el reloj: leerla así cuesta
/// microsegundos. Cada orden (sonar, pausar, saltar) la borra, y hasta que el servicio manda otra, leer la posición
/// es preguntarla y esperar la respuesta con el hilo parado. El servicio la manda solo, y tarda lo mismo.
///
/// `serverTimeSnapshot` no está en las cabeceras públicas. Si Apple la quita o la cambia, `isKnown` es siempre `true`: todo
/// funciona igual, pero la ventana puede pararse un momento tras cada orden (medido: hasta 81 ms).
@MainActor
final class SavedPosition {
    private static let shared = Selector(("applicationMusicPlayer"))
    private static let getter = Selector(("serverTimeSnapshot"))
    private let player: NSObject?

    /// Hay que crearlo después que `ApplicationMusicPlayer.shared`, que es quien arranca el servicio.
    init(className: String = CrossfadeControl.playerClassName, variable: String = "_underlyingPlayerController") {
        guard let type = NSClassFromString(className) as? NSObject.Type, let wrapper = SystemFunction.object(from: type, Self.shared),
              let player = SystemFunction.object(in: wrapper, variable: variable), SystemFunction.has(player, Self.getter, SystemFunction.getter)
        else {
            self.player = nil
            return
        }
        self.player = player
    }

    var isAvailable: Bool { player != nil }
    var isKnown: Bool { player == nil || value != nil }
    /// La que tiene guardada. El servicio manda un objeto nuevo cada vez: si es el mismo, no ha llegado otra.
    var value: AnyObject? { player?.perform(Self.getter)?.takeUnretainedValue() }
}
