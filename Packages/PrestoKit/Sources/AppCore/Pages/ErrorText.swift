import Engine
import Foundation
import MusicAPI
import PrestoUI

/// No se ha concedido a Presto el permiso de Apple Music.
struct MusicAccessDenied: Error {}

/// Convierte un fallo en una frase para el usuario.
enum ErrorText {
    static func describe(_ error: any Error) -> String {
        Strings.text(key(for: error))
    }

    static func key(for error: any Error) -> String {
        switch error {
        case is MusicAccessDenied, is MusicAccessUndecided:
            return "error.access"
        case let closed as MusicSessionClosed:
            return closed.isInPresto ? "error.signedOut" : "error.session"
        case RecipeError.notFound:
            return "error.notFound"
        case let error as MusicAPIError:
            switch error {
            case .transport: return "error.offline"
            case .unauthorized(.subscription, _): return "error.subscription"
            // Hay permiso y el sistema ha dado un token: es la cuenta lo que Apple no acepta.
            case .unauthorized(.userToken, _): return "error.account"
            case .rateLimited: return "error.rateLimited"
            case .userTokenUnavailable(let underlying):
                switch underlying {
                case is MusicAccessDenied, is MusicAccessUndecided: return "error.access"
                case let error as MusicSessionClosed: return key(for: error)
                default: return "error.generic"
                }
            case .http(status: 404, _): return "error.notFound"
            case .developerTokenUnavailable(let underlying):
                if case DeveloperTokenError.transport = underlying { return "error.offline" }
                return underlying is URLError ? "error.offline" : "error.generic"
            default: return "error.generic"
            }
        case let error as PlayerError:
            switch error {
            case .notAuthorized: return "error.access"
            case .noSubscription: return "error.subscription"
            case .offline: return "error.offline"
            case .deviceLimit: return "error.deviceLimit"
            case .notPlayable: return "error.unavailable"
            case .notLoaded: return "error.notLoaded"
            case .timedOut: return "error.playbackTimeout"
            case .serviceInterrupted: return "error.audioService"
            case .notSkipped: return "error.stationSkip"
            case .notPrepared, .framework: return "error.playback"
            }
        case is URLError:
            return "error.offline"
        default:
            return "error.generic"
        }
    }
}

extension PageState {
    /// Una página que no se ha podido cargar: qué decir y, si reintentar no basta, dónde se arregla.
    init(content: PageContent?, failure: any Error, isPartial: Bool = false) {
        let fix: PageErrorFix? = switch ErrorText.key(for: failure) {
        case "error.signedOut": .prestoSettings
        case "error.session": .musicApp
        case "error.access": .musicPrivacy
        default: nil
        }
        self.init(content: content, errorMessage: ErrorText.describe(failure), errorFix: fix, isPartial: isPartial)
    }
}
