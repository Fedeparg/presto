import Foundation
import Metrics

/// Suministra el token que identifica a la app ante la API.
public protocol DeveloperTokenProviding: Sendable {
    /// Token vigente. Si se pasa `rejected`, es el que acaba de rechazar el servidor: no hay
    /// que volver a entregar ese sin haberlo renovado antes.
    func developerToken(replacing rejected: String?) async throws -> String
}

/// Suministra el token de la cuenta del usuario. Lo implementa el motor con MusicKit.
public protocol UserTokenProviding: Sendable {
    func userToken(developerToken: String, forceRefresh: Bool) async throws -> String
    /// Token para repetir una petición a la que Apple ha contestado que `rejected` no vale. Si no hay otro
    /// que probar, devuelve el mismo, y la petición no se repite.
    func userToken(developerToken: String, replacing rejected: String) async throws -> String
}

extension UserTokenProviding {
    public func userToken(developerToken: String, replacing rejected: String) async throws -> String {
        try await userToken(developerToken: developerToken, forceRefresh: true)
    }
}

public enum DeveloperTokenError: Error, Sendable, Hashable {
    case http(status: Int)
    case transport(URLError.Code)
    /// La página de Apple ya no carga el script con el nombre esperado.
    case scriptNotFound
    /// El script no contiene ningún token vigente.
    case tokenNotFound
}

/// Token público de la web de Apple Music: se lee del script de music.apple.com y se guarda
/// en disco hasta que esté a punto de caducar.
public actor WebDeveloperTokenProvider: DeveloperTokenProviding {
    private struct StoredToken: Codable { let token: String }

    private let cacheFile: URL
    private let session: URLSession
    private let page: URL
    private let renewalMargin: TimeInterval
    private let now: @Sendable () -> Date

    private var current: WebToken?
    private var hasReadDisk = false
    /// Antes de este momento no se repite una renovación anticipada: si falló o la web sigue
    /// dando el mismo token, cada petición volvería a descargar la página.
    private var earliestEarlyRenewal = Date.distantPast
    private var renewal: Task<WebToken, any Error>?

    public init(
        cacheFile: URL,
        session: URLSession = MusicAPIClient.defaultSession,
        page: URL = URL(string: "https://music.apple.com/")!,
        renewalMargin: TimeInterval = 24 * 3600,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.cacheFile = cacheFile
        self.session = session
        self.page = page
        self.renewalMargin = renewalMargin
        self.now = now
    }

    public func developerToken(replacing rejected: String? = nil) async throws -> String {
        if !hasReadDisk {
            hasReadDisk = true
            current = readDisk()
        }
        // Si varias peticiones reciben un 401 a la vez, solo la primera renueva: las demás ven
        // que el token vigente ya no es el que les rechazaron.
        guard let current, current.token != rejected, current.expiration > now() else { return try await refresh() }
        let date = now()
        if current.expiration.timeIntervalSince(date) >= renewalMargin || date < earliestEarlyRenewal { return current.token }
        earliestEarlyRenewal = date.addingTimeInterval(3600)
        // Aún vale: si la renovación falla, se sigue usando.
        do { return try await refresh() } catch { return current.token }
    }

    /// Descarga un token nuevo aunque el actual valga. Las llamadas simultáneas comparten descarga.
    @discardableResult
    public func refresh() async throws -> String {
        if let renewal { return try await renewal.value.token }
        let task = Task { [session, page, now] in try await Self.download(from: page, session: session, now: now()) }
        renewal = task
        defer { renewal = nil }
        let token = try await task.value
        current = token
        writeDisk(token)
        return token.token
    }

    private func readDisk() -> WebToken? {
        guard let data = try? Data(contentsOf: cacheFile), let stored = try? JSONDecoder().decode(StoredToken.self, from: data) else { return nil }
        return WebToken(stored.token)
    }

    /// Si no se puede guardar, el token sigue sirviendo en memoria.
    private func writeDisk(_ token: WebToken) {
        guard let data = try? JSONEncoder().encode(StoredToken(token: token.token)) else { return }
        let files = FileManager.default
        try? files.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cacheFile, options: .atomic)
        try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cacheFile.path)
    }

    private static func download(from page: URL, session: URLSession, now: Date) async throws -> WebToken {
        let interval = Metrics.begin("api.developerToken")
        defer { interval.end() }
        let html = try await get(page, session: session)
        guard let path = WebToken.scriptPath(in: html), let script = URL(string: path, relativeTo: page) else { throw DeveloperTokenError.scriptNotFound }
        guard let token = WebToken.best(in: try await get(script, session: session), now: now) else { throw DeveloperTokenError.tokenNotFound }
        return token
    }

    private static func get(_ url: URL, session: URLSession) async throws -> Data {
        do {
            let (data, response) = try await session.data(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw DeveloperTokenError.http(status: status) }
            return data
        } catch let error as URLError {
            throw DeveloperTokenError.transport(error.code)
        }
    }
}

/// JWT de la web con lo que se lee de él. No se comprueba la firma: eso lo hace el servidor.
struct WebToken: Sendable {
    let token: String
    let expiration: Date
    let issuer: String?

    init?(_ token: String) {
        struct Claims: Decodable { let exp: Double; let iss: String? }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ $0.count >= 20 }), parts[0].hasPrefix("eyJ"), parts[1].hasPrefix("eyJ") else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload), let claims = try? JSONDecoder().decode(Claims.self, from: data) else { return nil }
        self.token = token
        expiration = Date(timeIntervalSince1970: claims.exp)
        issuer = claims.iss
    }

    /// El script lleva varios tokens de servicios distintos y no todos valen para la API de
    /// música. Se prefiere el del reproductor web; si algún día cambia de nombre, el primero.
    static func best(in script: Data, now: Date) -> WebToken? {
        let valid = candidates(in: script).filter { $0.expiration > now }
        return valid.first { $0.issuer == "AMPWebPlay" } ?? valid.first
    }

    /// Busca sobre los bytes: el script ronda 1 MB y convertirlo a `String` duplicaría la memoria.
    static func candidates(in script: Data) -> [WebToken] {
        var found: [WebToken] = []
        var position = script.startIndex
        while let start = script.range(of: Data("eyJ".utf8), in: position..<script.endIndex)?.lowerBound {
            let end = script[start...].firstIndex { !isTokenByte($0) } ?? script.endIndex
            if let token = WebToken(String(decoding: script[start..<end], as: UTF8.self)) { found.append(token) }
            position = end
        }
        return found
    }

    /// Ruta del script principal, p. ej. `/assets/index~a1b2c3.js`.
    static func scriptPath(in html: Data) -> String? {
        var position = html.startIndex
        while let start = html.range(of: Data("/assets/index".utf8), in: position..<html.endIndex)?.lowerBound {
            let end = html[start...].firstIndex { $0 == UInt8(ascii: "\"") || $0 == UInt8(ascii: "'") || $0 <= UInt8(ascii: " ") } ?? html.endIndex
            let path = String(decoding: html[start..<end], as: UTF8.self)
            if path.hasSuffix(".js"), !path.contains("legacy") { return path }
            position = end
        }
        return nil
    }

    private static func isTokenByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "_"), UInt8(ascii: "."): true
        default: false
        }
    }
}
