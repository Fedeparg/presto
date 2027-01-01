import Foundation
import Metrics
import os

/// Lo que queda apuntado cuando algo no se puede reproducir, también en la compilación de publicación. Va al registro del
/// sistema, que guarda varios días, y al panel de rendimiento:
///
///     /usr/bin/log show --last 1d --predicate 'subsystem == "app.presto.Presto" AND category == "Player"'
///
/// Tipo de error, dominio, código y paso. Nunca títulos, identificadores ni nada de la cuenta: el texto del error, que lo
/// escribe Apple y podría llevar alguno, sale tachado.
enum PlayerLog {
    private static let logger = Logger(subsystem: "app.presto.Presto", category: "Player")

    static func failure(_ line: String, cause: (any Error)?) {
        Metrics.failure("player.error", line)
        logger.error("\(line, privacy: .public) · \(cause.map { "\($0)" } ?? "", privacy: .private)")
    }

    /// Algo que se ha arreglado solo, sin avisar a nadie.
    static func recovery(_ line: String, cause: (any Error)?) {
        Metrics.failure("player.recovered", line)
        logger.notice("\(line, privacy: .public) · \(cause.map { "\($0)" } ?? "", privacy: .private)")
    }

    /// Qué error es y de dónde sale: «notPrepared [MPMusicPlayerControllerErrorDomain 6, entrada inesperada]».
    static func describe(_ error: PlayerError, cause: (any Error)?) -> String {
        var codes: [String] = []
        if let cause, !(cause is PlayerError) {
            codes = PlayerError.chain(of: cause).map { "\($0.domain) \($0.code)" }
            if case .notPrepared = error { codes.append("entrada inesperada") }
        } else if case .framework(let domain, let code, _) = error {
            codes = ["\(domain) \(code)"]
        }
        return codes.isEmpty ? error.kind : "\(error.kind) [\(codes.joined(separator: ", "))]"
    }
}

extension PlayerError {
    /// El tipo de error, sin el título de la canción.
    var kind: String {
        switch self {
        case .notAuthorized: "notAuthorized"
        case .noSubscription: "noSubscription"
        case .offline: "offline"
        case .deviceLimit: "deviceLimit"
        case .notPlayable: "notPlayable"
        case .notLoaded: "notLoaded"
        case .notPrepared: "notPrepared"
        case .timedOut: "timedOut"
        case .serviceInterrupted: "serviceInterrupted"
        case .notSkipped: "notSkipped"
        case .framework: "framework"
        }
    }
}
