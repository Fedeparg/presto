import Metrics
import MusicKit
import os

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

/// En el Mac no hay ninguna sesión de Apple Music, o ya no vale. Pedir el token otra vez no lo arregla.
public struct MusicSessionClosed: Error {
    /// La ha cerrado el usuario en los ajustes de Presto, y es ahí donde se vuelve a abrir. La del Mac se inicia
    /// en la app Música.
    public let isInPresto: Bool

    public init(isInPresto: Bool = false) { self.isInPresto = isInPresto }
}

/// Sesión de Apple Music del propio Mac. Presto no tiene inicio de sesión: usa la
/// cuenta que ya está configurada en el sistema y le pide a MusicKit el token de usuario.
///
/// Solo se usa MusicKit para el permiso, el token y el reproductor. Las peticiones de
/// datos van por nuestro cliente: `MusicDataRequest` sube la memoria de la app unos 34 MB.
public struct MusicSession: Sendable {
    public init() {}

    /// El permiso concedido, en memoria: preguntarlo es una llamada a otro proceso, de 5 a 200 ms, y hace falta en cada
    /// petición a Apple. Solo se guarda que sí; lo demás se vuelve a preguntar, porque el usuario lo puede estar dando.
    private static let isAuthorized = OSAllocatedUnfairLock(initialState: false)

    /// Estado actual, sin preguntar al usuario. Concedido una vez, sale de memoria hasta `refreshAccess()`.
    public var access: MusicAccess { Self.isAuthorized.withLock { $0 } ? .authorized : refreshAccess() }

    /// Se lo pregunta al sistema. Hay que hacerlo al volver a la app, que es cuando se ha podido retirar en Ajustes del
    /// Sistema, y siempre fuera del hilo principal.
    @discardableResult
    public func refreshAccess() -> MusicAccess {
        let access = MainThreadWait.watch(.permission, "MusicAuthorization") { MusicAccess(MusicAuthorization.currentStatus) }
        Self.isAuthorized.withLock { $0 = access == .authorized }
        return access
    }

    /// Pide el permiso. Si ya está decidido, vuelve al instante sin mostrar nada.
    public func requestAccess() async -> MusicAccess {
        let interval = Metrics.begin("music.authorization")
        let status = MusicAccess(await MusicAuthorization.request())
        Self.isAuthorized.withLock { $0 = status == .authorized }
        interval.end("\(status)")
        return status
    }

    /// Token de usuario para el token de app dado. El sistema lo guarda: medido en 20 ms
    /// la primera vez y menos de 1 ms después. Lanza `MusicSessionClosed` si no hay sesión; cualquier
    /// otro error (sin red, servicio caído) no dice nada de la sesión.
    public func userToken(developerToken: String, forceRefresh: Bool = false) async throws -> String {
        let interval = Metrics.begin("music.userToken", forceRefresh ? "forzado" : "")
        defer { interval.end() }
        do {
            return try await MusicUserTokenProvider().userToken(for: developerToken, options: forceRefresh ? [.ignoreCache] : [])
        } catch let error as MusicTokenRequestError where [.userNotSignedIn, .userTokenRevoked, .permissionDenied].contains(error) {
            // Puede ser que ya no haya permiso: la próxima vez se pregunta.
            Self.isAuthorized.withLock { $0 = false }
            throw MusicSessionClosed()
        }
    }
}
