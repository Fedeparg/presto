import Foundation
import Observation

/// Si el usuario ha cerrado la sesión dentro de Presto.
///
/// La sesión de Apple Music es del Mac y Presto no puede cerrarla. Lo que sí decide es si la usa:
/// cerrada aquí, deja de pedirle el token al sistema, también al volver a abrir la app, hasta que se
/// inicie otra vez.
@MainActor
@Observable
public final class AccountSession {
    public nonisolated static let key = "account.signedOut"

    public private(set) var isSignedOut: Bool
    @ObservationIgnored private let defaults: UserDefaults
    /// Después de cada cambio, ya guardado: el momento de olvidar la cuenta o de volver a pedirla.
    @ObservationIgnored public var onChange: ((_ isSignedOut: Bool) -> Void)?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isSignedOut = defaults.bool(forKey: Self.key)
    }

    public func signOut() { set(true) }
    public func signIn() { set(false) }

    private func set(_ value: Bool) {
        guard value != isSignedOut else { return }
        isSignedOut = value
        defaults.set(value, forKey: Self.key)
        onChange?(value)
    }
}
