import CryptoKit
import Engine
import Foundation
import LibrarySync
import MusicAPI
import Synchronization

/// De quién es la biblioteca guardada, sin saber quién es.
///
/// La API no da ningún identificador de cuenta (`/v1/me/account` responde `me`), pero la emisora
/// personal de cada usuario sí es suya y estable: `ra.u-…`. Se guarda un resumen SHA-256; el
/// identificador en claro no se escribe en ningún sitio.
enum AccountIdentity {
    /// `nil` si la cuenta no tiene emisora personal o Apple no deja preguntarlo: no se sabe de quién
    /// es. Lanza el error si no se ha podido preguntar (sin red, servidor caído).
    static func current(from transport: some LibraryTransport) async throws -> String? {
        do {
            let request = APIRequest.personalStationHint
            return try request.decode(try await transport.data(for: request)).personalStationID.map(digest)
        } catch MusicAPIError.http(status: 400..<500, _) {
            return nil
        }
    }

    static func digest(_ id: String) -> String {
        SHA256.hash(data: Data("presto.library.account:\(id)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// Nota si el sistema ha cambiado de token de usuario, que es lo que pasa al cambiar de cuenta con la
/// app abierta, y si la sesión se ha cerrado. Solo recuerda un número en memoria, calculado con la
/// semilla de este proceso: ni guarda el token ni sirve para reconocerlo en otro arranque.
final class UserTokenWatch: Sendable {
    enum Change: Sendable {
        /// El token es otro, o vuelve a haber uno. Puede ser la misma cuenta.
        case another
        /// Ya no hay sesión.
        case closed
    }

    private struct State {
        var fingerprint: Int?
        var isClosed = false
        var changes = 0
        var onChange: (@Sendable (Change) -> Void)?
    }

    private let state = Mutex(State())

    /// Cuántas veces ha cambiado.
    var changes: Int { state.withLock { $0.changes } }
    /// El último intento de pedir token ha dado con que no hay sesión.
    var isClosed: Bool { state.withLock { $0.isClosed } }

    /// A quién avisar. El primer token del arranque no es un cambio.
    func onChange(_ body: @escaping @Sendable (Change) -> Void) { state.withLock { $0.onChange = body } }

    func note(_ token: String) {
        let fingerprint = token.hashValue
        let notify = state.withLock { state -> (@Sendable (Change) -> Void)? in
            guard state.fingerprint != fingerprint || state.isClosed else { return nil }
            let isFirst = state.fingerprint == nil && !state.isClosed
            state.fingerprint = fingerprint
            state.isClosed = false
            state.changes += 1
            return isFirst ? nil : state.onChange
        }
        notify?(.another)
    }

    /// Avisa una sola vez, aunque fallen muchas peticiones, hasta que vuelva a haber sesión.
    func noteClosed() {
        let notify = state.withLock { state -> (@Sendable (Change) -> Void)? in
            guard !state.isClosed else { return nil }
            state.isClosed = true
            state.changes += 1
            return state.onChange
        }
        notify?(.closed)
    }
}

/// Todas las peticiones de la cuenta piden aquí el token: es el único sitio donde hace falta mirar
/// si la sesión se ha cerrado o es otra.
struct WatchedUserTokens: UserTokenProviding {
    let base: any UserTokenProviding
    let watch: UserTokenWatch

    func userToken(developerToken: String, forceRefresh: Bool) async throws -> String {
        do {
            let token = try await base.userToken(developerToken: developerToken, forceRefresh: forceRefresh)
            watch.note(token)
            return token
        } catch {
            if error is MusicAccessDenied || error is MusicSessionClosed { watch.noteClosed() }
            throw error
        }
    }
}
