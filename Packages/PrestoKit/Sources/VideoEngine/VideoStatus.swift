import Foundation

/// Por qué no se puede ver un vídeo.
public enum VideoError: Error, Sendable, Hashable {
    /// Ni en el catálogo de la tienda de la cuenta ni con otro número.
    case notFound
    /// Apple lo tiene con otro número en la tienda de la cuenta.
    case needsEquivalent
    /// El token de la cuenta no vale o la página quiere iniciar sesión.
    case unauthorized
    /// La cuenta no tiene suscripción o solo se ofrece el avance de 30 segundos.
    case subscriptionRequired
    /// No se puede en esta región, por la edad o porque la pantalla no admite la protección.
    case restricted
    /// Apple cree que la cuenta ya suena en todos los dispositivos que puede a la vez.
    case deviceLimit
    case network
    /// La página no ha contestado a tiempo.
    case timeout
    /// El proceso que pinta el vídeo se ha cerrado.
    case crashed
    /// Código de MusicKit JS que no está en esta lista.
    case other(String)

    /// Códigos de error de MusicKit JS (`MKError.Reason`).
    init(reason: String) {
        self = switch reason {
        case "NOT_FOUND", "CONTENT_UNAVAILABLE": .notFound
        case "CONTENT_EQUIVALENT": .needsEquivalent
        case "AUTHORIZATION_ERROR", "UNAUTHORIZED_ERROR", "TOKEN_EXPIRED", "ACCESS_DENIED", "SIGN_IN": .unauthorized
        case "SUBSCRIPTION_ERROR", "PREVIEW_ONLY": .subscriptionRequired
        case "CONTENT_RESTRICTED", "GEO_BLOCK", "AGE_GATE", "OUTPUT_RESTRICTED": .restricted
        case "DEVICE_LIMIT", "3059", "3062": .deviceLimit
        case "NETWORK_ERROR", "SERVER_ERROR", "SERVICE_UNAVAILABLE", "SCRIPT": .network
        case "TIMEOUT": .timeout
        default: .other(reason)
        }
    }
}

/// Cómo va un vídeo.
public struct VideoStatus: Sendable, Hashable {
    public enum Phase: Sendable, Hashable {
        /// Pedido y sin empezar, o esperando datos.
        case loading
        case playing
        case paused
        case ended
        case failed(VideoError)
    }

    public var phase: Phase = .loading
    /// Segundos vistos cuando llegó el último aviso.
    public var position: Double = 0
    /// Segundos. `nil` hasta que se sabe.
    public var duration: Double?

    public init(phase: Phase = .loading, position: Double = 0, duration: Double? = nil) {
        self.phase = phase
        self.position = position
        self.duration = duration
    }
}

/// Lo que cuenta la página a la app.
enum VideoMessage: Hashable {
    /// Número de `MusicKit.PlaybackStates`.
    case state(Int)
    case time(position: Double, duration: Double?)
    case failure(VideoError)

    /// `nil` si no se entiende: de una página web puede llegar cualquier cosa.
    init?(_ body: Any) {
        guard let body = body as? [String: Any], let kind = body["kind"] as? String else { return nil }
        switch kind {
        case "state":
            guard let value = body["value"] as? Int else { return nil }
            self = .state(value)
        case "time":
            guard let position = body["position"] as? Double, position.isFinite, position >= 0 else { return nil }
            let duration = (body["duration"] as? Double).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            self = .time(position: position, duration: duration)
        case "error":
            self = .failure(VideoError(reason: body["reason"] as? String ?? ""))
        default:
            return nil
        }
    }
}

extension VideoStatus {
    /// El estado después de un aviso. Un fallo solo se quita empezando de nuevo.
    func applying(_ message: VideoMessage) -> VideoStatus {
        if case .failed = phase { return self }
        var next = self
        switch message {
        case .state(let value):
            switch value {
            // Cargando, esperando datos o atascado.
            case 1, 8, 9: next.phase = .loading
            case 2: next.phase = .playing
            // En pausa. Al cargar también pasa por aquí, y entonces aún no es una pausa.
            case 3: if position > 0 || phase == .playing { next.phase = .paused }
            // Fin del vídeo y fin de la lista, que solo tiene uno.
            case 5, 10: next.phase = .ended
            // Sin nada, parado o saltando: no dice nada nuevo.
            default: break
            }
        case .time(let position, let duration):
            next.position = duration.map { min(position, $0) } ?? position
            next.duration = duration ?? self.duration
        case .failure(let error):
            next.phase = .failed(error)
        }
        return next
    }
}
