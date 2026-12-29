import Foundation
import Synchronization
import Testing
@testable import MusicAPI

@Suite struct DeveloperTokenTests {
    private static let day: TimeInterval = 86400

    private let file = FileManager.default.temporaryDirectory.appending(path: "presto-tests-\(UUID().uuidString)/token.json")

    /// Web de mentira: la portada apunta a un script distinto en cada descarga, con el token que toque.
    private func web(delay: TimeInterval = 0, tokens: [String]) -> StubServer {
        StubServer { request, previous in
            if request.url?.path == "/" || request.url?.path == "" {
                return .init(body: Data(#"<link href="/assets/index-legacy~zz.js"><script type="module" src="/assets/index~\#(previous).js"></script>"#.utf8), delay: delay)
            }
            let number = Int(request.url!.lastPathComponent.dropFirst("index~".count).dropLast(".js".count)) ?? 0
            return .init(body: Data(#"var a="eyJcorto.eyJno.x",b="\#(tokens[min(number, tokens.count - 1)])";"#.utf8))
        }
    }

    private func provider(_ server: StubServer, now: @escaping @Sendable () -> Date = { Date() }) -> WebDeveloperTokenProvider {
        WebDeveloperTokenProvider(cacheFile: file, session: server.session, page: URL(string: "https://music.example.com/")!, now: now)
    }

    @Test func firstUseDownloadsAndSaves() async throws {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let token = fakeJWT(expiresIn: 70 * Self.day)
        let server = web(tokens: [token])
        let provider = provider(server)
        #expect(try await provider.developerToken() == token)
        #expect(try await provider.developerToken() == token)
        #expect(server.received.count == 2)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)

        // Otro arranque: sale del disco, sin red.
        let offline = StubServer { _, _ in .init(failure: .notConnectedToInternet) }
        #expect(try await self.provider(offline).developerToken() == token)
        #expect(offline.received.isEmpty)
    }

    @Test func renewsNearExpiration() async throws {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let old = fakeJWT(expiresIn: 3 * Self.day, serial: 1), new = fakeJWT(expiresIn: 70 * Self.day, serial: 2)
        let server = web(tokens: [old, new])
        #expect(try await provider(server).developerToken() == old)
        let later = provider(server, now: { Date().addingTimeInterval(2.5 * Self.day) })
        #expect(try await later.developerToken() == new)
    }

    @Test func keepsValidTokenIfEarlyRenewalFails() async throws {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let token = fakeJWT(expiresIn: 3600)
        #expect(try await provider(web(tokens: [token])).developerToken() == token)
        let offline = StubServer { _, _ in .init(failure: .notConnectedToInternet) }
        let provider = provider(offline)
        #expect(try await provider.developerToken() == token)
        #expect(try await provider.developerToken() == token)
        #expect(offline.received.count == 1, "no debe insistir en cada petición")
    }

    @Test func expiredTokenIsNeverUsed() async throws {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        #expect(try await !provider(web(tokens: [fakeJWT(expiresIn: 3600)])).developerToken().isEmpty)
        let offline = StubServer { _, _ in .init(failure: .notConnectedToInternet) }
        let provider = provider(offline, now: { Date().addingTimeInterval(7200) })
        await #expect(throws: DeveloperTokenError.transport(.notConnectedToInternet)) { try await provider.developerToken() }
    }

    @Test func forcedRenewal() async throws {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let tokens = (0..<3).map { fakeJWT(expiresIn: 70 * Self.day, serial: $0) }
        let provider = provider(web(tokens: tokens))
        #expect(try await provider.developerToken() == tokens[0])
        #expect(try await provider.refresh() == tokens[1])
        // Rechazar uno que ya no es el vigente no descarga nada.
        #expect(try await provider.developerToken(replacing: tokens[0]) == tokens[1])
        #expect(try await provider.developerToken(replacing: tokens[1]) == tokens[2])
    }

    @Test func simultaneousCallsShareOneDownload() async throws {
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let token = fakeJWT(expiresIn: 70 * Self.day)
        let server = web(delay: 0.1, tokens: [token])
        let provider = provider(server)
        try await withThrowingTaskGroup(of: String.self) { group in
            for index in 0..<20 { group.addTask { try await index.isMultiple(of: 2) ? provider.developerToken() : provider.refresh() } }
            for try await value in group { #expect(value == token) }
        }
        #expect(server.received.count == 2)
    }

    @Test func prefersTheWebPlayerToken() {
        let other = fakeJWT(expiresIn: 1000, issuer: "OTRO"), web = fakeJWT(expiresIn: 1000), expired = fakeJWT(expiresIn: -1)
        #expect(WebToken.best(in: Data("a='\(expired)';b='\(other)',c='\(web)'".utf8), now: Date())?.token == web)
        #expect(WebToken.best(in: Data("x\(other)".utf8), now: Date())?.token == other)
        #expect(WebToken.best(in: Data(expired.utf8), now: Date()) == nil)
    }

    @Test func reportsWhatIsMissing() async throws {
        let noScript = StubServer { _, _ in .init(body: Data("<html></html>".utf8)) }
        await #expect(throws: DeveloperTokenError.scriptNotFound) { try await provider(noScript).developerToken() }
        await #expect(throws: DeveloperTokenError.tokenNotFound) { try await provider(web(tokens: ["nada"])).developerToken() }
        let down = StubServer { _, _ in .init(status: 503) }
        await #expect(throws: DeveloperTokenError.http(status: 503)) { try await provider(down).developerToken() }
    }
}
