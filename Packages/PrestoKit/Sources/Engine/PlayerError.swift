import Foundation

public enum PlayerError: Error, Sendable, Hashable {
    /// El usuario no ha dado permiso de Apple Music a la app.
    case notAuthorized
    /// La cuenta no puede reproducir contenido del catálogo.
    case noSubscription
    /// El Mac no tiene conexión.
    case offline
    /// Apple cree que la cuenta ya suena en todos los dispositivos que puede a la vez.
    case deviceLimit
    /// Apple no ofrece esta pista para reproducir.
    case notPlayable(title: String)
    /// Apple no ha entregado el audio de esta pista. El sistema no dice por qué: sale igual cuando la cuenta ya suena en otro
    /// dispositivo (visto: 3062) que con una canción que no existe.
    case notLoaded(title: String)
    /// El sistema ha comparado la canción pedida con la que ha puesto antes de saber cuál era, y se ha rendido. La canción
    /// carga igual, y pedida otra vez suena: ver docs/fases/fase-10-errores.md.
    case notPrepared(title: String)
    /// La orden se aceptó, pero la pista no llegó a sonar.
    case timedOut(title: String)
    /// El servicio de audio del sistema se ha cerrado a mitad. Basta con volver a reproducir.
    case serviceInterrupted
    /// En una emisora, no se ha podido pasar a otra canción. La que suena sigue.
    case notSkipped
    case framework(domain: String, code: Int, message: String)
}

extension PlayerError {
    /// Dominio de los errores del reproductor que hay debajo de MusicKit.
    static let playerDomain = "MPMusicPlayerControllerErrorDomain"
    /// Lo que distingue, dentro del código 6, el fallo pasajero del que no lo es. No se traduce.
    static let startMismatch = "unexpected start item"

    init(_ error: any Error, title: String) {
        if let known = error as? PlayerError {
            self = known
            return
        }
        let chain = Self.chain(of: error), ns = chain[0]
        if chain.contains(where: { $0.domain != Self.playerDomain && ($0.code == 3059 || $0.code == 3062) }) {
            self = .deviceLimit
        } else if chain.contains(where: { $0.domain == NSURLErrorDomain && Self.offlineCodes.contains($0.code) }) {
            self = .offline
        } else if ns.domain == Self.playerDomain, ns.code == 1 {
            // No hay contexto de reproducción: faltan `playParams`.
            self = .notPlayable(title: title)
        } else if ns.domain == Self.playerDomain, ns.code == 6 {
            self = Self.debugText(of: ns)?.contains(Self.startMismatch) == true ? .notPrepared(title: title) : .notLoaded(title: title)
        } else {
            self = .framework(domain: ns.domain, code: ns.code, message: ns.localizedDescription)
        }
    }

    /// Pedirlo otra vez, sin más, lo arregla. Los que pueden ser el límite de dispositivos no están: insistir lo empeora.
    var isTransient: Bool {
        if case .notPrepared = self { true } else { false }
    }

    /// «Queue was interrupted by another queue»: llegó otra orden antes de acabar esta. No es un fallo.
    static func isInterruption(_ error: any Error) -> Bool {
        let ns = error as NSError
        return error is CancellationError || (ns.domain == playerDomain && ns.code == 2)
    }

    private static let offlineCodes: Set<Int> = [NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed, NSURLErrorDataNotAllowed]

    private static func debugText(of error: NSError) -> String? { error.userInfo[NSDebugDescriptionErrorKey] as? String }

    /// El error y los que lleva dentro, del de fuera al de más adentro. Con tope, por si se contuviera a sí mismo.
    static func chain(of error: any Error) -> [NSError] {
        var chain = [error as NSError]
        while chain.count < 6, let inner = chain[chain.count - 1].userInfo[NSUnderlyingErrorKey] as? any Error { chain.append(inner as NSError) }
        return chain
    }
}
