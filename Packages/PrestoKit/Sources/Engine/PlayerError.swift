import Foundation

public enum PlayerError: Error, Sendable, Hashable {
    /// El usuario no ha dado permiso de Apple Music a la app.
    case notAuthorized
    /// La cuenta no puede reproducir contenido del catálogo.
    case noSubscription
    /// Apple no ofrece esta pista para reproducir, o el reproductor la ha rechazado.
    case notPlayable(title: String)
    /// La orden se aceptó, pero la pista no llegó a sonar.
    case timedOut(title: String)
    /// El servicio de audio del sistema se ha cerrado a mitad. Basta con volver a reproducir.
    case serviceInterrupted
    case framework(domain: String, code: Int, message: String)
}

extension PlayerError {
    /// Dominio de los errores del reproductor que hay debajo de MusicKit.
    static let playerDomain = "MPMusicPlayerControllerErrorDomain"

    init(_ error: any Error, title: String) {
        if let known = error as? PlayerError {
            self = known
            return
        }
        let ns = error as NSError
        // 1: no hay contexto de reproducción (faltan playParams). 6: no se pudo preparar
        // (comprobado con un identificador que no existe).
        if ns.domain == Self.playerDomain, ns.code == 1 || ns.code == 6 {
            self = .notPlayable(title: title)
        } else {
            self = .framework(domain: ns.domain, code: ns.code, message: ns.localizedDescription)
        }
    }

    /// «Queue was interrupted by another queue»: llegó otra orden antes de acabar esta. No es un fallo.
    static func isInterruption(_ error: any Error) -> Bool {
        let ns = error as NSError
        return error is CancellationError || (ns.domain == playerDomain && ns.code == 2)
    }
}
