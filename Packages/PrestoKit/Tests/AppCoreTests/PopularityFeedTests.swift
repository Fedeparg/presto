import Foundation
import HTTPTestSupport
import LibrarySync
import LibraryTestSupport
import MusicAPI
import PrestoUI
import Store
import Testing
@testable import AppCore

// Everything against a made-up server: none of these tests goes online or touches an account.

/// The catalog album has four songs, and two stand out. The library has three of them, in another order and with other numbers, and one that
/// the catalog does not know.
private let album = Route.album(id: "l.1", library: true)
private let request = "/v1/catalog/es/albums/900/tracks"
private let key = PopularityFeed.cacheKey("900", storefront: "es")

private func answer() -> StubServer.Reply {
    func song(_ id: String, _ popularity: Double) -> [String: Any] { ["id": id, "type": "songs", "attributes": ["name": "x"], "meta": ["popularity": popularity]] }
    return .json(["data": [song("91", 1), song("92", 0.7), song("93", 0.71), song("94", 0.9)]])
}

/// The same songs, without saying how popular they are.
private func silence() -> StubServer.Reply {
    .json(["data": ["91", "92", "93", "94"].map { ["id": $0, "type": "songs", "attributes": ["name": "x"]] }])
}

@MainActor
private final class App {
    let store: LocalStore
    let stub: StubServer
    let service: LibraryService
    let pages: LivePageSource
    private var visits: [Task<Void, Never>] = []

    /// The same store in another `App` is another launch.
    init(store: LocalStore = .inMemory(), songs: [LibrarySongRecord]? = nil, catalogID: String? = "900", _ reply: @escaping @Sendable (Int) -> StubServer.Reply) async throws {
        self.store = store
        stub = StubServer { url, previous in url.path == request ? reply(previous) : .json(["data": []]) }
        try store.state.set(testContext, for: .apiContext)
        let access = makeAccess(stub, store: store)
        service = LibraryService(store: store.library, transport: LibraryTestSupport.FakeAppleMusic(.small()))
        pages = LivePageSource(access: access, cache: store.responses, library: service)
        try await save(songs ?? [song("i.3", "93", number: 1), song("i.1", "91", number: 2), song("i.2", "92", number: 3), song("i.own", nil, number: 4)], catalogID: catalogID)
    }

    func save(_ songs: [LibrarySongRecord], catalogID: String? = "900") async throws {
        try await store.library.write { transaction in
            try transaction.save([LibraryAlbumRecord(id: "l.1", title: "Costa", artist: "Ana", catalogID: catalogID)])
            try transaction.save(songs)
            for kind in LibraryKind.allCases { try transaction.updateSyncState(kind) { $0.isComplete = true } }
        }
    }

    var rows: [TrackRow] {
        guard case .detail(_, let rows, _) = pages.cachedState(for: album)?.content else { return [] }
        return rows
    }

    var dots: Set<String> { Set(rows.map(\.id).filter { pages.favorites?.isPopular(track: $0) == true }) }
    var asked: Int { stub.count(path: request) }

    /// Opens the page: from here on someone is looking, and its rows appear.
    func open() {
        let states = pages.states(for: album)
        visits.append(Task { for await _ in states {} })
        for (index, row) in rows.enumerated() { pages.loadFavorite(of: row, at: index, in: album) }
    }

    func leave() async {
        visits.forEach { $0.cancel() }
        visits = []
        await drain()
    }

    func isSaved() async -> Bool { await eventually { [store] in (try? store.responses.response(forKey: key)) != nil } }
}

private func song(_ id: String, _ catalogID: String?, number: Int) -> LibrarySongRecord {
    LibrarySongRecord(id: id, title: "Canción \(id)", artist: "Ana", albumID: "l.1", trackNumber: number, catalogID: catalogID)
}

@MainActor
@Suite("Popular songs in the albums of the library")
struct PopularityFeedTests {
    @Test func theFirstTimeThePageDoesNotWaitAndTheDotsComeLater() async throws {
        let gate = Gate()
        let app = try await App { _ in var reply = answer(); reply.gate = gate; return reply }
        let before = try #require(app.pages.cachedState(for: album))
        #expect(before.content?.trackTitles.count == 4 && !before.isRefreshing && app.asked == 0, "reading or hovering asks for nothing")
        app.open()
        #expect(await eventuallyOnMain { app.asked == 1 })
        #expect(app.dots.isEmpty)
        gate.open()
        // By identifier: neither the order nor the numbers are those of the catalog, and 94 is not in the library.
        #expect(await eventuallyOnMain { app.dots == ["i.1", "i.3"] })
        #expect(app.pages.cachedState(for: album) == before, "the page is the same: only the marks have changed")
        let url = try #require(app.stub.received.first { $0.path == request })
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.contains { $0.name == "meta[albums:tracks]" && $0.value == "popularity" } && query.contains { $0.name == "fields[songs]" && $0.value == "name" })
    }

    @Test func itIsAskedOnceHoweverManyTimesItIsOpened() async throws {
        let gate = Gate()
        let app = try await App { _ in var reply = answer(); reply.gate = gate; return reply }
        app.open()
        app.open()
        #expect(await eventuallyOnMain { app.asked == 1 })
        app.open()
        gate.open()
        #expect(await eventuallyOnMain { app.dots.count == 2 })
        await app.leave()
        app.open()
        await drain()
        #expect(app.asked == 1)
    }

    @Test func theNextLaunchHasThemFromTheFirstFrameAndAsksNothing() async throws {
        let first = try await App { _ in answer() }
        first.open()
        #expect(await first.isSaved())

        // Offline, too.
        let next = try await App(store: first.store) { _ in .offline }
        #expect(next.pages.cachedState(for: album) != nil)
        #expect(next.dots == ["i.1", "i.3"], "without waiting for anything")
        next.open()
        await drain()
        #expect(next.asked == 0)
    }

    @Test func afterAWeekItIsAskedAgainAndTheOldOnesStayMeanwhile() async throws {
        let store = LocalStore.inMemory()
        try await store.responses.store(Data(#"["92"]"#.utf8), forKey: key, fetchedAt: Date(timeIntervalSinceNow: -8 * 86400))
        let gate = Gate()
        let app = try await App(store: store) { _ in var reply = answer(); reply.gate = gate; return reply }
        app.open()
        #expect(app.dots == ["i.2"])
        #expect(await eventuallyOnMain { app.asked == 1 })
        gate.open()
        #expect(await eventuallyOnMain { app.dots == ["i.1", "i.3"] }, "the one that no longer stands out loses it")
    }

    /// The parameter is not documented: it can stop working without warning.
    @Test func ifAppleNoLongerSaysItTheOldOnesStay() async throws {
        let store = LocalStore.inMemory(), old = Date(timeIntervalSinceNow: -8 * 86400)
        try await store.responses.store(Data(#"["92"]"#.utf8), forKey: key, fetchedAt: old)
        let app = try await App(store: store) { _ in silence() }
        app.open()
        #expect(await eventually { ((try? store.responses.response(forKey: key))?.age ?? .infinity) < 86400 }, "asked, and not again for a week")
        #expect(app.dots == ["i.2"] && app.asked == 1)
        let next = try await App(store: store) { _ in silence() }
        next.open()
        await drain()
        #expect(next.dots == ["i.2"] && next.asked == 0)
    }

    /// An album of which it is never said does not ask again and again.
    @Test func anAlbumWhoseSongsHaveNoValueIsAskedOnce() async throws {
        let app = try await App { _ in silence() }
        app.open()
        #expect(await app.isSaved())
        await app.leave()
        app.open()
        await drain()
        #expect(app.asked == 1 && app.dots.isEmpty)
        let next = try await App(store: app.store) { _ in silence() }
        next.open()
        await drain()
        #expect(next.asked == 0)
    }

    @Test func withoutNetworkNothingIsShownNorAskedAgainWithEachRow() async throws {
        let app = try await App { _ in .offline }
        app.open()
        #expect(await eventuallyOnMain { app.asked == 1 && app.stub.hasSettled(request) })
        await drain()
        app.open()
        await drain()
        #expect(app.asked == 1 && app.dots.isEmpty && app.rows.count == 4)
        #expect(app.pages.cachedState(for: album)?.errorMessage == nil, "it is not worth a notice")
        #expect(try app.store.responses.response(forKey: key) == nil)
    }

    @Test func anAnswerWithAnErrorIsNotRepeatedEither() async throws {
        let app = try await App { _ in .init(status: 500) }
        app.open()
        #expect(await eventuallyOnMain { app.asked == 1 && app.stub.hasSettled(request) })
        await drain()
        app.open()
        await drain()
        #expect(app.asked == 1 && app.dots.isEmpty)
    }

    /// Withdrawn from the catalog: that is an answer.
    @Test func anAlbumTheCatalogNoLongerHasIsNotAskedForInTheNextLaunch() async throws {
        let app = try await App { _ in .init(status: 404) }
        app.open()
        #expect(await app.isSaved())
        let next = try await App(store: app.store) { _ in answer() }
        next.open()
        await drain()
        #expect(next.asked == 0 && next.dots.isEmpty)
    }

    @Test func musicThatIsNotInTheCatalogAsksNothing() async throws {
        let uploaded = try await App(songs: [song("i.1", nil, number: 1)], catalogID: nil) { _ in answer() }
        let unmatched = try await App(songs: [song("i.1", nil, number: 1)]) { _ in answer() }
        for app in [uploaded, unmatched] {
            app.open()
            await drain()
            #expect(app.rows.count == 1 && app.asked == 0 && app.dots.isEmpty)
        }
    }

    @Test func aSongAddedLaterGetsItsDotWithoutAsking() async throws {
        let app = try await App(songs: [song("i.1", "91", number: 1)]) { _ in answer() }
        app.open()
        #expect(await eventuallyOnMain { app.dots == ["i.1"] })
        try await app.save([song("i.4", "94", number: 4)])
        app.service.onChange?([.songs])
        #expect(await eventuallyOnMain { app.dots == ["i.1", "i.4"] })
        #expect(app.asked == 1)
    }

    /// The page is read again while Apple answers: the dots go in the rows there are now.
    @Test func aSongAddedBeforeTheAnswerGetsItsDotToo() async throws {
        let gate = Gate()
        let app = try await App(songs: [song("i.1", "91", number: 1)]) { _ in var reply = answer(); reply.gate = gate; return reply }
        app.open()
        #expect(await eventuallyOnMain { app.asked == 1 })
        try await app.save([song("i.4", "94", number: 4)])
        app.service.onChange?([.songs])
        #expect(await eventuallyOnMain { app.rows.count == 2 })
        gate.open()
        #expect(await eventuallyOnMain { app.dots == ["i.1", "i.4"] })
    }

    /// The page keeps what it read when it was opened for the first time.
    @Test func goingBackToThePageDoesNotBringTheOldOnesBack() async throws {
        let store = LocalStore.inMemory()
        try await store.responses.store(Data(#"["92"]"#.utf8), forKey: key, fetchedAt: Date(timeIntervalSinceNow: -8 * 86400))
        let app = try await App(store: store) { _ in answer() }
        app.open()
        #expect(await eventuallyOnMain { app.dots == ["i.1", "i.3"] })
        await app.leave()
        app.open()
        #expect(app.dots == ["i.1", "i.3"])
    }

    /// The answer does not touch what is on screen by then, and serves for the next time.
    @Test func leavingBeforeTheAnswerKeepsItForTheNextTime() async throws {
        let gate = Gate()
        let app = try await App { _ in var reply = answer(); reply.gate = gate; return reply }
        app.open()
        #expect(await eventuallyOnMain { app.asked == 1 })
        await app.leave()
        gate.open()
        #expect(await app.isSaved())
        #expect(app.dots == ["i.1", "i.3"])
        app.open()
        await drain()
        #expect(app.asked == 1)
    }

    /// An account without a personal station is in doubt at every launch: its library stays, and so do the dots.
    @Test func theyStayWhenItIsNotKnownWhoseTheAccountIs() async throws {
        let first = try await App { _ in answer() }
        first.open()
        #expect(await first.isSaved())
        for _ in 0..<2 {
            let next = try await App(store: first.store) { _ in .offline }
            next.open()
            await next.service.willForgetAccount?(.unknown(isNewToken: false))
            await next.service.didForgetAccount?(.unknown(isNewToken: false))
            #expect(await eventuallyOnMain { next.dots == ["i.1", "i.3"] })
            await drain()
            #expect(next.asked == 0)
        }
    }

    @Test(arguments: [LibraryService.AccountChange.closed, .another, .unknown(isNewToken: true)])
    func withAnotherAccountTheyAreErased(_ change: LibraryService.AccountChange) async throws {
        let app = try await App { _ in answer() }
        app.open()
        #expect(await app.isSaved())
        await app.leave()
        await app.service.willForgetAccount?(change)
        #expect(try app.store.responses.response(forKey: key) == nil)
    }

    /// What was asked before erasing is not kept after it, even if nobody has cancelled it yet.
    @Test func anAnswerThatArrivesBetweenTheErasingAndTheResetIsNotKept() async throws {
        let gate = Gate()
        let app = try await App { _ in var reply = answer(); reply.gate = gate; return reply }
        app.open()
        #expect(await eventuallyOnMain { app.asked == 1 })
        await app.service.willForgetAccount?(.another)
        gate.open()
        #expect(await eventuallyOnMain { !app.dots.isEmpty }, "it has arrived")
        await drain()
        #expect(try app.store.responses.response(forKey: key) == nil)
    }

    /// The library of the earlier account is still there for a moment.
    @Test func anAlbumOpenedInTheMiddleOfAnAccountSwitchLeavesNothing() async throws {
        let app = try await App { _ in answer() }
        await app.service.willForgetAccount?(.another)
        app.open()
        #expect(await app.isSaved())
        await app.leave()
        await app.service.didForgetAccount?(.another)
        #expect(try app.store.responses.response(forKey: key) == nil)
    }

    /// Not in the catalog of the earlier country, for example: that says nothing of this one.
    @Test func inAnotherCountryTheyAreAskedAgain() async throws {
        let store = LocalStore.inMemory()
        try await store.responses.store(Data("[]".utf8), forKey: PopularityFeed.cacheKey("900", storefront: "pt"))
        let app = try await App(store: store) { _ in answer() }
        app.open()
        #expect(await eventuallyOnMain { app.dots == ["i.1", "i.3"] })
    }

    @Test func closingTheSessionForgetsThem() async throws {
        let app = try await App { _ in answer() }
        app.open()
        #expect(await app.isSaved())
        await app.service.willForgetAccount?(.closed)
        await app.service.didForgetAccount?(.closed)
        #expect(app.pages.favorites?.isPopular(track: "i.1") == false)
        #expect(try app.store.responses.response(forKey: key) == nil)
    }

    @Test func whatWasAskedBeforeClosingTheSessionIsNotKept() async throws {
        let gate = Gate()
        let app = try await App { _ in var reply = answer(); reply.gate = gate; return reply }
        app.open()
        #expect(await eventuallyOnMain { app.asked == 1 })
        await app.leave()
        await app.service.willForgetAccount?(.closed)
        await app.service.didForgetAccount?(.closed)
        gate.open()
        #expect(await eventuallyOnMain { app.stub.hasSettled(request) })
        await drain()
        #expect(app.pages.favorites?.isPopular(track: "i.1") == false)
        #expect(try app.store.responses.response(forKey: key) == nil)
    }
}
