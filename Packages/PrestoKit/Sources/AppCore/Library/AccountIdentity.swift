import CryptoKit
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
/// app abierta. Solo recuerda un número en memoria, calculado con la semilla de este proceso: ni
/// guarda el token ni sirve para reconocerlo en otro arranque.
final class UserTokenWatch: Sendable {
    private let state = Mutex<(fingerprint: Int?, changes: Int)>((nil, 0))

    /// Cuántas veces ha cambiado.
    var changes: Int { state.withLock { $0.changes } }

    func note(_ token: String) {
        let fingerprint = token.hashValue
        state.withLock { state in
            guard state.fingerprint != fingerprint else { return }
            state = (fingerprint, state.changes + 1)
        }
    }
}
