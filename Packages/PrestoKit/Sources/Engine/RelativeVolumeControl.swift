import Foundation

/// Volumen propio de la app, de 0 a 1, sin tocar el del sistema.
///
/// `ApplicationMusicPlayer` no tiene volumen en macOS. El reproductor que hay debajo sí
/// responde a `setRelativeVolume:`, que no está en las cabeceras públicas. Si Apple lo quita o lo
/// cambia, `isAvailable` pasa a ser `false` y todo lo demás sigue funcionando al volumen del sistema.
@MainActor
final class RelativeVolumeControl {
    private static let shared = Selector(("applicationQueuePlayer"))
    private static let setter = Selector(("setRelativeVolume:"))
    /// No devuelve nada; recibe el objeto, el selector y un `Float`.
    private static let signature = "v@:f"
    private let target: NSObject?

    init(className: String = "MPMusicPlayerController") {
        guard let type = NSClassFromString(className) as? NSObject.Type, let player = SystemFunction.object(from: type, Self.shared),
              SystemFunction.has(player, Self.setter, Self.signature)
        else {
            target = nil
            return
        }
        target = player
    }

    var isAvailable: Bool { target != nil }

    func set(_ volume: Double) {
        guard let target else { return }
        typealias Function = @convention(c) (NSObject, Selector, Float) -> Void
        unsafeBitCast(target.method(for: Self.setter), to: Function.self)(target, Self.setter, Float(min(max(volume, 0), 1)))
    }
}
