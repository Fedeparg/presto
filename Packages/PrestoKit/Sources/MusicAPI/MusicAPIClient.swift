import Foundation
import Metrics

/// Cuánto insiste el cliente antes de rendirse.
public struct RetryPolicy: Sendable, Hashable {
    /// Reintentos ante un 429.
    public var rateLimitRetries: Int
    /// Reintentos ante un 5xx o una conexión cortada.
    public var transientRetries: Int
    /// Primera espera cuando el servidor no dice cuánto; se duplica en cada intento.
    public var baseDelay: TimeInterval
    /// Si el servidor pide esperar más que esto, se devuelve el error en lugar de esperar.
    public var maximumDelay: TimeInterval

    public init(rateLimitRetries: Int = 3, transientRetries: Int = 2, baseDelay: TimeInterval = 0.4, maximumDelay: TimeInterval = 15) {
        self.rateLimitRetries = rateLimitRetries
        self.transientRetries = transientRetries
        self.baseDelay = baseDelay
        self.maximumDelay = maximumDelay
    }

    func delay(attempt: Int) -> TimeInterval { min(baseDelay * pow(2, Double(attempt)), maximumDelay) }
}

/// Resultado de pedir algo que ya se tenía, enviando el `ETag` de la respuesta anterior.
public enum ConditionalResponse: Sendable, Hashable {
    /// Lo guardado sigue valiendo (HTTP 304). No trae cuerpo.
    case notModified
    /// Respuesta nueva, con el `ETag` para la próxima vez si el servidor lo manda.
    case modified(Data, etag: String?)
}

/// Cliente de la API de Apple Music. No guarda respuestas: de eso se ocupa otra capa, que puede
/// pedir los bytes con `data(for:)` y decodificarlos aparte con `APIRequest.decode(_:)`.
///
/// Se puede llamar desde cualquier hilo y con tantas peticiones a la vez como haga falta; la red
/// y la decodificación nunca corren en el hilo principal.
public final class MusicAPIClient: Sendable {
    /// Sesión sin caché ni cookies: la caché es nuestra y duplicarla costaría memoria.
    public static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    public static let defaultBaseURL = URL(string: "https://amp-api.music.apple.com")!

    /// Idioma que se añade a las peticiones que no llevan uno.
    public let language: String?

    private let developerTokens: any DeveloperTokenProviding
    private let userTokens: (any UserTokenProviding)?
    private let session: URLSession
    private let baseURL: String
    private let retryPolicy: RetryPolicy
    private let storefrontCache: StorefrontCache
    private let rateLimit = RateLimitGate()
    /// Sin esto, `send(_:)` no envía nada.
    public let allowsWrites: Bool

    /// - Parameters:
    ///   - storefront: Tienda ya conocida, p. ej. la de la última vez. Evita una petición al arrancar.
    ///   - language: Idioma de los textos, p. ej. `es-ES`. Sin él, Apple usa el de la tienda.
    ///   - allowsWrites: permite las peticiones que cambian la cuenta. Apagado por defecto.
    public init(
        developerTokens: any DeveloperTokenProviding,
        userTokens: (any UserTokenProviding)?,
        storefront: String? = nil,
        language: String? = nil,
        session: URLSession = MusicAPIClient.defaultSession,
        baseURL: URL = MusicAPIClient.defaultBaseURL,
        retryPolicy: RetryPolicy = RetryPolicy(),
        allowsWrites: Bool = false
    ) {
        self.allowsWrites = allowsWrites
        self.developerTokens = developerTokens
        self.userTokens = userTokens
        self.language = language
        self.session = session
        self.baseURL = baseURL.absoluteString.hasSuffix("/") ? String(baseURL.absoluteString.dropLast()) : baseURL.absoluteString
        self.retryPolicy = retryPolicy
        storefrontCache = StorefrontCache(storefront)
    }

    /// Tienda del usuario. Se pregunta una sola vez, aunque la pidan varias peticiones a la vez.
    @concurrent
    public func storefront() async throws -> String {
        try await storefrontCache.value { [self] in
            guard let id = try await fetch(.userStorefront).data.first?.id else {
                throw MusicAPIError.decoding("la respuesta no trae ninguna tienda")
            }
            return id
        }
    }

    /// La petición tal como se va a enviar, con tienda e idioma. Su `cacheKey` es la que hay que
    /// usar en la caché. Solo espera a la red si falta la tienda y aún no se conoce.
    @concurrent
    public func resolve<Response>(_ request: APIRequest<Response>) async throws -> APIRequest<Response> {
        request.resolved(storefront: request.needsStorefront ? try await storefront() : nil, language: language)
    }

    /// Descarga y decodifica.
    @concurrent
    public func fetch<Response>(_ request: APIRequest<Response>) async throws -> Response {
        try request.decode(try await data(for: request))
    }

    /// Bytes de la respuesta, sin tocar.
    @concurrent
    public func data<Response>(for request: APIRequest<Response>) async throws -> Data {
        try await load(request, etag: nil).0
    }

    /// Bytes de la respuesta solo si han cambiado desde la que trajo `etag`. Con `nil` descarga
    /// siempre: es la forma de obtener el primer `ETag`.
    ///
    /// El `ETag` vale solo para la misma petición ya resuelta, con su tienda y su idioma: guárdalo
    /// junto a los bytes, con la misma `cacheKey`.
    @concurrent
    public func data<Response>(for request: APIRequest<Response>, ifNoneMatch etag: String?) async throws -> ConditionalResponse {
        let (data, response) = try await load(request, etag: etag)
        if response.statusCode == 304 { return .notModified }
        return .modified(data, etag: response.value(forHTTPHeaderField: "ETag"))
    }

    /// Envía una petición que cambia la cuenta y devuelve el cuerpo de la respuesta, que puede venir
    /// vacío. Lanza `LibraryWritesDisabled` sin tocar la red si no se permiten las escrituras.
    ///
    /// Solo se repite cuando se sabe que Apple no la ha aplicado (token rechazado o 429). Ante un
    /// 5xx o una conexión cortada no se insiste: se podría crear o añadir algo dos veces.
    @concurrent
    @discardableResult
    public func send<Response>(_ request: APIWriteRequest<Response>) async throws -> Data {
        guard allowsWrites else { throw LibraryWritesDisabled() }
        do {
            return try await load(request.target.resolved(storefront: nil, language: language), write: request, etag: nil).0
        } catch let error as MusicAPIError {
            throw request.meaning(of: error)
        }
    }

    /// Envía la petición y se ocupa de tokens y reintentos. Solo devuelve un 304 si se envió `etag`.
    private func load<Response>(_ request: APIRequest<Response>, etag: String?) async throws -> (Data, HTTPURLResponse) {
        try await load(try await resolve(request), write: APIWriteRequest<NoContent>?.none, etag: etag)
    }

    private func load<Response, Written>(
        _ request: APIRequest<Response>, write: APIWriteRequest<Written>?, etag: String?
    ) async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: baseURL + request.cacheKey) else { throw MusicAPIError.invalidRequest(request.path) }
        let transientRetries = write == nil ? retryPolicy.transientRetries : 0

        // Cada token se renueva como mucho una vez por petición.
        var rejectedDeveloperToken: String?
        var didRenewDeveloperToken = false
        var rejectedUserToken: (token: String, detail: APIErrorDetail?)?
        var didRenewUserToken = false
        var sentUserToken = ""
        var rateLimitAttempts = 0
        var transientAttempts = 0

        while true {
            try Task.checkCancellation()
            let developerToken = try await developerToken(replacing: rejectedDeveloperToken)
            rejectedDeveloperToken = nil
            var urlRequest = URLRequest(url: url)
            if let write {
                urlRequest.httpMethod = write.method.rawValue
                if let body = write.body {
                    urlRequest.httpBody = body
                    urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
                }
            }
            urlRequest.setValue("Bearer \(developerToken)", forHTTPHeaderField: "Authorization")
            urlRequest.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
            if let etag { urlRequest.setValue(etag, forHTTPHeaderField: "If-None-Match") }
            if request.requiresUserToken {
                sentUserToken = try await userToken(developerToken: developerToken, replacing: rejectedUserToken?.token)
                if let rejectedUserToken, rejectedUserToken.token == sentUserToken { throw MusicAPIError.unauthorized(.userToken, rejectedUserToken.detail) }
                rejectedUserToken = nil
                urlRequest.setValue(sentUserToken, forHTTPHeaderField: "Music-User-Token")
            }

            // Lo que ha pedido Apple a una petición vale para todas.
            while let wait = rateLimit.remaining() {
                guard wait <= retryPolicy.maximumDelay else { throw MusicAPIError.rateLimited(retryAfter: wait) }
                try await Task.sleep(for: .seconds(wait))
            }

            let data: Data, response: HTTPURLResponse
            do {
                // Las escrituras se apuntan con su método: en las medidas se distinguen de las lecturas.
                (data, response) = try await send(urlRequest, path: (write.map { $0.method.rawValue + " " } ?? "") + request.path)
            } catch MusicAPIError.transport(let error) where error.code == .networkConnectionLost && transientAttempts < transientRetries {
                try await Task.sleep(for: .seconds(retryPolicy.delay(attempt: transientAttempts)))
                transientAttempts += 1
                continue
            }

            switch response.statusCode {
            case 200..<300:
                return (data, response)
            case 304 where etag != nil:
                return (data, response)
            case 401:
                guard !didRenewDeveloperToken else { throw MusicAPIError.unauthorized(.developerToken, APIErrorDetail(body: data)) }
                didRenewDeveloperToken = true
                rejectedDeveloperToken = developerToken
            case 403:
                let detail = APIErrorDetail(body: data)
                let failure = Self.classifyForbidden(detail, usesUserToken: request.requiresUserToken)
                guard failure == .userToken, !didRenewUserToken else { throw MusicAPIError.unauthorized(failure, detail) }
                didRenewUserToken = true
                rejectedUserToken = (sentUserToken, detail)
            case 429:
                let retryAfter = Self.retryAfter(response)
                let delay = retryAfter ?? retryPolicy.delay(attempt: rateLimitAttempts)
                rateLimit.hold(for: delay)
                guard rateLimitAttempts < retryPolicy.rateLimitRetries, delay <= retryPolicy.maximumDelay else {
                    throw MusicAPIError.rateLimited(retryAfter: retryAfter)
                }
                rateLimitAttempts += 1
            case 500..<600 where transientAttempts < transientRetries:
                try await Task.sleep(for: .seconds(retryPolicy.delay(attempt: transientAttempts)))
                transientAttempts += 1
            default:
                throw MusicAPIError.http(status: response.statusCode, detail: APIErrorDetail(body: data))
            }
        }
    }

    private func send(_ request: URLRequest, path: String) async throws -> (Data, HTTPURLResponse) {
        let interval = Metrics.begin("api.request", path)
        do {
            let (data, response) = try await session.data(for: request, delegate: RedirectGuard.shared)
            guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            interval.end("HTTP \(response.statusCode), \(data.count) B")
            return (data, response)
        } catch {
            interval.end("sin respuesta")
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw MusicAPIError.transport(error as? URLError ?? URLError(.unknown))
        }
    }

    private func developerToken(replacing rejected: String?) async throws -> String {
        do {
            return try await developerTokens.developerToken(replacing: rejected)
        } catch DeveloperTokenError.rejected {
            // Aquí sí ha contestado Apple: ha dicho que no a todos.
            throw MusicAPIError.unauthorized(.developerToken, nil)
        } catch {
            try Task.checkCancellation()
            throw MusicAPIError.developerTokenUnavailable(error)
        }
    }

    private func userToken(developerToken: String, replacing rejected: String?) async throws -> String {
        guard let userTokens else { throw MusicAPIError.userTokenUnavailable(nil) }
        do {
            if let rejected { return try await userTokens.userToken(developerToken: developerToken, replacing: rejected) }
            return try await userTokens.userToken(developerToken: developerToken, forceRefresh: false)
        } catch {
            try Task.checkCancellation()
            throw MusicAPIError.userTokenUnavailable(error)
        }
    }

    /// Apple responde 403 con el código 40300 tanto si falta el token de usuario como si no vale.
    static func classifyForbidden(_ detail: APIErrorDetail?, usesUserToken: Bool) -> AuthorizationFailure {
        let text = [detail?.title, detail?.detail].compactMap { $0 }.joined(separator: " ")
        if text.localizedCaseInsensitiveContains("subscription") { return .subscription }
        return usesUserToken ? .userToken : .forbidden
    }

    /// `Retry-After` puede venir en segundos o como fecha.
    static func retryAfter(_ response: HTTPURLResponse, now: Date = Date()) -> TimeInterval? {
        guard let value = response.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespaces) else { return nil }
        if let seconds = TimeInterval(value) { return max(0, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value).map { max(0, $0.timeIntervalSince(now)) }
    }
}

/// Recuerda la tienda y evita preguntarla dos veces a la vez. Si falla, se vuelve a intentar
/// en la siguiente petición.
private actor StorefrontCache {
    private var known: String?
    private var pending: Task<String, any Error>?

    init(_ known: String?) { self.known = known }

    func value(_ load: @escaping @Sendable () async throws -> String) async throws -> String {
        if let known { return known }
        if let pending { return try await pending.value }
        let task = Task { try await load() }
        pending = task
        defer { pending = nil }
        let value = try await task.value
        known = value
        return value
    }
}
