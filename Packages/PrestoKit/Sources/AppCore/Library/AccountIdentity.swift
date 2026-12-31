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
    /// `nil` si la cuenta no tiene emisora personal: no se sabe de quién es. Lanza el error si no se ha
    /// podido preguntar (sin red, servidor caído) o si Apple no acepta la cuenta (`unauthorized`): qué
    /// hacer entonces lo decide `LibraryService.verifyAccount`.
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
        var switches = 0
        var onChange: (@Sendable (Change) -> Void)?
    }

    private let state = Mutex(State())

    /// Cuántas veces ha cambiado.
    var changes: Int { state.withLock { $0.changes } }
    /// El último intento de pedir token ha dado con que no hay sesión.
    var isClosed: Bool { state.withLock { $0.isClosed } }

    /// Cuántas de esas veces lo ha cambiado el sistema por su cuenta. Un token pedido porque Apple había
    /// rechazado el anterior suele ser de la misma cuenta y no se cuenta aquí.
    var switches: Int { state.withLock { $0.switches } }

    /// A quién avisar. El primer token del arranque no es un cambio.
    func onChange(_ body: @escaping @Sendable (Change) -> Void) { state.withLock { $0.onChange = body } }

    /// - Parameter isRenewal: lo ha pedido Presto porque Apple ha rechazado el anterior.
    func note(_ token: String, isRenewal: Bool = false) {
        let fingerprint = token.hashValue
        let notify = state.withLock { state -> (@Sendable (Change) -> Void)? in
            guard state.fingerprint != fingerprint || state.isClosed else { return nil }
            let isFirst = state.fingerprint == nil && !state.isClosed
            state.fingerprint = fingerprint
            state.isClosed = false
            state.changes += 1
            if !isFirst, !isRenewal { state.switches += 1 }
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

/// Renueva el token de usuario que Apple ha rechazado: una sola vez aunque fallen varias peticiones a la
/// vez, y como mucho una cada `interval` si también rechaza el nuevo.
///
/// Sin ese tope no habría freno: cada token nuevo avisa de que puede haber otra cuenta, ese aviso vuelve a
/// preguntar de quién es, y si Apple sigue contestando 403 se pide otro token y se empieza de nuevo.
actor UserTokenRenewal {
    /// Por cada token rechazado, el que lo sustituyó. Solo en memoria, y hasta que se cierre la sesión.
    private var renewals: [String: (token: String, at: ContinuousClock.Instant)] = [:]
    private var pending: Task<String, any Error>?
    private let interval: Duration
    private let now: @Sendable () -> ContinuousClock.Instant

    init(interval: Duration = .seconds(600), now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) {
        self.interval = interval
        self.now = now
    }

    /// El token del sistema o, si sigue dando uno que Apple ya ha rechazado, el que lo sustituyó. `isRenewal`
    /// dice si es este último. Siempre se pregunta al sistema: si la sesión se ha cerrado, el guardado aquí ya
    /// no se puede usar.
    func token(developerToken: String, from base: any UserTokenProviding) async throws -> (token: String, isRenewal: Bool) {
        var token = try await base.userToken(developerToken: developerToken, forceRefresh: false)
        while let next = renewals[token]?.token, next != token { token = next }
        return (token, renewals.values.contains { $0.token == token })
    }

    /// El token con el que repetir una petición. Es el mismo si no toca pedir otro.
    func token(replacing refused: String, developerToken: String, from base: any UserTokenProviding) async throws -> (token: String, isRenewal: Bool) {
        let current = try await token(developerToken: developerToken, from: base)
        // Otra petición ya lo ha renovado, o el sistema lo ha cambiado por su cuenta.
        if current.token != refused { return current }
        let time = now()
        if renewals.values.contains(where: { $0.token == refused && $0.at + interval > time }) { return (refused, true) }
        return (try await renew(refused, developerToken: developerToken, from: base), true)
    }

    /// Uno nuevo, lo pida quien lo pida.
    func newToken(developerToken: String, from base: any UserTokenProviding) async throws -> String {
        let current = try await token(developerToken: developerToken, from: base).token
        return try await renew(current, developerToken: developerToken, from: base)
    }

    func forget() { renewals = [:] }

    private func renew(_ refused: String, developerToken: String, from base: any UserTokenProviding) async throws -> String {
        if let pending { return try await pending.value }
        let task = Task { try await base.userToken(developerToken: developerToken, forceRefresh: true) }
        pending = task
        defer { pending = nil }
        let token = try await task.value
        // El nuevo se da por bueno aunque ya se hubiera visto: así la cadena siempre acaba en él.
        renewals[token] = nil
        renewals[refused] = (token, now())
        return token
    }
}

/// Todas las peticiones de la cuenta piden aquí el token: es el único sitio donde hace falta mirar
/// si la sesión se ha cerrado o es otra.
struct WatchedUserTokens: UserTokenProviding {
    let base: any UserTokenProviding
    let watch: UserTokenWatch
    let renewal = UserTokenRenewal()

    func userToken(developerToken: String, forceRefresh: Bool) async throws -> String {
        try await noting {
            if forceRefresh { return (try await renewal.newToken(developerToken: developerToken, from: base), true) }
            return try await renewal.token(developerToken: developerToken, from: base)
        }
    }

    func userToken(developerToken: String, replacing rejected: String) async throws -> String {
        try await noting { try await renewal.token(replacing: rejected, developerToken: developerToken, from: base) }
    }

    private func noting(_ ask: () async throws -> (token: String, isRenewal: Bool)) async throws -> String {
        do {
            let answer = try await ask()
            watch.note(answer.token, isRenewal: answer.isRenewal)
            return answer.token
        } catch {
            if error is MusicAccessDenied || error is MusicSessionClosed {
                await renewal.forget()
                watch.noteClosed()
            }
            throw error
        }
    }
}
