import Foundation
import Observation

/// El ajuste «Fundido entre canciones»: si se quiere y cuántos segundos dura.
///
/// Es el único sitio donde vive: lo cambia la pantalla de Ajustes y lo lee quien hace sonar la música.
/// Nace apagado. Depende de una función interna del reproductor del sistema: si no existe,
/// `isAvailable` es `false`, la pantalla no lo enseña y nunca se pide nada.
@MainActor
@Observable
public final class CrossfadeSetting {
    public static let enabledKey = "playback.crossfade"
    public static let secondsKey = "playback.crossfade.seconds"
    /// Lo que admite el reproductor del sistema, en segundos enteros.
    public nonisolated static let range: ClosedRange<Double> = 1...12
    /// La que trae Música.
    public nonisolated static let standardSeconds = 6.0

    /// El reproductor del sistema tiene la función.
    @ObservationIgnored public let isAvailable: Bool
    @ObservationIgnored private let defaults: UserDefaults
    private var choice: Bool
    private var length: Double
    /// Después de cada cambio que se oiría, ya guardado: los segundos que hay que pedir, o `nil` si no hay fundido.
    @ObservationIgnored public var onChange: ((Double?) -> Void)?

    public init(isAvailable: Bool, defaults: UserDefaults = .standard) {
        self.isAvailable = isAvailable
        self.defaults = defaults
        choice = defaults.object(forKey: Self.enabledKey) as? Bool ?? false
        length = Self.normalized(defaults.object(forKey: Self.secondsKey) as? Double ?? Self.standardSeconds)
    }

    /// Apagado mientras el usuario no diga otra cosa.
    public var isOn: Bool {
        get { choice }
        set {
            guard newValue != choice else { return }
            choice = newValue
            defaults.set(newValue, forKey: Self.enabledKey)
            if isAvailable { onChange?(requested) }
        }
    }

    /// Lo que dura, de 1 a 12 segundos enteros. Se puede elegir con el fundido apagado: vale para cuando se encienda.
    public var seconds: Double {
        get { length }
        set {
            let value = Self.normalized(newValue)
            guard value != length else { return }
            length = value
            defaults.set(value, forKey: Self.secondsKey)
            if isAvailable, choice { onChange?(requested) }
        }
    }

    /// Lo que hay que pedirle al reproductor: `nil`, sin fundido.
    public var requested: Double? { isAvailable && choice ? length : nil }

    nonisolated static func normalized(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return standardSeconds }
        return min(max(seconds.rounded(), range.lowerBound), range.upperBound)
    }

    /// «6 segundos», en el idioma de la interfaz. Es lo que se ve junto al deslizador y lo que dice VoiceOver.
    nonisolated static func text(seconds: Double) -> String {
        Duration.seconds(Int(normalized(seconds))).formatted(.units(allowed: [.seconds], width: .wide).locale(L10n.locale))
    }
}
