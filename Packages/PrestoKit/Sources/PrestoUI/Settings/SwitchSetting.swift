import Foundation
import Observation

/// Un ajuste de encendido y apagado que se guarda y que se puede cambiar con la app abierta.
///
/// Es el único sitio donde vive: lo lee quien hace el trabajo y lo cambia la pantalla de Ajustes.
/// Algunos los puede fijar quien abre la app (una variable de entorno, un modo automático); entonces
/// manda eso, no se guarda nada y la pantalla lo enseña desactivado, diciendo por qué.
@MainActor
@Observable
public final class SwitchSetting {
    /// Por qué no se puede cambiar en esta ejecución.
    public enum Lock: Hashable, Sendable {
        /// Lo dice una variable de entorno.
        case variable(String, isOn: Bool)
        /// La app se maneja sola (capturas, mediciones, pruebas). Siempre apagado.
        case unattended

        var isOn: Bool { if case .variable(_, let isOn) = self { isOn } else { false } }
    }

    @ObservationIgnored public let key: String
    @ObservationIgnored public let lock: Lock?
    @ObservationIgnored private let defaults: UserDefaults
    /// Lo elegido por el usuario. Encendido mientras no diga otra cosa.
    private var choice: Bool
    /// Después de cada cambio, ya guardado.
    @ObservationIgnored public var onChange: ((Bool) -> Void)?

    public init(key: String, lock: Lock? = nil, defaults: UserDefaults = .standard) {
        self.key = key
        self.lock = lock
        self.defaults = defaults
        // `as? Bool` daría por encendido lo que no entiende, y `defaults write … NO` guarda un texto. `bool(forKey:)`
        // sí lo lee, y lo que no sea ni sí ni no lo da por apagado.
        choice = defaults.object(forKey: key) == nil || defaults.bool(forKey: key)
    }

    public var isOn: Bool {
        get { lock?.isOn ?? choice }
        set {
            guard lock == nil, newValue != choice else { return }
            choice = newValue
            defaults.set(newValue, forKey: key)
            onChange?(newValue)
        }
    }

    public static let animatedArtworkKey = "artwork.animated"
    public static let libraryEditingKey = "library.editing"
}
