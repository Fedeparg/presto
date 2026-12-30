import Foundation

/// Volumen propio de la app, de 0 a 1, sin tocar el del sistema.
///
/// `ApplicationMusicPlayer` no tiene volumen en macOS. El reproductor que hay debajo sí
/// responde a `setRelativeVolume:`, que no está en las cabeceras públicas. Si Apple lo quita,
/// `isAvailable` pasa a ser `false` y todo lo demás sigue funcionando al volumen del sistema.
@MainActor
final class RelativeVolumeControl {
    private let target: NSObject?

    init(className: String = "MPMusicPlayerController") {
        let shared = Selector(("applicationQueuePlayer"))
        guard let type = NSClassFromString(className) as? NSObject.Type, type.responds(to: shared),
              let player = type.perform(shared)?.takeUnretainedValue() as? NSObject,
              player.responds(to: Selector(("setRelativeVolume:")))
        else {
            target = nil
            return
        }
        target = player
    }

    var isAvailable: Bool { target != nil }

    func set(_ volume: Double) {
        target?.setValue(NSNumber(value: Float(min(max(volume, 0), 1))), forKey: "relativeVolume")
    }
}
