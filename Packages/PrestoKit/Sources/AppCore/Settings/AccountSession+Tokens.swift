import Engine
import Foundation
import MusicAPI
import PrestoUI

/// Con la sesión cerrada en Presto, contesta lo mismo que el sistema cuando no hay ninguna. Va por debajo
/// de `WatchedUserTokens`, así que se olvida la cuenta por el camino de siempre (`LibraryService`).
struct SessionUserTokens: UserTokenProviding {
    let base: any UserTokenProviding
    var isSignedOut: @Sendable () -> Bool = { UserDefaults.standard.bool(forKey: AccountSession.key) }

    func userToken(developerToken: String, forceRefresh: Bool) async throws -> String {
        guard !isSignedOut() else { throw MusicSessionClosed(isInPresto: true) }
        return try await base.userToken(developerToken: developerToken, forceRefresh: forceRefresh)
    }
}

extension AccountSession {
    /// - Parameter tokens: los de toda la app, con `SessionUserTokens` debajo.
    func connect(tokens: WatchedUserTokens, library: LibraryService) {
        onChange = { [weak library] isSignedOut in
            if isSignedOut {
                // Pedir el token es lo que hace que se note en el acto, sin esperar a la siguiente petición:
                // falla antes de llegar al sistema.
                Task { _ = try? await tokens.userToken(developerToken: "", forceRefresh: false) }
            } else {
                library?.syncSoon()
            }
        }
    }
}
