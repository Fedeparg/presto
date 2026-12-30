import Foundation
import Synchronization
import Testing
@testable import MusicAPI

func fixture(_ name: String) throws -> Data {
    let folder = try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
    return try Data(contentsOf: folder.appendingPathComponent(name + ".json"))
}

/// Servidor de mentira. Cada uno tiene su propia sesión, así que los tests pueden ir en paralelo.
final class StubServer: Sendable {
    struct Reply: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data(#"{"data":[]}"#.utf8)
        var failure: URLError.Code?
        var delay: TimeInterval = 0
    }

    let session: URLSession
    private let id = UUID().uuidString
    private let requests = Mutex<[URLRequest]>([])
    private let handler: @Sendable (URLRequest, Int) -> Reply

    /// El manejador recibe la petición y cuántas iguales (misma ruta) hubo antes.
    init(_ handler: @escaping @Sendable (URLRequest, Int) -> Reply) {
        self.handler = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        configuration.httpAdditionalHeaders = [StubProtocol.header: id]
        session = URLSession(configuration: configuration)
        StubProtocol.servers.withLock { $0[id] = self }
    }

    var received: [URLRequest] { requests.withLock { $0 } }
    func received(path: String) -> [URLRequest] { received.filter { $0.url?.path == path } }

    fileprivate func reply(to request: URLRequest) -> Reply {
        let previous = requests.withLock { all in
            defer { all.append(request) }
            return all.count { $0.url?.path == request.url?.path }
        }
        return handler(request, previous)
    }
}

final class StubProtocol: URLProtocol, @unchecked Sendable {
    static let header = "X-Stub-Server"
    static let servers = Mutex<[String: StubServer]>([:])
    private let stopped = Mutex(false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { stopped.withLock { $0 = true } }

    override func startLoading() {
        let id = request.value(forHTTPHeaderField: Self.header) ?? ""
        guard let server = Self.servers.withLock({ $0[id] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let reply = server.reply(to: request)
        if reply.delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + reply.delay) { [self] in finish(reply) }
        } else {
            finish(reply)
        }
    }

    private func finish(_ reply: StubServer.Reply) {
        guard !stopped.withLock({ $0 }) else { return }
        if let failure = reply.failure {
            client?.urlProtocol(self, didFailWithError: URLError(failure))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// Token con la forma de los de Apple y firma falsa.
func fakeJWT(expiresIn seconds: TimeInterval, issuer: String = "AMPWebPlay", serial: Int = 0) -> String {
    func encode(_ json: String) -> String {
        Data(json.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    let expiration = Int(Date().timeIntervalSince1970 + seconds)
    return encode(#"{"alg":"ES256","typ":"JWT","kid":"FAKE"}"#) + "." + encode(#"{"iss":"\#(issuer)","exp":\#(expiration),"n":\#(serial)}"#) + "." + String(repeating: "f", count: 43)
}

/// Entrega `app-0` y pasa al siguiente número cada vez que le dicen que el actual no vale.
actor FakeDeveloperTokens: DeveloperTokenProviding {
    private(set) var renewals = 0
    func developerToken(replacing rejected: String?) -> String {
        if rejected == "app-\(renewals)" { renewals += 1 }
        return "app-\(renewals)"
    }
}

actor FakeUserTokens: UserTokenProviding {
    private(set) var renewals = 0
    func userToken(developerToken: String, forceRefresh: Bool) -> String {
        if forceRefresh { renewals += 1 }
        return "user-\(renewals)"
    }
}
