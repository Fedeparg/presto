import Metrics
import MusicKit

/// Permiso de Apple Music que concede el sistema a la app.
public enum MusicAccess: Sendable, Hashable {
    case notDetermined
    case authorized
    case denied
    case restricted

    init(_ status: MusicAuthorization.Status) {
        switch status {
        case .authorized: self = .authorized
        case .denied: self = .denied
        case .restricted: self = .restricted
        case .notDetermined: self = .notDetermined
        @unknown default: self = .denied
        }
    }
}

/// Sesión de Apple Music del propio Mac. Presto no tiene inicio de sesión: usa la
/// cuenta que ya está configurada en el sistema y le pide a MusicKit el token de usuario.
///
/// Solo se usa MusicKit para el permiso, el token y el reproductor. Las peticiones de
/// datos van por nuestro cliente: `MusicDataRequest` sube la memoria de la app unos 34 MB.
public struct MusicSession: Sendable {
    public init() {}

    /// Estado actual, sin preguntar al usuario.
    public var access: MusicAccess { MusicAccess(MusicAuthorization.currentStatus) }

    /// Pide el permiso. Si ya está decidido, vuelve al instante sin mostrar nada.
    public func requestAccess() async -> MusicAccess {
        let interval = Metrics.begin("music.authorization")
        let status = MusicAccess(await MusicAuthorization.request())
        interval.end("\(status)")
        return status
    }

    /// Token de usuario para el token de app dado. El sistema lo guarda: medido en 20 ms
    /// la primera vez y menos de 1 ms después.
    public func userToken(developerToken: String, forceRefresh: Bool = false) async throws -> String {
        let interval = Metrics.begin("music.userToken", forceRefresh ? "forzado" : "")
        defer { interval.end() }
        return try await MusicUserTokenProvider().userToken(for: developerToken, options: forceRefresh ? [.ignoreCache] : [])
    }
}
