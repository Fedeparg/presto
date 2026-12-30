import Foundation
import ObjectiveC

/// Fundido entre canciones, con una función interna del reproductor del sistema.
///
/// `ApplicationMusicPlayer.transition` está marcada como no disponible en macOS, pero el objeto que
/// MusicKit usa por debajo tiene `setApplicationMusicPlayerTransitionType:withDuration:`, que no está
/// en las cabeceras públicas. Si Apple la quita o le cambia los parámetros, `isAvailable` pasa a ser
/// `false`, el ajuste desaparece y las canciones pasan sin fundido, como siempre.
///
/// Tiene que ser ESE objeto. `MPMusicPlayerController.applicationQueuePlayer` (el de
/// `RelativeVolumeControl`) es otra instancia con otra conexión: lo que se le pide allí no llega a
/// la cola de MusicKit (probado el 30-12-2026, ver `docs/fases/fase-8-fundido.md`).
@MainActor
final class CrossfadeControl {
    static let playerClassName = "MusicKit_SoftLinking_MPMusicPlayerController"
    /// Lo que admite el servicio. Fuera de aquí ignora la petición.
    nonisolated static let range: ClosedRange<Double> = 1...12

    private static let shared = Selector(("applicationMusicPlayer"))
    private static let setter = Selector(("setApplicationMusicPlayerTransitionType:withDuration:"))
    /// Lo que devuelve y recibe la función: nada; el objeto, el selector, un entero y un `Double`.
    private static let signature = "v@:qd"

    private let type: NSObject.Type?
    /// El reproductor, desde la primera vez que se le pide algo.
    private var target: NSObject?

    init(className: String = playerClassName) { type = Self.playerType(className) }

    var isAvailable: Bool { type != nil }

    /// Se puede preguntar antes de que haya motor: solo mira si la función existe. No crea el
    /// reproductor, que arrancaría el servicio de audio del sistema, ni le manda ningún mensaje a
    /// la clase (medido: 30 µs la primera vez y ninguna biblioteca cargada de más).
    static func isAvailable(className: String = playerClassName) -> Bool { playerType(className) != nil }

    private static func playerType(_ name: String) -> NSObject.Type? {
        guard let type = NSClassFromString(name) as? NSObject.Type, class_getClassMethod(type, shared) != nil,
              let method = class_getInstanceMethod(type, setter), let encoding = method_getTypeEncoding(method),
              // Con otros parámetros, llamarla sería leer lo que no es.
              String(cString: encoding).filter({ !$0.isNumber }) == signature
        else { return nil }
        return type
    }

    /// Lo que se le puede pedir al servicio: `nil` es sin fundido (también cero, negativo o sin
    /// sentido); lo demás, de 1 a 12 segundos.
    nonisolated static func normalized(_ seconds: Double?) -> Double? {
        guard let seconds, seconds > 0 else { return nil }
        return min(max(seconds, range.lowerBound), range.upperBound)
    }

    /// Segundos de solapamiento entre una canción y la siguiente; `nil`, sin fundido. Hay que
    /// pedirlo antes de asignar la cola. Devuelve `false` si no se ha podido pedir.
    @discardableResult
    func set(_ seconds: Double?) -> Bool {
        guard let player = player() else { return false }
        let duration = Self.normalized(seconds) ?? 0
        typealias Function = @convention(c) (NSObject, Selector, Int, Double) -> Void
        // Tipo 1, fundido; tipo 0, ninguno.
        unsafeBitCast(player.method(for: Self.setter), to: Function.self)(player, Self.setter, duration > 0 ? 1 : 0, duration)
        return true
    }

    private func player() -> NSObject? {
        if let target { return target }
        guard let type, let player = type.perform(Self.shared)?.takeUnretainedValue() as? NSObject, player.responds(to: Self.setter) else { return nil }
        target = player
        return player
    }
}
