import Foundation
import LibraryTestSupport
import MusicAPI
import Store
import Synchronization
import Testing
@testable import LibrarySync

@Suite struct ConcurrencyTests {
    // MARK: Una sola a la vez

    @Test func simultaneousSyncsAreOne() async throws {
        let fixture = SyncFixture(.realSize, delay: .milliseconds(1))
        let log = EventLog(fixture.sync)
        let summaries = try await withThrowingTaskGroup(of: LibrarySyncSummary.self) { group in
            for _ in 0..<5 { group.addTask { [sync = fixture.sync] in try await sync.sync() } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(summaries.count == 5 && Set(summaries).count == 1)
        #expect(fixture.server.requestCount == 129)
        #expect(try await log.all().count { if case .started = $0 { true } else { false } } == 1)
        try fixture.checkMatchesServer()
    }

    @Test func fullSyncWaitsForTheRunningOne() async throws {
        let fixture = SyncFixture(.small(), delay: .milliseconds(3))
        let sync = fixture.sync
        async let changes = sync.sync()
        while fixture.server.requestCount == 0 { try await Task.sleep(for: .milliseconds(1)) }
        async let full = sync.sync(.full)
        #expect(try await changes.isInitial)
        #expect(try await !full.isInitial)
        #expect(fixture.server.maximumActive <= 4)
    }

    /// Que uno deje de esperar no le quita la sincronización a los demás.
    @Test func cancellingOneWaiterDoesNotStopTheRest() async throws {
        let fixture = SyncFixture(.realSize, delay: .milliseconds(2))
        let sync = fixture.sync
        let first = Task { try await sync.sync() }
        while fixture.server.requestCount == 0 { try await Task.sleep(for: .milliseconds(1)) }
        let second = Task { try await sync.sync() }
        try await Task.sleep(for: .milliseconds(20))
        first.cancel()
        #expect(try await second.value.isInitial)
        try fixture.checkMatchesServer()
    }

    /// Pedir una sincronización justo al cancelar la anterior no hereda la cancelación.
    @Test func newSyncAfterCancelling() async throws {
        let fixture = SyncFixture(.realSize, delay: .milliseconds(2))
        let sync = fixture.sync
        let first = Task { try await sync.sync() }
        while fixture.server.requestCount < 10 { try await Task.sleep(for: .milliseconds(1)) }
        first.cancel()
        try await sync.sync()
        await #expect(throws: CancellationError.self) { try await first.value }
        try fixture.checkMatchesServer()
    }

    @Test func cancelStopsEverythingPromptly() async throws {
        let fixture = SyncFixture(.realSize, delay: .seconds(20))
        let sync = fixture.sync
        let running = Task { try await sync.sync() }, playlist = Task { try await sync.refreshPlaylist(id: "p.100") }
        while fixture.server.requestCount < 2 { try await Task.sleep(for: .milliseconds(1)) }
        let start = ContinuousClock.now
        await sync.cancel()
        #expect(start.duration(to: .now) < .seconds(5))
        await #expect(throws: CancellationError.self) { try await running.value }
        await #expect(throws: CancellationError.self) { try await playlist.value }
    }

    @Test func samePlaylistIsReadOnce() async throws {
        let fixture = SyncFixture(.realSize, delay: .milliseconds(5))
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<4 { group.addTask { [sync = fixture.sync] in try await sync.refreshPlaylist(id: "p.103") } }
            try await group.waitForAll()
        }
        #expect(fixture.server.requestCount == 5)
        #expect(try fixture.library.tracks(ofPlaylist: "p.103").count == 420)
    }

    @Test func keepUpdatedRepeatsAndSurvivesFailures() async throws {
        let fixture = SyncFixture(.small())
        fixture.server.intercept { _, index in if index == 0 { throw MusicAPIError.http(status: 500, detail: nil) } else { nil } }
        let task = Task { [sync = fixture.sync] in await sync.keepUpdated(every: .milliseconds(20), retryAfter: .milliseconds(5)) }
        while try fixture.library.count(of: .songs(.title)) < 250 { try await Task.sleep(for: .milliseconds(5)) }
        fixture.server.change { $0.addAlbum(2_000, songs: 4) }
        while try fixture.library.count(of: .songs(.title)) < 254 { try await Task.sleep(for: .milliseconds(5)) }
        task.cancel()
        await task.value
    }

    @Test func keepUpdatedDoesNotReadUntilItsPreparationSucceeds() async throws {
        let fixture = SyncFixture(.small())
        let attempts = Mutex(0)
        let task = Task { [sync = fixture.sync, server = fixture.server] in
            await sync.keepUpdated(every: .seconds(60), retryAfter: .milliseconds(5)) {
                let attempt = attempts.withLock { $0 += 1; return $0 }
                #expect(server.requestCount == 0)
                if attempt < 3 { throw MusicAPIError.transport(URLError(.notConnectedToInternet)) }
            }
        }
        while try !fixture.library.isComplete([.songs]) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(attempts.withLock { $0 } == 3)
        task.cancel()
        await task.value
    }

    @Test func keepUpdatedWaitsTheWholeIntervalWhenRateLimited() async throws {
        let fixture = SyncFixture(.small())
        fixture.server.intercept { _, _ in throw MusicAPIError.rateLimited(retryAfter: nil) }
        let task = Task { [sync = fixture.sync] in await sync.keepUpdated(every: .seconds(60), retryAfter: .milliseconds(1)) }
        while fixture.server.requestCount == 0 { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(100))
        let requests = fixture.server.requestCount
        try await Task.sleep(for: .milliseconds(100))
        #expect(fixture.server.requestCount == requests)
        task.cancel()
        await task.value
    }

    @Test func eventStreamEndsWithTheSynchronizer() async throws {
        let server = FakeAppleMusic(.small())
        let store = LocalStore.inMemory()
        var sync: LibrarySynchronizer? = LibrarySynchronizer(library: store.library, transport: server)
        let stream = try #require(sync).events()
        sync = nil
        for await _ in stream {}
    }

    // MARK: Errores de cuenta

    @Test(arguments: [AuthorizationFailure.userToken, .developerToken, .subscription])
    func authorizationErrorsArePassedOnAndDeleteNothing(_ failure: AuthorizationFailure) async throws {
        let fixture = SyncFixture(.small())
        try await fixture.sync.sync()
        fixture.server.change { $0 = .init() }
        fixture.server.intercept { _, _ in throw MusicAPIError.unauthorized(failure, nil) }
        for mode in [LibrarySynchronizer.Mode.changes, .full] {
            await #expect { try await fixture.sync.sync(mode) } throws: { if case MusicAPIError.unauthorized(failure, _) = $0 { true } else { false } }
        }
        await #expect(throws: MusicAPIError.self) { try await fixture.sync.refreshPlaylist(id: "p.1", always: true) }
        #expect(try fixture.library.count(of: .songs(.title)) == 250)
        #expect(try fixture.library.tracks(ofPlaylist: "p.2").count == 230)
        #expect(try fixture.library.playlistTree().count == 3)
    }

    // MARK: Cambio de cuenta

    @Test func changingAccountDuringASync() async throws {
        let fixture = SyncFixture(.realSize, delay: .milliseconds(2))
        let sync = fixture.sync
        try await sync.useAccount("uno")
        let running = Task { try await sync.sync() }
        while try fixture.library.count(of: .songs(.title)) == 0 { try await Task.sleep(for: .milliseconds(1)) }
        #expect(try await sync.useAccount("uno") == false)
        #expect(try await sync.useAccount("dos"))
        await #expect(throws: CancellationError.self) { try await running.value }
        #expect(try fixture.library.albums().isEmpty && fixture.library.songs().isEmpty && fixture.library.playlistTree().isEmpty)
        #expect(try fixture.library.accountID() == "dos")

        fixture.server.change { $0 = .small() }
        #expect(try await sync.sync().isInitial)
        try fixture.checkMatchesServer()
    }

    /// Aunque alguien vacíe la biblioteca por su cuenta, lo de antes no puede volver a escribirse.
    @Test func emptyingTheStoreDirectlyStopsTheSync() async throws {
        let fixture = SyncFixture(.realSize, delay: .milliseconds(2))
        let sync = fixture.sync
        let running = Task { try await sync.sync() }
        while try fixture.library.count(of: .songs(.title)) == 0 { try await Task.sleep(for: .milliseconds(1)) }
        try await fixture.library.useAccount("otra")
        await #expect(throws: CancellationError.self) { try await running.value }
        #expect(try fixture.library.songs().isEmpty)
    }

    // MARK: Cliente de verdad

    /// `MusicAPIClient` sirve de transporte tal cual, y sus errores llegan sin cambiar.
    @Test func worksWithTheRealClient() async throws {
        let server = FakeAppleMusic(.small())
        let session = StubProtocol.session { url in
            var path = url.path(percentEncoded: true)
            if let query = url.query(percentEncoded: true) { path += "?" + query }
            return (200, try! await server.data(for: APIRequest<Page<Resource>>(relativeURL: path)!))
        }
        let client = MusicAPIClient(developerTokens: FakeTokens(), userTokens: FakeTokens(), storefront: "es", language: "es-ES", session: session)
        let library = LocalStore.inMemory().library
        try await LibrarySynchronizer(library: library, transport: client).sync()
        #expect(try library.count(of: .songs(.title)) == 250)
        #expect(try library.tracks(ofPlaylist: "p.2").count == 230)
        #expect(try library.album(id: "l.a1")?.catalogID == "91")
        // El idioma va en todas las peticiones; el resto llega como se pide a la API.
        #expect(server.takeRequests().allSatisfy { $0.contains("l=es-ES") })

        let forbidden = StubProtocol.session { _ in (403, Data(#"{"errors":[{"code":"40300","title":"Forbidden","detail":"An active subscription is required"}]}"#.utf8)) }
        let rejected = MusicAPIClient(developerTokens: FakeTokens(), userTokens: FakeTokens(), storefront: "es", session: forbidden)
        await #expect { try await LibrarySynchronizer(library: library, transport: rejected).sync() } throws: {
            if case MusicAPIError.unauthorized(.subscription, _) = $0 { true } else { false }
        }
        #expect(try library.count(of: .songs(.title)) == 250)
    }
}

private struct FakeTokens: DeveloperTokenProviding, UserTokenProviding {
    func developerToken(replacing rejected: String?) async throws -> String { "app" }
    func userToken(developerToken: String, forceRefresh: Bool) async throws -> String { "user" }
}

/// Contesta a una `URLSession` sin red.
private final class StubProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URL) async -> (status: Int, body: Data)
    private static let header = "X-Stub"
    private static let handlers = Mutex<[String: Handler]>([:])

    static func session(_ handler: @escaping Handler) -> URLSession {
        let id = UUID().uuidString
        handlers.withLock { $0[id] = handler }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        configuration.httpAdditionalHeaders = [header: id]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let handler = Self.handlers.withLock { $0[request.value(forHTTPHeaderField: Self.header) ?? ""] }!
        let url = request.url!
        #expect(request.httpMethod == "GET")
        Task { @Sendable [self] in
            let reply = await handler(url)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply.body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}
