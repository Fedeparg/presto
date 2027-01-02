import Foundation
import Observation

/// Lo que enseña la pantalla de Ajustes: qué controles hay, cuáles no se pueden tocar y por qué.
///
/// No guarda ningún ajuste: cada uno vive donde lo usa quien hace el trabajo.
@MainActor
@Observable
public final class SettingsModel {
    /// En qué está la cuenta, que decide qué se puede hacer con ella.
    enum Account: Equatable {
        case signedIn(SidebarAccount)
        /// Cerrada dentro de Presto: se puede volver a iniciar desde aquí.
        case signedOut
        /// El Mac no tiene sesión, o aún no se sabe. Aquí no se puede hacer nada.
        case none

        var name: String {
            switch self {
            case .signedIn(let account): account.name.isEmpty ? L10n.account.text : account.name
            case .signedOut: L10n.signedOut.text
            case .none: L10n.noAccount.text
            }
        }

        var footer: String {
            switch self {
            case .signedIn: L10n.accountFooter.text
            case .signedOut: L10n.signedOutFooter.text
            case .none: L10n.noAccountFooter.text
            }
        }
    }

    let animatedArtwork: SwitchSetting
    /// El fundido entre canciones. Solo se enseña si `isAvailable`.
    let crossfade: CrossfadeSetting
    let libraryEditing: SwitchSetting
    /// Dónde buscar conciertos. Sin ello no hay sección.
    let concerts: ConcertLocation?
    /// Whether to look for new versions. Without it there is no section.
    let automaticUpdates: SwitchSetting?
    @ObservationIgnored private let source: any PageSource
    private let session: AccountSession
    private var known: SidebarAccount?
    /// Se está preguntando si de verdad se quiere cerrar la sesión.
    var isConfirmingSignOut = false

    /// - Parameters:
    ///   - source: de donde sale la cuenta, la misma que la de la barra lateral.
    ///   - crossfade: el fundido entre canciones. Sin él no hay sección «Reproducción».
    ///   - libraryEditing: lo que decide si `source` deja editar la biblioteca.
    ///   - session: si la cuenta se usa o no.
    public init(source: any PageSource, animatedArtwork: SwitchSetting? = nil, crossfade: CrossfadeSetting? = nil, libraryEditing: SwitchSetting, concerts: ConcertLocation? = nil, automaticUpdates: SwitchSetting? = nil, session: AccountSession) {
        self.source = source
        self.animatedArtwork = animatedArtwork ?? MotionSettings.shared.animated
        self.crossfade = crossfade ?? CrossfadeSetting(isAvailable: false)
        self.libraryEditing = libraryEditing
        self.concerts = concerts
        self.automaticUpdates = automaticUpdates
        self.session = session
    }

    var account: Account {
        // Olvidar la cuenta lleva un momento: mientras tanto ya no se enseña.
        if session.isSignedOut { return .signedOut }
        return known.map(Account.signedIn) ?? .none
    }

    /// Sigue los cambios de la cuenta mientras la ventana está abierta. Cerrada, no hay nada en marcha.
    func followAccount() async {
        known = source.cachedSidebar().account
        for await account in source.sidebarAccount() { known = account }
    }

    /// Cerrar la sesión borra cosas: siempre se pregunta antes.
    func askToSignOut() {
        // Desde la barra de menús, con la ventana de Ajustes cerrada, aún no se ha mirado.
        if known == nil { known = source.cachedSidebar().account }
        if case .signedIn = account { isConfirmingSignOut = true }
    }

    /// El botón de la confirmación. No mira `isConfirmingSignOut`: el sistema puede haberla cerrado ya.
    func confirmSignOut() {
        isConfirmingSignOut = false
        session.signOut()
    }

    func signIn() { session.signIn() }

    /// Por qué no se puede cambiar un ajuste. `nil` si se puede.
    static func explanation(of lock: SwitchSetting.Lock?) -> String? {
        switch lock {
        case .variable(let name, _): L10n.lockedByVariable.text(name)
        case .unattended: L10n.lockedUnattended.text
        case nil: nil
        }
    }
}
