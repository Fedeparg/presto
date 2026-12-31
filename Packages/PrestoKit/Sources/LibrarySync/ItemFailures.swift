import Foundation
import MusicAPI
import Store

// Una playlist o una carpeta que Apple no sabe dar (un 500 o una respuesta rota, siempre en la misma) no
// puede dejar sin sincronizar todo lo demás.

extension LibraryTransport {
    /// Si el fallo es de lo que se ha pedido y no de la red, de la cuenta o del límite de peticiones, que
    /// fallarían igual con lo siguiente.
    func isOnlyAbout(theItem error: any Error) async -> Bool {
        switch error as? MusicAPIError {
        case .http, .decoding, .invalidRequest: return true
        case .unauthorized(.userToken, _), .unauthorized(.forbidden, _):
            // Apple contesta lo mismo si no vale el token que si eso en concreto no se puede ver. Lo dice
            // otra petición: si sale, el token vale.
            return (try? await data(for: APIRequest.libraryNewestSong)) != nil
        case .unauthorized, .rateLimited, .transport, .developerTokenUnavailable, .userTokenUnavailable, nil: return false
        }
    }
}

/// Las playlists cuyas pistas no se han podido leer, y cuándo toca volver a probar. Vive en memoria: al
/// abrir la app se prueba otra vez.
struct PlaylistFailures: Sendable {
    private struct Failure: Sendable {
        var count: Int
        var revision: String?
        var retryAt: Date
    }

    /// La primera espera es la de la siguiente vuelta; luego se dobla, hasta un día.
    private static let firstWait: TimeInterval = 300
    private static let maximumWait: TimeInterval = 86_400

    private var failures: [String: Failure] = [:]

    var ids: Set<String> { Set(failures.keys) }

    /// Aún no toca probar otra vez. Si la playlist ha cambiado desde entonces, sí.
    func isWaiting(_ playlist: LibraryPlaylistSyncState, at now: Date) -> Bool {
        guard let failure = failures[playlist.id], failure.revision == playlist.lastModified else { return false }
        return now < failure.retryAt
    }

    mutating func add(_ id: String, revision: String?, at now: Date) {
        let count = (failures[id]?.count ?? 0) + 1
        let wait = min(Self.firstWait * pow(2, Double(min(count, 10) - 1)), Self.maximumWait)
        failures[id] = Failure(count: count, revision: revision, retryAt: now.addingTimeInterval(wait))
    }

    mutating func remove(_ id: String) { failures[id] = nil }
}
