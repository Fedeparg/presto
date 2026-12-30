import Engine
import Foundation
import MusicAPI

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
        case is MusicSessionClosed:
            return "error.session"
        case RecipeError.notFound:
            return "error.notFound"
        case let error as MusicAPIError:
            switch error {
            case .transport: return "error.offline"
            case .unauthorized(.subscription, _): return "error.subscription"
            case .unauthorized(.userToken, _): return "error.access"
            case .userTokenUnavailable(let underlying): 
                switch underlying {
                case is MusicAccessDenied, is MusicAccessUndecided: return "error.access"
                case is MusicSessionClosed: return "error.session"
                default: return "error.generic"
                }
            case .http(status: 404, _): return "error.notFound"
            case .developerTokenUnavailable(let underlying): return underlying is URLError ? "error.offline" : "error.generic"
            default: return "error.generic"
            }
        case let error as PlayerError:
            switch error {
            case .notAuthorized: return "error.access"
            case .noSubscription: return "error.subscription"
            case .notPlayable, .timedOut, .serviceInterrupted, .framework: return "error.playback"
            }
        case is URLError:
            return "error.offline"
        default:
            return "error.generic"
        }
    }
}
