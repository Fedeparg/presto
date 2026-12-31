import Foundation
import Synchronization
import Testing
@testable import MusicAPI

@Suite struct ClientTests {
    private let app = FakeDeveloperTokens()
    private let user = FakeUserTokens()

    private func client(_ server: StubServer, storefront: String? = "es", language: String? = nil) -> MusicAPIClient {
        MusicAPIClient(
            developerTokens: app, userTokens: user, storefront: storefront, language: language, session: server.session,
            retryPolicy: RetryPolicy(rateLimitRetries: 2, transientRetries: 1, baseDelay: 0.01, maximumDelay: 5)
        )
    }

    private static func error(_ code: String, _ detail: String) -> Data {
        Data(#"{"errors":[{"id":"X","title":"Forbidden","detail":"\#(detail)","status":"403","code":"\#(code)"}]}"#.utf8)
    }

    @Test func sendsTheRightHeaders() async throws {
        let server = StubServer { _, _ in .init() }
        let client = client(server, language: "es-ES")
        _ = try await client.fetch(.librarySongs(limit: 5))
        _ = try await client.fetch(.catalogAlbum(id: "1", include: []))
        try #require(server.received.count == 2)
        let library = server.received[0], catalog = server.received[1]
        #expect(library.url?.absoluteString == "https://amp-api.music.apple.com/v1/me/library/songs?l=es-ES&limit=5")
        #expect(library.value(forHTTPHeaderField: "Authorization") == "Bearer app-0")
        #expect(library.value(forHTTPHeaderField: "Origin") == "https://music.apple.com")
        #expect(library.value(forHTTPHeaderField: "Music-User-Token") == "user-0")
        #expect(catalog.url?.absoluteString == "https://amp-api.music.apple.com/v1/catalog/es/albums/1?l=es-ES")
        #expect(catalog.value(forHTTPHeaderField: "Music-User-Token") == nil)
    }

    @Test func rawBytesDecodeApart() async throws {
        let body = try fixture("me-library-albums")
        let server = StubServer { _, _ in .init(body: body) }
        let request = APIRequest.libraryAlbums()
        let data = try await client(server).data(for: request)
        #expect(data == body)
        #expect(try request.decode(data).data.count == 2)
    }

    @Test func storefrontIsAskedOnce() async throws {
        let storefront = try fixture("me-storefront")
        let server = StubServer { request, _ in
            request.url?.path == "/v1/me/storefront" ? .init(body: storefront, delay: 0.05) : .init()
        }
        let client = client(server, storefront: nil)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<8 { group.addTask { _ = try await client.fetch(.catalogStation(id: "\(index)")) } }
            try await group.waitForAll()
        }
        #expect(server.received(path: "/v1/me/storefront").count == 1)
        #expect(server.received(path: "/v1/catalog/es/stations/3").count == 1)
        #expect(try await client.resolve(.catalogStation(id: "3")).cacheKey == "/v1/catalog/es/stations/3")
    }

    @Test func storefrontFailureIsNotRemembered() async throws {
        let storefront = try fixture("me-storefront")
        let server = StubServer { _, previous in previous == 0 ? .init(status: 404) : .init(body: storefront) }
        let client = client(server, storefront: nil)
        await #expect(throws: MusicAPIError.self) { try await client.storefront() }
        #expect(try await client.storefront() == "es")
    }

    @Test func renewsAppTokenOnceAfter401() async throws {
        let server = StubServer { request, _ in
            request.value(forHTTPHeaderField: "Authorization") == "Bearer app-0" ? .init(status: 401, body: Data()) : .init()
        }
        let client = client(server)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<6 { group.addTask { _ = try await client.fetch(.catalogStation(id: "\(index)")) } }
            try await group.waitForAll()
        }
        #expect(await app.renewals == 1)
    }

    @Test func givesUpAfterSecond401() async throws {
        let server = StubServer { _, _ in .init(status: 401, body: Data()) }
        await #expect { try await client(server).fetch(.catalogStation(id: "1")) } throws: { error in
            if case MusicAPIError.unauthorized(.developerToken, nil) = error { true } else { false }
        }
        #expect(server.received.count == 2)
    }

    @Test func renewsUserTokenOnceAfter403() async throws {
        let server = StubServer { request, _ in
            request.value(forHTTPHeaderField: "Music-User-Token") == "user-0" ? .init(status: 403, body: Self.error("40300", "Invalid authentication")) : .init()
        }
        _ = try await client(server).fetch(.librarySongs())
        #expect(await user.renewals == 1)
        #expect(await app.renewals == 0)

        let always = StubServer { _, _ in .init(status: 403, body: Self.error("40300", "Invalid authentication")) }
        await #expect { try await client(always).fetch(.librarySongs()) } throws: { error in
            if case MusicAPIError.unauthorized(.userToken, let detail) = error { detail?.code == "40300" } else { false }
        }
        #expect(always.received.count == 2)
    }

    /// Ninguno de los tokens de la web vale: es un rechazo de Apple, no que no haya token.
    @Test func everyAppTokenRejectedIsARefusal() async throws {
        struct Exhausted: DeveloperTokenProviding {
            func developerToken(replacing rejected: String?) throws -> String {
                if rejected != nil { throw DeveloperTokenError.rejected }
                return "app"
            }
        }
        let server = StubServer { _, _ in .init(status: 401) }
        let client = MusicAPIClient(developerTokens: Exhausted(), userTokens: user, storefront: "es", session: server.session)
        await #expect { try await client.fetch(.catalogStation(id: "1")) } throws: { error in
            if case MusicAPIError.unauthorized(.developerToken, _) = error { true } else { false }
        }
        #expect(server.received.count == 1)
    }

    /// Quien da los tokens puede contestar que no hay otro: repetir con el mismo solo gastaría otra petición.
    @Test func anUnchangedUserTokenIsNotTriedAgain() async throws {
        struct Stubborn: UserTokenProviding {
            func userToken(developerToken: String, forceRefresh: Bool) -> String { "siempre el mismo" }
        }
        let server = StubServer { _, _ in .init(status: 403, body: Self.error("40300", "Invalid authentication")) }
        let client = MusicAPIClient(developerTokens: app, userTokens: Stubborn(), storefront: "es", session: server.session)
        await #expect { try await client.fetch(.librarySongs()) } throws: { error in
            if case MusicAPIError.unauthorized(.userToken, let detail) = error { detail?.code == "40300" } else { false }
        }
        #expect(server.received.count == 1)
    }

    @Test func other403sAreNotRetried() async throws {
        let server = StubServer { request, _ in
            .init(status: 403, body: Self.error("40399", request.url!.path.hasPrefix("/v1/me") ? "An active subscription is required" : "No"))
        }
        await #expect { try await client(server).fetch(.librarySongs()) } throws: { error in
            if case MusicAPIError.unauthorized(.subscription, _) = error { true } else { false }
        }
        await #expect { try await client(server).fetch(.catalogStation(id: "1")) } throws: { error in
            if case MusicAPIError.unauthorized(.forbidden, _) = error { true } else { false }
        }
        #expect(server.received.count == 2)
    }

    @Test func waitsAndRetriesAfter429() async throws {
        let server = StubServer { _, previous in previous == 0 ? .init(status: 429, headers: ["Retry-After": "0.2"]) : .init() }
        let start = ContinuousClock.now
        _ = try await client(server).fetch(.catalogStation(id: "1"))
        #expect(start.duration(to: .now) >= .milliseconds(200))
        #expect(server.received.count == 2)
    }

    @Test func rateLimitRetriesAreBounded() async throws {
        let server = StubServer { _, _ in .init(status: 429) }
        await #expect { try await client(server).fetch(.catalogStation(id: "1")) } throws: { error in
            if case MusicAPIError.rateLimited(retryAfter: nil) = error { true } else { false }
        }
        #expect(server.received.count == 3)

        let long = StubServer { _, _ in .init(status: 429, headers: ["Retry-After": "600"]) }
        await #expect { try await client(long).fetch(.catalogStation(id: "1")) } throws: { error in
            if case MusicAPIError.rateLimited(retryAfter: 600) = error { true } else { false }
        }
        #expect(long.received.count == 1)
    }

    /// Una espera larga vale para todo el cliente: mientras dure, no sale ninguna otra petición.
    @Test func aLongRateLimitHoldsEveryOtherRequest() async throws {
        let server = StubServer { request, _ in
            request.url?.lastPathComponent == "1" ? .init(status: 429, headers: ["Retry-After": "600"]) : .init()
        }
        let client = client(server)
        await #expect(throws: MusicAPIError.self) { try await client.fetch(.catalogStation(id: "1")) }
        await #expect { try await client.fetch(.catalogStation(id: "2")) } throws: { error in
            if case MusicAPIError.rateLimited(let wait?) = error { wait > 0 && wait <= 600 } else { false }
        }
        #expect(server.received.count == 1)
    }

    /// Una corta se espera, y la otra petición sale después.
    @Test func aShortRateLimitDelaysTheOthers() async throws {
        let server = StubServer { request, _ in
            request.url?.lastPathComponent == "1" ? .init(status: 429, headers: ["Retry-After": "0.3"]) : .init()
        }
        let client = MusicAPIClient(developerTokens: app, userTokens: user, storefront: "es", session: server.session, retryPolicy: RetryPolicy(rateLimitRetries: 0, maximumDelay: 5))
        let start = ContinuousClock.now
        await #expect(throws: MusicAPIError.self) { try await client.fetch(.catalogStation(id: "1")) }
        _ = try await client.fetch(.catalogStation(id: "2"))
        #expect(start.duration(to: .now) >= .milliseconds(300))
        #expect(server.received.count == 2)
    }

    @Test func theRateLimitGateOpensOnTime() {
        let gate = RateLimitGate(), start = ContinuousClock.now
        #expect(gate.remaining(now: start) == nil)
        gate.hold(for: 60, now: start)
        gate.hold(for: 5, now: start)
        #expect(gate.remaining(now: start) == 60, "una espera corta no acorta la larga")
        #expect(gate.remaining(now: start + .seconds(45)) == 15)
        #expect(gate.remaining(now: start + .seconds(60)) == nil)
        gate.hold(for: 1e9, now: start)
        #expect(gate.remaining(now: start) == RateLimitGate.longestHold)
    }

    @Test func retryAfterAsDate() throws {
        let response = try #require(HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "Wed, 21 Oct 2026 07:28:00 GMT"]))
        #expect(MusicAPIClient.retryAfter(response, now: try #require(APIDate.timestamp("2026-10-21T07:27:30Z"))) == 30)
    }

    @Test func otherFailures() async throws {
        let missing = try fixture("error-not-found")
        let notFound = StubServer { _, _ in .init(status: 404, body: missing) }
        await #expect { try await client(notFound).fetch(.catalogStation(id: "1")) } throws: { error in
            if case MusicAPIError.http(status: 404, let detail) = error { detail?.code == "40400" } else { false }
        }
        let flaky = StubServer { _, previous in previous == 0 ? .init(status: 503) : .init() }
        _ = try await client(flaky).fetch(.catalogStation(id: "1"))
        let cut = StubServer { _, previous in previous == 0 ? .init(failure: .networkConnectionLost) : .init() }
        _ = try await client(cut).fetch(.catalogStation(id: "1"))
        let down = StubServer { _, _ in .init(status: 500) }
        await #expect(throws: MusicAPIError.self) { try await client(down).fetch(.catalogStation(id: "1")) }
        #expect(down.received.count == 2)
        let offline = StubServer { _, _ in .init(failure: .notConnectedToInternet) }
        await #expect { try await client(offline).fetch(.catalogStation(id: "1")) } throws: { error in
            if case MusicAPIError.transport(let error) = error { error.code == .notConnectedToInternet } else { false }
        }
        #expect(offline.received.count == 1)
    }

    @Test func revalidatesWithETag() async throws {
        let body = try fixture("catalog-station")
        let server = StubServer { request, _ in
            request.value(forHTTPHeaderField: "If-None-Match") == #"W/"uno""#
                ? .init(status: 304, headers: ["ETag": #"W/"uno""#], body: Data())
                : .init(headers: ["Etag": #"W/"uno""#], body: body)
        }
        let client = client(server)
        let request = APIRequest.catalogStation(id: "1")
        #expect(try await client.data(for: request, ifNoneMatch: nil) == .modified(body, etag: #"W/"uno""#))
        #expect(try await client.data(for: request, ifNoneMatch: #"W/"uno""#) == .notModified)
        #expect(try await client.data(for: request, ifNoneMatch: #"W/"viejo""#) == .modified(body, etag: #"W/"uno""#))
        // Sin `ETag` anterior no se manda la cabecera, y `data(for:)` sigue igual.
        #expect(try await client.data(for: request) == body)
        #expect(server.received.map { $0.value(forHTTPHeaderField: "If-None-Match") } == [nil, #"W/"uno""#, #"W/"viejo""#, nil])
    }

    @Test func revalidationKeepsTheETagWhenRetrying() async throws {
        let server = StubServer { request, previous in
            switch previous {
            case 0: .init(status: 503)
            case 1: .init(status: 401, body: Data())
            default: .init(status: 304, body: Data())
            }
        }
        #expect(try await client(server).data(for: .catalogStation(id: "1"), ifNoneMatch: "e") == .notModified)
        #expect(server.received.map { $0.value(forHTTPHeaderField: "If-None-Match") } == ["e", "e", "e"])
        #expect(await app.renewals == 1)
    }

    @Test func revalidationWithoutETagInTheResponse() async throws {
        let server = StubServer { _, _ in .init() }
        #expect(try await client(server).data(for: .catalogStation(id: "1"), ifNoneMatch: "e") == .modified(Data(#"{"data":[]}"#.utf8), etag: nil))
    }

    @Test func unexpected304IsAnError() async throws {
        let server = StubServer { _, _ in .init(status: 304, body: Data()) }
        for attempt in 0..<2 {
            await #expect {
                if attempt == 0 { _ = try await client(server).data(for: .catalogStation(id: "1")) }
                else { _ = try await client(server).data(for: .catalogStation(id: "1"), ifNoneMatch: nil) }
            } throws: { error in
                if case MusicAPIError.http(status: 304, _) = error { true } else { false }
            }
        }
    }

    @Test func personalStationSendsTheUserToken() async throws {
        let server = StubServer { _, _ in .init() }
        _ = try await client(server).fetch(.personalStation)
        #expect(server.received.first?.url?.path == "/v1/catalog/es/stations")
        #expect(server.received.first?.value(forHTTPHeaderField: "Music-User-Token") == "user-0")
    }

    @Test func libraryWithoutUserTokenProvider() async throws {
        let server = StubServer { _, _ in .init() }
        let client = MusicAPIClient(developerTokens: app, userTokens: nil, session: server.session)
        await #expect { try await client.fetch(.librarySongs()) } throws: { error in
            if case MusicAPIError.userTokenUnavailable(nil) = error { true } else { false }
        }
        #expect(server.received.isEmpty)
    }

    @Test(arguments: [StubServer.Reply(delay: 5), StubServer.Reply(status: 429, headers: ["Retry-After": "5"])])
    func cancellation(_ reply: StubServer.Reply) async throws {
        let server = StubServer { _, _ in reply }
        let client = client(server)
        let task = Task { try await client.fetch(.catalogStation(id: "1")) }
        while server.received.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(50))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(start.duration(to: .now) < .seconds(1))
    }

    @Test @MainActor func decodingStaysOffTheMainThread() async throws {
        let server = StubServer { _, _ in .init(body: Data(#"{"data":[{}]}"#.utf8)) }
        _ = try await client(server).fetch(APIRequest<Page<ThreadProbe>>(path: "/v1/x"))
        #expect(ThreadProbe.ranOnMain.withLock { $0 } == false)
    }
}

private struct ThreadProbe: Decodable, Sendable {
    static let ranOnMain = Mutex<Bool?>(nil)
    init(from decoder: any Decoder) { Self.ranOnMain.withLock { $0 = Thread.isMainThread } }
}
