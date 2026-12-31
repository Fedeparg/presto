import Foundation
import Network
import Synchronization
import Testing
@testable import MusicAPI

private struct Tokens: DeveloperTokenProviding, UserTokenProviding {
    func developerToken(replacing rejected: String?) async throws -> String { "app-de-mentira" }
    func userToken(developerToken: String, forceRefresh: Bool) async throws -> String { "cuenta-de-mentira" }
}

/// Un servidor HTTP mínimo que solo escucha en este Mac: contesta lo que se le diga y apunta lo que le llega.
private final class LocalServer: Sendable {
    private let listener: NWListener
    private let heads = Mutex<[String]>([])

    var received: [String] { heads.withLock { $0 } }
    var port: UInt16 { listener.port?.rawValue ?? 0 }

    /// - Parameter answer: dada la primera línea de la petición, la línea de estado y la cabecera `Location`.
    init(_ answer: @escaping @Sendable (_ requestLine: String) -> (status: String, location: String?)) async throws {
        let parameters = NWParameters.tcp
        // Solo en el propio Mac: escuchar en todas las interfaces haría saltar el aviso del cortafuegos.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            guard let server = self else { return }
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let head = String(decoding: data ?? Data(), as: UTF8.self)
                server.heads.withLock { $0.append(head) }
                let reply = answer(String(head.prefix { $0 != "\r" && $0 != "\r\n" }))
                let body = #"{"data":[{"id":"es","type":"storefronts","attributes":{"defaultLanguageTag":"es-ES","supportedLanguageTags":["es-ES"],"name":"España"}}]}"#
                let location = reply.location.map { "Location: \($0)\r\n" } ?? ""
                let text = "HTTP/1.1 \(reply.status)\r\n\(location)Content-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        let listener = listener
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, any Error>) in
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: listener.stateUpdateHandler = nil; ready.resume()
                case .failed(let error): listener.stateUpdateHandler = nil; ready.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: .global())
        }
    }

    func stop() { listener.cancel() }
}

@Suite("Redirecciones")
struct RedirectTests {
    private func client(_ server: LocalServer) -> MusicAPIClient {
        MusicAPIClient(
            developerTokens: Tokens(), userTokens: Tokens(), baseURL: URL(string: "http://127.0.0.1:\(server.port)")!,
            retryPolicy: RetryPolicy(rateLimitRetries: 0, transientRetries: 0)
        )
    }

    @Test("A otro servidor no se le sigue: el token de la cuenta no sale de donde se envió")
    func otherHost() async throws {
        let thief = try await LocalServer { _ in ("200 OK", nil) }
        let port = thief.port
        let api = try await LocalServer { _ in ("302 Found", "http://localhost:\(port)/robo") }
        defer { api.stop(); thief.stop() }
        await #expect(throws: MusicAPIError.self) { try await client(api).fetch(.userStorefront) }
        #expect(api.received.count == 1)
        #expect(thief.received.isEmpty, "ha llegado: \(thief.received)")
    }

    @Test("Dentro del mismo servidor se sigue")
    func sameOrigin() async throws {
        let api = try await LocalServer { line in line.contains("/otra") ? ("200 OK", nil) : ("302 Found", "/otra") }
        defer { api.stop() }
        #expect(try await client(api).fetch(.userStorefront).data.first?.id == "es")
        #expect(api.received.count == 2)
        #expect(api.received.last?.contains("cuenta-de-mentira") == true)
    }

    @Test("Qué destinos valen", arguments: [
        ("https://amp-api.music.apple.com/v1/otra", true),
        ("https://api.music.apple.com/v1", true),
        ("https://apple.com/", true),
        ("http://amp-api.music.apple.com/v1", false),
        ("http://api.music.apple.com/v1", false),
        ("https://apple.com.example.test/", false),
        ("https://notapple.com/", false),
        ("https://example.test/?host=apple.com", false),
        ("file:///tmp/a", false),
    ])
    func destinations(target: String, isFollowed: Bool) throws {
        let origin = try #require(URL(string: "https://amp-api.music.apple.com/v1/me/storefront"))
        #expect(RedirectGuard.follows(try #require(URL(string: target)), from: origin) == isFollowed)
    }
}
