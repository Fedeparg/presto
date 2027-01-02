import Foundation
import MusicAPI
@testable import PrestoUI
import Store
import Synchronization
import Testing
@testable import AppCore

/// Servidor con Inicio, una lista de álbumes de dos páginas y un álbum, y un interruptor para dejarlo sin red.
final class FakeAppleMusic: Sendable {
    let offline = Shared(false)
    let homeTitle = Shared("Top Picks")
    let delay: TimeInterval
    let server: StubServer

    init(delay: TimeInterval = 0) {
        self.delay = delay
        let offline = offline, homeTitle = homeTitle
        server = StubServer { url, _ in
            if offline.withLock({ $0 }) { return .offline }
            var reply: StubServer.Reply
            switch url.path {
            case "/v1/me/storefront":
                reply = .json(Sample.storefront)
            case "/v1/me/recommendations":
                reply = .json(Sample.page([Sample.recommendation("rec-1", title: homeTitle.withLock { $0 }, contents: [Sample.album("100", library: false)])]))
            case "/v1/me/library/albums":
                let offset = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "offset" }?.value.flatMap(Int.init) ?? 0
                reply = .json(Sample.page([Sample.album("l.\(offset)")], next: offset < 2 ? "/v1/me/library/albums?offset=\(offset + 1)" : nil, total: 3))
            case "/v1/me/library/albums/l.1":
                reply = .json(Sample.page([Sample.album("l.1", name: "Disco", relationships: ["tracks": ["data": [Sample.song("i.1"), Sample.song("i.2")]]])]))
            case "/v1/me/library/albums/l.2":
                reply = .json(Sample.page([Sample.album("l.2", name: "Otro disco", relationships: ["tracks": ["data": [Sample.song("i.21"), Sample.song("i.22")]]])]))
            case "/v1/me/library/playlist-folders/p.playlistsroot/children":
                reply = .json(Sample.page([Sample.playlist("p.1", name: "Favoritas")]))
            // El 11 tiene emisora; la del 12 solo sale por su nombre, y el 13 no tiene.
            case "/v1/catalog/es/songs/11/station", "/v1/catalog/es/artists/11/station":
                reply = .json(Sample.page([Sample.station("ra.11")]))
            case "/v1/catalog/es/songs/12/station": reply = .json(Sample.page([]))
            case "/v1/catalog/es/stations/ra.12": reply = .json(Sample.page([Sample.station("ra.12")]))
            case "/v1/catalog/es/songs/14/station": reply = .init(status: 500)
            default:
                reply = StubServer.Reply(status: 404, body: Data(#"{"errors":[{"status":"404","code":"40400","title":"Resource Not Found"}]}"#.utf8))
            }
            reply.delay = delay
            return reply
        }
    }
}

@MainActor
@Suite struct APIAccessTests {
    @Test func firstLaunchAsksAppleForTheStorefrontOnce() async throws {
        let music = FakeAppleMusic()
        let store = LocalStore.inMemory()
        let access = makeAccess(music.server, store: store)
        #expect(access.context == nil)

        async let first = access.ready()
        async let second = access.ready()
        let (a, b) = try await (first, second)
        #expect(a.context == APIContext(storefront: "es", language: "en-GB"))
        #expect(b.context == a.context)
        #expect(music.server.count(path: "/v1/me/storefront") == 1)
        #expect(access.context == a.context)
        #expect(store.state.value(for: .apiContext) == a.context)
    }

    @Test func laterLaunchesNeedNoNetwork() async throws {
        let music = FakeAppleMusic()
        let store = LocalStore.inMemory()
        try store.state.set(APIContext(storefront: "es", language: "es-ES"), for: .apiContext)
        let access = makeAccess(music.server, store: store)
        #expect(access.context == APIContext(storefront: "es", language: "es-ES"))
        let ready = try await access.ready()
        #expect(ready.context.language == "es-ES")
        #expect(music.server.received.isEmpty)
    }

    @Test func aFailedDiscoveryIsRetriedNextTime() async throws {
        let music = FakeAppleMusic()
        music.offline.withLock { $0 = true }
        let access = makeAccess(music.server, store: LocalStore.inMemory())
        await #expect(throws: MusicAPIError.self) { _ = try await access.ready() }
        #expect(access.context == nil)
        music.offline.withLock { $0 = false }
        #expect(try await access.ready().context.storefront == "es")
    }

    @Test func languageFollowsTheSystemWhenTheStorefrontSupportsIt() async throws {
        let music = FakeAppleMusic()
        #expect(try await makeAccess(music.server, store: LocalStore.inMemory(), preferredLanguages: ["ca-ES", "es-ES"]).ready().context.language == "ca")
        #expect(try await makeAccess(music.server, store: LocalStore.inMemory(), preferredLanguages: ["ja-JP"]).ready().context.language == "es-ES")
    }

    @Test func detectsThatTheAccountMovedToAnotherStorefront() async throws {
        let music = FakeAppleMusic()
        let store = LocalStore.inMemory()
        try store.state.set(APIContext(storefront: "us", language: "en-US"), for: .apiContext)
        let access = makeAccess(music.server, store: store)
        var notified = 0
        access.onContextChange = { notified += 1 }

        // Sin cliente creado todavía no hay nada que comprobar.
        #expect(await access.verifyStorefront() == false)
        _ = try await access.ready()
        #expect(await access.verifyStorefront())
        #expect(access.context == APIContext(storefront: "es", language: "en-GB"))
        #expect(store.state.value(for: .apiContext)?.storefront == "es")
        #expect(notified == 1)
        #expect(try await access.ready().context.storefront == "es")
        // Solo una vez por arranque.
        #expect(await access.verifyStorefront() == false)
        #expect(music.server.count(path: "/v1/me/storefront") == 1)
    }

    /// Preguntar sin respuesta no cuenta como haber comprobado.
    @Test func anUnansweredCheckIsRepeated() async throws {
        let store = LocalStore.inMemory()
        try store.state.set(APIContext(storefront: "us", language: "en-US"), for: .apiContext)
        let server = StubServer { _, previous in previous == 0 ? .offline : .json(Sample.storefront) }
        let access = makeAccess(server, store: store)
        _ = try await access.ready()
        #expect(await access.verifyStorefront() == false)
        #expect(access.context?.storefront == "us")
        #expect(await access.verifyStorefront())
        #expect(access.context?.storefront == "es")
    }

    /// Un vídeo cuyos tokens ha rechazado la página: el de la app no se renueva solo, porque la página no
    /// pasa por el cliente.
    @Test func aRejectedVideoRenewsTheAppToken() async throws {
        actor AppTokens: DeveloperTokenProviding {
            private(set) var number = 0
            func developerToken(replacing rejected: String?) -> String {
                if rejected == "app-\(number)" { number += 1 }
                return "app-\(number)"
            }
        }
        struct UserTokens: UserTokenProviding {
            func userToken(developerToken: String, forceRefresh: Bool) -> String { forceRefresh ? "nuevo" : "viejo" }
        }
        let store = LocalStore.inMemory(), app = AppTokens(), user = UserTokens()
        try store.state.set(testContext, for: .apiContext)
        // Apple rechaza el primero que se usa.
        let server = StubServer { _, previous in previous == 0 ? .init(status: 401) : .json(Sample.storefront) }
        let access = APIAccess(state: store.state, preferredLanguages: ["en-GB"]) { context in
            MusicAPIClient(developerTokens: app, userTokens: user, storefront: context?.storefront, session: server.session)
        }
        let first = try await access.videoSession(forceRefresh: false, developerTokens: app, userTokens: user, recordsHistory: true)
        #expect(first.developerToken == "app-0" && first.userToken == "viejo" && server.received.isEmpty)
        let second = try await access.videoSession(forceRefresh: true, developerTokens: app, userTokens: user, recordsHistory: true)
        #expect(second.developerToken == "app-1" && second.userToken == "nuevo" && second.storefront == "es")
    }

    @Test func unchangedStorefrontChangesNothing() async throws {
        let music = FakeAppleMusic()
        let store = LocalStore.inMemory()
        try store.state.set(APIContext(storefront: "es", language: "en-GB"), for: .apiContext)
        let access = makeAccess(music.server, store: store)
        _ = try await access.ready()
        #expect(await access.verifyStorefront() == false)
        #expect(music.server.count(path: "/v1/me/storefront") == 1)
    }
}

@MainActor
@Suite struct LivePageSourceTests {
    /// Fuente sobre un servidor de mentira. `freshness` cero obliga a revalidar siempre.
    func makeSource(_ music: FakeAppleMusic, store: LocalStore, freshness: Duration? = nil, capacity: Int = 24) -> LivePageSource {
        let access = makeAccess(music.server, store: store)
        return LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access), capacity: capacity) { route in
            guard let freshness else { return Recipes.recipe(for: route) }
            switch route {
            case .home: return ListRecipe(first: .recommendations(), freshness: freshness) { DisplayMapper.home($0, title: "Home") }
            case .libraryAlbums: return ListRecipe(first: .libraryAlbums(limit: 1), freshness: freshness) { DisplayMapper.grid($0.map(Resource.album), title: "Albums") }
            default: return Recipes.recipe(for: route)
            }
        }
    }

    func waitForCache(_ store: LocalStore, entries: Int) async -> Bool {
        await eventually { (try? await store.responses.statistics().entryCount) ?? 0 >= entries }
    }

    @Test func firstVisitShowsNothingCachedThenTheNetworkAnswer() async throws {
        let music = FakeAppleMusic()
        let store = LocalStore.inMemory()
        let source = makeSource(music, store: store)

        #expect(source.cachedState(for: .home) == nil)
        let states = await collect(source.states(for: .home)) { !$0.isRefreshing && $0.content != nil }
        let last = try #require(states.last)
        #expect(last.content?.cardTitles == ["Álbum 100"])
        #expect(last.errorMessage == nil)
        #expect(music.server.count(path: "/v1/me/storefront") == 1)
        #expect(music.server.count(path: "/v1/me/recommendations") == 1)
        // Ya en memoria: la siguiente consulta es inmediata y sin red.
        #expect(source.cachedState(for: .home)?.content == last.content)
        #expect(source.cachedState(for: .home)?.isRefreshing == false)
    }

    @Test func nextLaunchPaintsFromDiskWithoutTouchingTheNetwork() async throws {
        let music = FakeAppleMusic()
        let store = try LocalStore.temporary()
        let first = makeSource(music, store: store)
        _ = await collect(first.states(for: .home)) { !$0.isRefreshing && $0.content != nil }
        #expect(await waitForCache(store, entries: 1))
        try await store.flush()
        let requestsSoFar = music.server.received.count

        // «Segundo arranque»: fuente nueva sobre la misma base de datos, y sin red.
        music.offline.withLock { $0 = true }
        let second = makeSource(music, store: store)
        let cached = try #require(second.cachedState(for: .home))
        #expect(cached.content?.cardTitles == ["Álbum 100"])

        // Lo guardado es reciente: no se vuelve a pedir y no hay error aunque no haya red.
        let states = await collect(second.states(for: .home), turns: 30) { _ in false }
        #expect(states.count == 1)
        #expect(states.first?.isRefreshing == false)
        #expect(states.first?.errorMessage == nil)
        #expect(music.server.received.count == requestsSoFar)
    }

    /// Quien actualiza abre con lo que tenía guardado, aunque ahora Inicio se pida de otra manera, y se le cambia
    /// por lo nuevo aunque lo guardado sea reciente.
    @Test func whatAnEarlierVersionSavedIsPaintedAndThenReplaced() async throws {
        let music = FakeAppleMusic()
        let store = try LocalStore.temporary()
        let warmUp = makeSource(music, store: store)
        _ = await collect(warmUp.states(for: .home)) { !$0.isRefreshing && $0.content != nil }
        #expect(await waitForCache(store, entries: 1))
        let context = try await makeAccess(music.server, store: store).ready().context
        try await store.responses.removeAll(withPrefix: "/v1/me/recommendations")
        let old = Sample.page([Sample.recommendation("rec-0", title: "Lo de antes", contents: [Sample.album("90", library: false)])])
        try await store.responses.store(JSONSerialization.data(withJSONObject: old), forKey: RawRequest(APIRequest.recommendations(), context: context).cacheKey)

        let source = makeSource(music, store: store)
        #expect(source.cachedState(for: .home)?.content?.cardTitles == ["Álbum 90"])
        let states = await collect(source.states(for: .home)) { !$0.isRefreshing }
        #expect(states.first?.isRefreshing == true && states.first?.content?.cardTitles == ["Álbum 90"])
        #expect(states.last?.content?.cardTitles == ["Álbum 100"])
    }

    private func albumPage(popularity: Double?) -> [String: Any] {
        var song = Sample.song("11", library: false)
        if let popularity { song["meta"] = ["popularity": popularity] }
        return Sample.page([Sample.album("10", library: false, relationships: ["tracks": Sample.page([song])])])
    }

    private func marks(_ content: PageContent?) -> [Bool]? {
        if case .detail(_, let tracks, _)? = content { tracks.map(\.isPopular) } else { nil }
    }

    /// An album saved before popularity was asked for opens as it was, and gets its marks when the new answer arrives.
    /// Without a network, it stays.
    @Test(arguments: [true, false]) func anAlbumSavedWithoutPopularityStillOpens(hasNetwork: Bool) async throws {
        let store = LocalStore.inMemory(), route = Route.album(id: "10", library: false), answer = Sample.data(albumPage(popularity: 1))
        try store.state.set(testContext, for: .apiContext)
        let former = RawRequest(APIRequest<Page<Album>>.catalogAlbumPage(id: "10", popularity: false), context: testContext)
        try await store.responses.store(Sample.data(albumPage(popularity: nil)), forKey: former.cacheKey)
        let server = StubServer { url, _ in
            if !hasNetwork { return .offline }
            return url.path == "/v1/me/storefront" ? .json(Sample.storefront) : .init(body: answer)
        }
        let access = makeAccess(server, store: store)
        let source = LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
        #expect(marks(source.cachedState(for: route)?.content) == [false])
        let last = await collect(source.states(for: route)) { !$0.isRefreshing }.last
        #expect(marks(last?.content) == [hasNetwork])
    }

    /// The parameter is not documented: if Apple stops taking it, the album opens without marks.
    @Test func anAlbumOpensIfPopularityIsRejected() async throws {
        let store = LocalStore.inMemory(), answer = Sample.data(albumPage(popularity: nil))
        try store.state.set(testContext, for: .apiContext)
        let server = StubServer { url, _ in
            if url.path == "/v1/me/storefront" { return .json(Sample.storefront) }
            return url.query?.contains("popularity") == true ? .init(status: 400) : .init(body: answer)
        }
        let access = makeAccess(server, store: store)
        let source = LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
        let last = await collect(source.states(for: .album(id: "10", library: false))) { !$0.isRefreshing }.last
        #expect(marks(last?.content) == [false] && last?.errorMessage == nil)
    }

    /// Los parámetros de Inicio no están documentados: si Apple los rechaza, se pide como en la 0.1. Un problema de
    /// sesión o de red no se arregla así, y se dice.
    @Test(arguments: [(400, true), (404, true), (401, false), (429, false), (500, false)])
    func aRejectedHomeIsAskedForAsBefore(status: Int, isAskedAgain: Bool) async throws {
        let store = LocalStore.inMemory()
        try store.state.set(testContext, for: .apiContext)
        let server = StubServer { url, _ in
            if url.path == "/v1/me/storefront" { return .json(Sample.storefront) }
            return url.query?.contains("name=listen-now") == true ? .init(status: status) : .json(Sample.home)
        }
        let access = makeAccess(server, store: store)
        let source = LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
        let last = await collect(source.states(for: .home)) { !$0.isRefreshing }.last
        #expect((last?.content != nil) == isAskedAgain && (last?.errorMessage == nil) == isAskedAgain)
        #expect(server.received.contains { $0.path == "/v1/me/recommendations" && $0.query?.contains("name=") != true } == isAskedAgain)
    }

    /// Una emisión con hora solo sale mientras dura, también desde lo guardado, y con la página a la vista no se pone.
    @Test func whatIsNotOnAirIsNeitherShownNorPlayed() async throws {
        let store = LocalStore.inMemory(), body = try fixture("me-home")
        try store.state.set(testContext, for: .apiContext)
        let server = StubServer { url, _ in url.path == "/v1/me/storefront" ? .json(Sample.storefront) : .init(body: body) }
        let access = makeAccess(server, store: store)
        func source(at time: String) throws -> LivePageSource {
            let source = LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access)), date = try #require(APIDate.timestamp(time))
            source.now = { date }
            return source
        }
        func firstRow(_ source: LivePageSource) -> [MediaCard] {
            if case .shelves(_, let shelves) = source.cachedState(for: .home)?.content { shelves.first?.items ?? [] } else { [] }
        }
        let during = try source(at: "2026-06-15T12:00:00Z")
        _ = await collect(during.states(for: .home)) { !$0.isRefreshing && $0.content != nil }
        let live = try #require(firstRow(during).first)
        #expect(live.id == "ra.900" && live.isLive(at: during.now()))
        #expect(await waitForCache(store, entries: 1))
        for time in ["2026-06-15T07:59:00Z", "2026-06-15T18:01:00Z"] {
            let other = try source(at: time), notices = other.libraryNotices()
            #expect(!firstRow(other).isEmpty && !firstRow(other).contains { $0.airing != nil })
            other.play(live)
            #expect(await collect(notices) { _ in true }.map(\.message) == [Strings.text("error.offAir")])
        }
        #expect(!live.isPlayable, "ya pasó")
    }

    /// En un viaje o con el cambio de hora la petición es otra, pero lo guardado sigue valiendo.
    @Test func theTimeZoneIsNotPartOfTheCacheKey() throws {
        let context = APIContext(storefront: "es", language: "es-ES")
        let zones = [TimeZone.gmt, try #require(TimeZone(identifier: "Asia/Tokyo"))]
        #expect(Set(zones.map { APIRequest.home(timeZone: $0).cacheKey }).count == 2)
        #expect(Set(zones.map { RawRequest(APIRequest.home(timeZone: $0), context: context).cacheKey }).count == 1)
    }

    /// La página sigue montada durante un viaje: el desfase es el de cuando se pide, no el de cuando se montó.
    @Test func theTimeZoneIsTheOneOfTheMomentOfAsking() async throws {
        let server = StubServer { _, _ in .json(Sample.page([])) }, zone = Shared(TimeZone.gmt)
        let request = RawRequest(APIRequest.home(), context: testContext, timeZone: { zone.withLock { $0 } })
        zone.withLock { $0 = TimeZone(secondsFromGMT: 9 * 3600)! }
        _ = try await request.fetch(makeClient(server))
        let asked = try #require(server.received.first.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems })
        #expect(asked.first { $0.name == "timezone" }?.value == "+09:00")
    }

    /// La 0.1 guardaba «Ver todo» con el desfase horario en la clave.
    @Test func whatTheFirstVersionSavedOfASeeAllIsStillShown() async throws {
        let music = FakeAppleMusic(), store = try LocalStore.temporary()
        try store.state.set(testContext, for: .apiContext)
        let request = APIRequest.recommendationSeeAll(id: "rec-2")
        let old = Sample.page([Sample.recommendation("rec-2", title: "Recently Played", contents: [Sample.album("90", library: false)])])
        try await store.responses.store(Sample.data(old), forKey: request.resolved(storefront: "es", language: "en-GB").cacheKey)
        let source = makeSource(music, store: store)
        #expect(source.cachedState(for: ShelfSource.recommendation(id: "rec-2").route(title: "Recently Played"))?.content?.cardTitles == ["Álbum 90"])
    }

    @Test func staleCacheIsShownAtOnceAndReplacedWhenTheNetworkAnswers() async throws {
        let music = FakeAppleMusic()
        let store = try LocalStore.temporary()
        // La fuente tiene que seguir viva mientras carga: en la app la retiene el entorno.
        let earlier = makeSource(music, store: store, freshness: .zero)
        _ = await collect(earlier.states(for: .home)) { !$0.isRefreshing && $0.content != nil }
        #expect(await waitForCache(store, entries: 1))

        music.homeTitle.withLock { $0 = "Nuevo título" }
        let source = makeSource(music, store: store, freshness: .zero)
        let states = await collect(source.states(for: .home)) { !$0.isRefreshing }
        #expect(states.count == 2)
        #expect(states.first?.isRefreshing == true)
        guard case .shelves(_, let old) = states.first?.content, case .shelves(_, let new) = states.last?.content else {
            Issue.record("Inicio no es una página de filas")
            return
        }
        #expect(old.map(\.title) == ["Top Picks"])
        #expect(new.map(\.title) == ["Nuevo título"])
    }

    @Test func networkFailureKeepsTheCachedPageAndExplainsWhy() async throws {
        let music = FakeAppleMusic()
        let store = try LocalStore.temporary()
        // La fuente tiene que seguir viva mientras carga: en la app la retiene el entorno.
        let earlier = makeSource(music, store: store, freshness: .zero)
        _ = await collect(earlier.states(for: .home)) { !$0.isRefreshing && $0.content != nil }
        #expect(await waitForCache(store, entries: 1))

        music.offline.withLock { $0 = true }
        let source = makeSource(music, store: store, freshness: .zero)
        let states = await collect(source.states(for: .home)) { !$0.isRefreshing }
        let last = try #require(states.last)
        #expect(last.content?.cardTitles == ["Álbum 100"])
        #expect(last.errorMessage == Strings.text("error.offline"))
    }

    @Test func failureWithoutCacheReportsTheErrorAndCanBeRetried() async throws {
        let music = FakeAppleMusic()
        music.offline.withLock { $0 = true }
        let source = makeSource(music, store: LocalStore.inMemory())

        let failed = await collect(source.states(for: .home)) { $0.errorMessage != nil }
        #expect(failed.last?.content == nil)
        #expect(failed.last?.errorMessage == Strings.text("error.offline"))
        #expect(failed.last?.isRefreshing == false)

        music.offline.withLock { $0 = false }
        let retried = await collect(source.states(for: .home)) { $0.content != nil && !$0.isRefreshing }
        #expect(retried.last?.content?.cardTitles == ["Álbum 100"])
        #expect(retried.last?.errorMessage == nil)
        // El error anterior no se vuelve a enseñar mientras se reintenta.
        #expect(retried.allSatisfy { $0.errorMessage == nil })
    }

    @Test func reloadingAsksAgainEvenWhenThePageIsRecent() async throws {
        let music = FakeAppleMusic(delay: 0.02)
        let source = makeSource(music, store: LocalStore.inMemory())
        _ = await collect(source.states(for: .home)) { !$0.isRefreshing && $0.content != nil }
        #expect(music.server.count(path: "/v1/me/recommendations") == 1)

        music.homeTitle.withLock { $0 = "Nuevo título" }
        let page = PageModel(route: .home, source: source)
        page.activate(paint: nil)
        page.reload()
        var titles: [[String]] = []
        #expect(await eventually {
            await MainActor.run {
                guard case .shelves(_, let shelves) = page.state.content else { return false }
                titles.append(shelves.map(\.title))
                return titles.last == ["Nuevo título"] && !page.state.isRefreshing
            }
        })
        // Lo anterior ha estado a la vista hasta que ha llegado lo nuevo.
        #expect(titles.first == ["Top Picks"])
        #expect(music.server.count(path: "/v1/me/recommendations") == 2)
        page.deactivate()
    }

    @Test func reloadingWithoutNetworkKeepsWhatIsShown() async throws {
        let music = FakeAppleMusic()
        let source = makeSource(music, store: LocalStore.inMemory())
        _ = await collect(source.states(for: .home)) { !$0.isRefreshing && $0.content != nil }
        music.offline.withLock { $0 = true }
        let states = source.states(for: .home)
        source.reload(.home)
        let last = try #require(await collect(states) { $0.errorMessage != nil }.last)
        #expect(last.content?.cardTitles == ["Álbum 100"])
        #expect(last.errorMessage == Strings.text("error.offline"))
    }

    /// Si recargar falla, lo guardado ya no cuenta como reciente: al volver a la página se pide otra vez.
    @Test func aFailedReloadIsRetriedOnTheNextVisit() async throws {
        let music = FakeAppleMusic()
        let source = makeSource(music, store: LocalStore.inMemory())
        _ = await collect(source.states(for: .home)) { !$0.isRefreshing && $0.content != nil }
        music.offline.withLock { $0 = true }
        let states = source.states(for: .home)
        source.reload(.home)
        _ = await collect(states) { $0.errorMessage != nil }
        music.offline.withLock { $0 = false }
        music.homeTitle.withLock { $0 = "Nuevo título" }
        let next = await collect(source.states(for: .home)) { !$0.isRefreshing && $0.errorMessage == nil }
        guard case .shelves(_, let shelves) = next.last?.content else { Issue.record("Falta Inicio"); return }
        #expect(shelves.map(\.title) == ["Nuevo título"])
    }

    @Test func reloadingTwiceInARowAsksOnce() async throws {
        let music = FakeAppleMusic(delay: 0.05)
        let source = makeSource(music, store: LocalStore.inMemory())
        _ = await collect(source.states(for: .home)) { !$0.isRefreshing && $0.content != nil }
        let states = source.states(for: .home)
        source.reload(.home)
        source.reload(.home)
        _ = await collect(states) { !$0.isRefreshing && $0.content != nil }
        #expect(music.server.count(path: "/v1/me/recommendations") == 2)
    }

    @Test func aMissingResourceSaysSo() async throws {
        let source = makeSource(FakeAppleMusic(), store: LocalStore.inMemory())
        let states = await collect(source.states(for: .album(id: "l.404", library: true))) { $0.errorMessage != nil }
        #expect(states.last?.errorMessage == Strings.text("error.notFound"))
    }

    @Test func longListsAppearPageByPageOnlyWhenNothingWasShown() async throws {
        let music = FakeAppleMusic(delay: 0.02)
        let store = try LocalStore.temporary()
        let source = makeSource(music, store: store, freshness: .zero)

        // Sin nada guardado: los elementos van apareciendo.
        let first = await collect(source.states(for: .libraryAlbums)) { !$0.isRefreshing && $0.content != nil }
        #expect(first.last?.content?.cardTitles == ["Álbum l.0", "Álbum l.1", "Álbum l.2"])
        #expect(first.contains { $0.isRefreshing && $0.content?.cardTitles.count == 1 })
        #expect(await waitForCache(store, entries: 3))

        // Con la lista ya pintada: la recarga no la encoge; se cambia de una vez al final.
        let again = makeSource(music, store: store, freshness: .zero)
        let second = await collect(again.states(for: .libraryAlbums)) { !$0.isRefreshing }
        #expect(second.allSatisfy { $0.content?.cardTitles.count == 3 })
    }

    @Test func severalSubscribersShareOneDownload() async throws {
        let music = FakeAppleMusic(delay: 0.05)
        let source = makeSource(music, store: LocalStore.inMemory())
        let a = source.states(for: .home)
        let b = source.states(for: .home)
        source.prefetch(.home)
        async let first = collect(a) { !$0.isRefreshing && $0.content != nil }
        async let second = collect(b) { !$0.isRefreshing && $0.content != nil }
        let (x, y) = await (first, second)
        #expect(x.last?.content == y.last?.content)
        #expect(x.last?.content != nil)
        #expect(music.server.count(path: "/v1/me/recommendations") == 1)
    }

    /// Recorrer la barra lateral no dispara una petición por fila, y abrir una página nunca espera turno.
    @Test func hoveringOverManyRowsAsksForAFew() async throws {
        let store = LocalStore.inMemory(), gate = Gate()
        try store.state.set(testContext, for: .apiContext)
        let server = StubServer { url, _ in
            var reply = StubServer.Reply.json(Sample.page([Sample.album(url.lastPathComponent)]))
            reply.gate = gate
            return reply
        }
        let access = makeAccess(server, store: store)
        let source = LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
        for index in 0..<12 { source.prefetch(.album(id: "\(index)", library: false)) }
        #expect(await eventually { server.received.count == LivePageSource.maximumPrefetches })
        let visit = source.states(for: .album(id: "11", library: false))
        #expect(await eventually { server.count(path: "/v1/catalog/es/albums/11") == 1 })
        #expect(server.received.count == LivePageSource.maximumPrefetches + 1)
        gate.open()
        #expect(await collect(visit) { $0.content != nil && !$0.isRefreshing }.last?.content != nil)
        // Con sitio libre se vuelve a precargar.
        #expect(await eventually { await !source.isLoading })
        source.prefetch(.album(id: "7", library: false))
        #expect(await eventually { server.count(path: "/v1/catalog/es/albums/7") == 1 })
    }

    @Test func prefetchLoadsInTheBackgroundSoTheVisitIsInstant() async throws {
        let music = FakeAppleMusic()
        let source = makeSource(music, store: LocalStore.inMemory())
        source.prefetch(.album(id: "l.1", library: true))
        #expect(await eventually { await source.cachedState(for: .album(id: "l.1", library: true))?.content != nil })
        let state = try #require(source.cachedState(for: .album(id: "l.1", library: true)))
        #expect(state.content?.trackTitles == ["Canción i.1", "Canción i.2"])
        // Repetir el aviso no repite la petición.
        source.prefetch(.album(id: "l.1", library: true))
        source.prefetch(.album(id: "l.1", library: true))
        try await Task.sleep(for: .milliseconds(50))
        #expect(music.server.count(path: "/v1/me/library/albums/l.1") == 1)
    }

    /// La carga de una página empieza en el acto, sin esperar a que el hilo principal quede libre: es justo cuando se
    /// pinta la página vacía. Se ve en que al volver ya se ha pedido con qué preguntar.
    @Test func theLoadDoesNotWaitForTheMainThread() throws {
        let store = LocalStore.inMemory(), clients = Shared(0)
        try store.state.set(testContext, for: .apiContext)
        let server = StubServer { url, _ in .json(Sample.page([Sample.album(url.lastPathComponent)])) }
        let access = APIAccess(state: store.state) { context in
            clients.withLock { $0 += 1 }
            return makeClient(server, context: context)
        }
        let source = LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
        source.prefetch(.album(id: "1", library: false))
        #expect(clients.withLock { $0 } == 1)
        #expect(source.isLoading)
    }

    /// Con el hilo principal ocupado de principio a fin, como al montar la ventana, la petición sale igual. Y con algo de
    /// otro día guardado, que hay que leer antes, también.
    @Test(arguments: [false, true]) func theRequestLeavesWhileTheMainThreadIsBusy(hasOldCopy: Bool) async throws {
        let store = LocalStore.inMemory(), music = FakeAppleMusic()
        try store.state.set(testContext, for: .apiContext)
        func asked() -> Int { music.server.count(path: "/v1/me/recommendations") }
        if hasOldCopy {
            _ = await collect(makeSource(music, store: store, freshness: .zero).states(for: .home)) { $0.content != nil && !$0.isRefreshing }
            #expect(await waitForCache(store, entries: 1))
        }
        let before = asked(), source = makeSource(music, store: store, freshness: .zero)
        source.prefetch(.home)
        func waitWithoutYielding() {
            // El tope son vueltas: con el Mac cargado, cada una tarda más.
            for _ in 0..<10_000 where asked() == before { usleep(1_000) }
        }
        waitWithoutYielding()
        #expect(asked() == before + 1)
        #expect((source.cachedState(for: .home)?.content != nil) == hasOldCopy)
    }

    /// Pasar el ratón por algo que se ha visto hace un rato lo trae del disco, y nada más.
    @Test func whatIsRecentOnDiskIsNotAskedForAgain() async throws {
        let store = LocalStore.inMemory(), album = Route.album(id: "1", library: false)
        try store.state.set(testContext, for: .apiContext)
        let server = StubServer { url, _ in .json(Sample.page([Sample.album(url.lastPathComponent)])) }
        let access = makeAccess(server, store: store)
        func source() -> LivePageSource { LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access)) }
        _ = await collect(source().states(for: album)) { $0.content != nil && !$0.isRefreshing }
        #expect(await waitForCache(store, entries: 1))
        let asked = server.received.count, again = source()
        again.prefetch(album)
        #expect(again.isLoading)
        // Quien la abre a la vez no se queda esperando a una red que no se va a usar.
        let states = await collect(again.states(for: album)) { !$0.isRefreshing }
        #expect(states.last?.content != nil)
        #expect(await eventually { await !again.isLoading })
        #expect(server.received.count == asked)
        // Recargar en medio de esa lectura sí pregunta.
        let reloaded = source()
        reloaded.prefetch(album)
        reloaded.reload(album)
        #expect(await eventually { server.received.count == asked + 1 })
        #expect(await eventually { await !reloaded.isLoading })
    }

    /// Al abrir la app se pide la primera página sin esperar a la ventana, pero solo si ya se sabe de quién es la cuenta.
    @Test func theFirstPageIsAskedForOnlyWithASession() async throws {
        let store = LocalStore.inMemory()
        let server = StubServer { url, _ in .json(Sample.page([Sample.album(url.lastPathComponent)])) }
        func source() -> LivePageSource {
            let access = makeAccess(server, store: store)
            return LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
        }
        let stranger = source()
        stranger.prefetchFirst(.album(id: "1", library: false))
        #expect(!stranger.isLoading)
        await drain()
        #expect(server.received.isEmpty)

        try store.state.set(testContext, for: .apiContext)
        let known = source()
        known.prefetchFirst(.album(id: "1", library: false))
        // La ventana llega después y comparte la descarga.
        let states = await collect(known.states(for: .album(id: "1", library: false))) { $0.content != nil && !$0.isRefreshing }
        #expect(states.last?.content != nil)
        #expect(server.count(path: "/v1/catalog/es/albums/1") == 1)
    }

    @Test func sectionsWithoutBackendShowAPlaceholderWithoutNetwork() async throws {
        let music = FakeAppleMusic()
        let store = LocalStore.inMemory()
        try store.state.set(testContext, for: .apiContext)
        let source = makeSource(music, store: store)
        for route in [Route.station(id: "ra.1"), .shelf(id: "x", title: "Fila")] {
            guard case .placeholder(let title, let message, _) = source.cachedState(for: route)?.content else {
                Issue.record("\(route.name) debería ser un aviso de sección pendiente")
                continue
            }
            #expect(!title.isEmpty && !message.isEmpty)
        }
        #expect(music.server.received.isEmpty)
    }

    @Test func keepsOnlyTheMostRecentPagesInMemory() async throws {
        let music = FakeAppleMusic()
        let store = LocalStore.inMemory()
        try store.state.set(testContext, for: .apiContext)
        let source = makeSource(music, store: store, capacity: 3)
        for index in 0..<10 { _ = source.cachedState(for: .shelf(id: "s\(index)", title: "Fila \(index)")) }
        #expect(source.loadedRouteCount == 3)
    }

    @Test func pagesInUseAreNotEvicted() async throws {
        let music = FakeAppleMusic()
        let store = LocalStore.inMemory()
        try store.state.set(testContext, for: .apiContext)
        let source = makeSource(music, store: store, capacity: 2)
        let stream = source.states(for: .home)
        var iterator = stream.makeAsyncIterator()
        _ = await iterator.next()
        for index in 0..<6 { _ = source.cachedState(for: .shelf(id: "s\(index)", title: "Fila")) }
        // Inicio sigue montada porque alguien la está mirando: no se vuelve a pedir.
        _ = source.cachedState(for: .home)
        #expect(music.server.count(path: "/v1/me/recommendations") == 1)
    }

    @Test func sidebarShowsCachedPlaylistsFirstThenFreshOnes() async throws {
        let music = FakeAppleMusic()
        let store = try LocalStore.temporary()
        let source = makeSource(music, store: store)
        let first = await collect(source.sidebarPlaylists()) { !$0.isEmpty }
        #expect(first.map { $0.map(\.name) } == [["Favoritas"]])
        #expect(await waitForCache(store, entries: 1))

        let relaunched = makeSource(music, store: store)
        let second = await collect(relaunched.sidebarPlaylists(), turns: 30) { _ in false }
        #expect(!second.isEmpty && second.allSatisfy { $0.map(\.name) == ["Favoritas"] })
        #expect(music.server.count(path: "/v1/me/library/playlist-folders/p.playlistsroot/children") == 2)

        // Sin red: se queda con lo guardado.
        music.offline.withLock { $0 = true }
        let disconnected = makeSource(music, store: store)
        let offline = await collect(disconnected.sidebarPlaylists(), turns: 30) { _ in false }
        #expect(offline.map { $0.map(\.name) } == [["Favoritas"]])
    }

    /// Con la cuenta de siempre también: si no, un cambio de idioma del Mac no llegaría nunca a los textos de Apple.
    @Test func everyLaunchChecksTheStorefrontOnce() async throws {
        let store = LocalStore.inMemory()
        try store.state.set(APIContext(storefront: "us", language: "en-US"), for: .apiContext)
        let server = StubServer { url, _ in url.path == "/v1/me/storefront" ? .json(Sample.storefront) : .init() }
        let access = makeAccess(server, store: store), library = makeLibrary(store, access: access)
        let source = LivePageSource(access: access, cache: store.responses, library: library)
        // La cuenta es la guardada: no hay nada que olvidar.
        library.onRound?()
        _ = try await access.ready()
        library.onRound?()
        #expect(await eventually { await access.context == APIContext(storefront: "es", language: "en-GB") })
        library.onRound?()
        #expect(await access.verifyStorefront() == false)
        #expect(server.count(path: "/v1/me/storefront") == 1)
        withExtendedLifetime(source) {}
    }

    @Test func changingStorefrontDropsEverythingInMemory() async throws {
        let music = FakeAppleMusic()
        let store = LocalStore.inMemory()
        try store.state.set(APIContext(storefront: "us", language: "en-US"), for: .apiContext)
        let access = makeAccess(music.server, store: store)
        let source = LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
        _ = await collect(source.states(for: .home)) { !$0.isRefreshing && $0.content != nil }
        #expect(source.loadedRouteCount == 1)
        #expect(await access.verifyStorefront())
        #expect(source.loadedRouteCount == 0)
    }
}
