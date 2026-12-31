import Foundation
import MusicAPI
import PrestoUI
import Store
import Synchronization
import Testing
@testable import AppCore

@Suite struct LanguageChooserTests {
    @Test func prefersExactMatch() {
        #expect(LanguageChooser.choose(preferred: ["en-GB", "es-ES"], supported: ["es-ES", "en-GB", "ca"], fallback: "es-ES") == "en-GB")
    }

    @Test func fallsBackToSameLanguageInAnotherRegion() {
        #expect(LanguageChooser.choose(preferred: ["en-US"], supported: ["es-ES", "en-GB"], fallback: "es-ES") == "en-GB")
        #expect(LanguageChooser.choose(preferred: ["es-419"], supported: ["en-GB", "es-ES"], fallback: "en-GB") == "es-ES")
    }

    @Test func respectsOrderOfPreference() {
        #expect(LanguageChooser.choose(preferred: ["fr-FR", "ca-ES", "en-GB"], supported: ["es-ES", "en-GB", "ca"], fallback: "es-ES") == "ca")
    }

    @Test func doesNotMixChineseScripts() {
        #expect(LanguageChooser.choose(preferred: ["zh-Hant-TW"], supported: ["zh-Hans-CN", "en-GB"], fallback: "en-GB") == "en-GB")
        #expect(LanguageChooser.choose(preferred: ["zh-Hant-TW"], supported: ["zh-Hans-CN", "zh-Hant-HK"], fallback: nil) == "zh-Hant-HK")
    }

    @Test func usesStorefrontDefaultWhenNothingMatches() {
        #expect(LanguageChooser.choose(preferred: ["ja-JP"], supported: ["es-ES", "en-GB"], fallback: "es-ES") == "es-ES")
        #expect(LanguageChooser.choose(preferred: [], supported: [], fallback: nil) == nil)
    }

    @Test func isCaseInsensitive() {
        #expect(LanguageChooser.choose(preferred: ["EN-gb"], supported: ["en-GB"], fallback: nil) == "en-GB")
    }
}

@Suite struct ListRecipeTests {
    let recipe = ListRecipe<Album, [String]>(first: .libraryAlbums(limit: 2), freshness: .seconds(60)) { $0.map(\.id) }

    func body(_ ids: [String], next: String? = nil, total: Int? = nil) -> Data {
        Sample.data(Sample.page(ids.map { Sample.album($0) }, next: next, total: total))
    }

    @Test func startsWithTheFirstPage() throws {
        let steps = recipe.pendingSteps(after: recipe.start(), context: testContext)
        try #require(steps.map(\.id) == [0])
        #expect(steps[0].request.cacheKey.contains("/v1/me/library/albums"))
        #expect(steps[0].request.cacheKey.contains("limit=2"))
        #expect(recipe.output(from: recipe.start()) == nil)
    }

    /// Un elemento ilegible también ocupa sitio: contando solo los buenos, se pedirían páginas movidas.
    @Test(arguments: ["/v1/me/library/albums?offset=3", "/v1/me/library/albums"]) func unreadableItemsStillCount(next: String) throws {
        let recipe = ListRecipe<Album, [String]>(first: .libraryAlbums(limit: 3), freshness: .seconds(60)) { $0.map(\.id) }
        var progress = recipe.start()
        let head: [String: Any] = Sample.page([Sample.album("a"), ["sin": "nada"], Sample.album("c")], next: next, total: 8)
        try recipe.absorb(Sample.data(head), step: 0, into: &progress)
        let keys = recipe.pendingSteps(after: progress, context: testContext).map(\.request.cacheKey)
        #expect(keys.count == 2 && keys[0].contains("offset=3") && keys[1].contains("offset=6"))
        #expect(keys.allSatisfy { $0.contains("limit=3") })
    }

    /// Apple da páginas más pequeñas de lo que se le pide.
    @Test func shorterPagesAreAskedForWithTheirSize() throws {
        let recipe = ListRecipe<Album, [String]>(first: .libraryAlbums(limit: 100), freshness: .seconds(60)) { $0.map(\.id) }
        var progress = recipe.start()
        try recipe.absorb(body(["a", "b"], next: "/v1/me/library/albums?offset=2", total: 5), step: 0, into: &progress)
        let keys = recipe.pendingSteps(after: progress, context: testContext).map(\.request.cacheKey)
        #expect(keys.count == 2 && keys[0].contains("offset=2") && keys[1].contains("offset=4"))
        #expect(keys.allSatisfy { $0.contains("limit=2") && !$0.contains("limit=100") })
    }

    @Test func withTotalAsksForAllRemainingPagesAtOnce() throws {
        var progress = recipe.start()
        try recipe.absorb(body(["a", "b"], next: "/v1/me/library/albums?offset=2", total: 7), step: 0, into: &progress)
        let steps = recipe.pendingSteps(after: progress, context: testContext)
        #expect(steps.map(\.id) == [1, 2, 3])
        #expect(steps.map { $0.request.cacheKey.contains("offset=\($0.id * 2)") } == [true, true, true])
        // Todas conservan el tamaño de página y el idioma.
        #expect(steps.allSatisfy { $0.request.cacheKey.contains("limit=2") && $0.request.cacheKey.contains("l=en-GB") })
    }

    @Test func pagesArrivingOutOfOrderDoNotReorderItems() throws {
        var progress = recipe.start()
        try recipe.absorb(body(["a", "b"], next: "/v1/me/library/albums?offset=2", total: 6), step: 0, into: &progress)
        try recipe.absorb(body(["e", "f"], total: 6), step: 2, into: &progress)
        #expect(recipe.output(from: progress) == ["a", "b"])
        #expect(recipe.pendingSteps(after: progress, context: testContext).map(\.id) == [1])
        try recipe.absorb(body(["c", "d"], next: "/v1/me/library/albums?offset=4", total: 6), step: 1, into: &progress)
        #expect(recipe.output(from: progress) == ["a", "b", "c", "d", "e", "f"])
        #expect(recipe.pendingSteps(after: progress, context: testContext).isEmpty)
    }

    @Test func withoutTotalFollowsNextOneAtATime() throws {
        var progress = recipe.start()
        try recipe.absorb(body(["a", "b"], next: "/v1/me/library/albums?offset=2"), step: 0, into: &progress)
        var steps = recipe.pendingSteps(after: progress, context: testContext)
        try #require(steps.map(\.id) == [1])
        #expect(steps[0].request.cacheKey.contains("offset=2"))
        // Apple no repite `limit` en `next`: hay que reponerlo.
        #expect(steps[0].request.cacheKey.contains("limit=2"))
        try recipe.absorb(body(["c"]), step: 1, into: &progress)
        steps = recipe.pendingSteps(after: progress, context: testContext)
        #expect(steps.isEmpty)
        #expect(recipe.output(from: progress) == ["a", "b", "c"])
    }

    @Test func stopsAtTheMaximum() throws {
        var capped = recipe
        capped.maximumItems = 3
        var progress = capped.start()
        try capped.absorb(body(["a", "b"], next: "/v1/me/library/albums?offset=2", total: 100), step: 0, into: &progress)
        #expect(capped.pendingSteps(after: progress, context: testContext).map(\.id) == [1])
        try capped.absorb(body(["c", "d"], next: "/v1/me/library/albums?offset=4", total: 100), step: 1, into: &progress)
        #expect(capped.pendingSteps(after: progress, context: testContext).isEmpty)
        #expect(capped.output(from: progress) == ["a", "b", "c"])

        // Lo mismo sin total.
        progress = capped.start()
        try capped.absorb(body(["a", "b"], next: "/v1/me/library/albums?offset=2"), step: 0, into: &progress)
        try capped.absorb(body(["c", "d"], next: "/v1/me/library/albums?offset=4"), step: 1, into: &progress)
        #expect(capped.pendingSteps(after: progress, context: testContext).isEmpty)
    }

    @Test func singlePageNeedsNothingElse() throws {
        var progress = recipe.start()
        try recipe.absorb(body(["a"], total: 1), step: 0, into: &progress)
        #expect(recipe.pendingSteps(after: progress, context: testContext).isEmpty)
        #expect(recipe.output(from: progress) == ["a"])
    }

    @Test func emptyListIsAValidResult() throws {
        var progress = recipe.start()
        try recipe.absorb(body([]), step: 0, into: &progress)
        #expect(recipe.pendingSteps(after: progress, context: testContext).isEmpty)
        #expect(recipe.output(from: progress) == [])
    }

    @Test func rejectsStepsItDidNotAskFor() throws {
        var progress = recipe.start()
        #expect(throws: RecipeError.self) { try recipe.absorb(body(["x"]), step: 3, into: &progress) }
        #expect(throws: (any Error).self) { try recipe.absorb(Data("no es json".utf8), step: 0, into: &progress) }
    }
}

@Suite struct CollectionRecipeTests {
    let recipe = CollectionRecipe<Playlist>(head: .libraryPlaylist(id: "p.1"), freshness: .seconds(60), embeddedTracks: \.tracks) { playlist, tracks in
        .tracks(title: playlist.name, tracks.compactMap { DisplayMapper.track($0, showsArtwork: false, showsNumber: false) })
    }

    func head(tracks: [String], next: String?) -> Data {
        var relation: [String: Any] = ["data": tracks.map { Sample.song($0) }]
        if let next { relation["next"] = next }
        return Sample.data(Sample.page([Sample.playlist("p.1", name: "Mi lista", relationships: ["tracks": relation])]))
    }

    @Test func headWithAllTracksIsOneRequest() throws {
        var progress = recipe.start()
        #expect(recipe.pendingSteps(after: progress, context: testContext).map(\.id) == [0])
        try recipe.absorb(head(tracks: ["i.1", "i.2"], next: nil), step: 0, into: &progress)
        #expect(recipe.pendingSteps(after: progress, context: testContext).isEmpty)
        #expect(recipe.output(from: progress)?.trackTitles == ["Canción i.1", "Canción i.2"])
    }

    @Test func followsTheTracksRelationUntilItEnds() throws {
        var progress = recipe.start()
        try recipe.absorb(head(tracks: ["i.1"], next: "/v1/me/library/playlists/p.1/tracks?offset=1"), step: 0, into: &progress)
        var steps = recipe.pendingSteps(after: progress, context: testContext)
        try #require(steps.map(\.id) == [1])
        #expect(steps[0].request.cacheKey.contains("/v1/me/library/playlists/p.1/tracks"))
        #expect(steps[0].request.cacheKey.contains("offset=1"))
        try recipe.absorb(Sample.data(Sample.page([Sample.song("i.2")], next: "/v1/me/library/playlists/p.1/tracks?offset=2")), step: 1, into: &progress)
        steps = recipe.pendingSteps(after: progress, context: testContext)
        try #require(steps.map(\.id) == [2])
        #expect(steps[0].request.cacheKey.contains("offset=2"))
        try recipe.absorb(Sample.data(Sample.page([Sample.song("i.3")])), step: 2, into: &progress)
        #expect(recipe.pendingSteps(after: progress, context: testContext).isEmpty)
        #expect(recipe.output(from: progress)?.trackTitles == ["Canción i.1", "Canción i.2", "Canción i.3"])
    }

    @Test func stopsAtTheMaximum() throws {
        var capped = recipe
        capped.maximumTracks = 1
        var progress = capped.start()
        try capped.absorb(head(tracks: ["i.1", "i.2"], next: "/v1/me/library/playlists/p.1/tracks?offset=2"), step: 0, into: &progress)
        #expect(capped.pendingSteps(after: progress, context: testContext).isEmpty)
        #expect(capped.output(from: progress)?.trackTitles == ["Canción i.1"])
    }

    @Test func missingResourceIsNotFound() {
        var progress = recipe.start()
        #expect(throws: RecipeError.notFound) { try recipe.absorb(Sample.data(Sample.page([])), step: 0, into: &progress) }
        #expect(recipe.output(from: progress) == nil)
    }

    @Test func headWithoutTracksRelationShowsAnEmptyList() throws {
        var progress = recipe.start()
        try recipe.absorb(Sample.data(Sample.page([Sample.playlist("p.1", name: "Vacía")])), step: 0, into: &progress)
        #expect(recipe.pendingSteps(after: progress, context: testContext).isEmpty)
        #expect(recipe.output(from: progress) == .tracks(title: "Vacía", []))
    }
}

@Suite struct SidebarRecipeTests {
    let recipe = SidebarRecipe()

    @Test func loadsRootThenEachFolder() throws {
        var progress = recipe.start()
        var steps = recipe.pendingSteps(after: progress, context: testContext)
        try #require(steps.map(\.id) == [0])
        #expect(steps[0].request.cacheKey.contains("p.playlistsroot"))
        #expect(recipe.output(from: progress) == nil)

        try recipe.absorb(Sample.data(Sample.page([Sample.playlist("p.1", name: "Suelta"), Sample.folder("p.f1", name: "Carpeta"), Sample.folder("p.f2", name: "Otra")])), step: 0, into: &progress)
        steps = recipe.pendingSteps(after: progress, context: testContext)
        try #require(steps.map(\.id) == [1000, 2000])
        #expect(steps[0].request.cacheKey.contains("p.f1"))
        // Con solo la raíz ya se puede pintar; las carpetas salen vacías de momento.
        #expect(recipe.output(from: progress)?.map(\.name) == ["Suelta", "Carpeta", "Otra"])

        try recipe.absorb(Sample.data(Sample.page([Sample.playlist("p.2", name: "Dentro"), Sample.folder("p.f3", name: "Subcarpeta")])), step: 1000, into: &progress)
        try recipe.absorb(Sample.data(Sample.page([])), step: 2000, into: &progress)
        steps = recipe.pendingSteps(after: progress, context: testContext)
        #expect(steps.map(\.id) == [3000])
        try recipe.absorb(Sample.data(Sample.page([Sample.playlist("p.3", name: "Muy dentro")])), step: 3000, into: &progress)
        #expect(recipe.pendingSteps(after: progress, context: testContext).isEmpty)

        let tree = try #require(recipe.output(from: progress))
        try #require(tree.map(\.name) == ["Suelta", "Carpeta", "Otra"])
        #expect(tree[0].route == .playlist(id: "p.1", library: true))
        #expect(tree[1].route == nil)
        #expect(tree[1].children.map(\.name) == ["Dentro", "Subcarpeta"])
        #expect(tree[1].children.last?.children.map(\.name) == ["Muy dentro"])
        #expect(tree[2].children.isEmpty)
    }

    @Test func followsPaginationInsideAFolder() throws {
        var progress = recipe.start()
        try recipe.absorb(Sample.data(Sample.page([Sample.playlist("p.1")], next: "/v1/me/library/playlist-folders/p.playlistsroot/children?offset=1")), step: 0, into: &progress)
        let steps = recipe.pendingSteps(after: progress, context: testContext)
        try #require(steps.map(\.id) == [1])
        #expect(steps[0].request.cacheKey.contains("offset=1"))
        try recipe.absorb(Sample.data(Sample.page([Sample.playlist("p.2")])), step: 1, into: &progress)
        #expect(recipe.pendingSteps(after: progress, context: testContext).isEmpty)
        #expect(recipe.output(from: progress)?.map(\.id) == ["p.1", "p.2"])
    }

    @Test func aFolderThatContainsItselfDoesNotLoopForever() throws {
        var progress = recipe.start()
        try recipe.absorb(Sample.data(Sample.page([Sample.folder("p.f1", name: "Bucle")])), step: 0, into: &progress)
        try recipe.absorb(Sample.data(Sample.page([Sample.folder("p.f1", name: "Bucle")])), step: 1000, into: &progress)
        #expect(recipe.pendingSteps(after: progress, context: testContext).isEmpty)
        let tree = try #require(recipe.output(from: progress))
        #expect(tree.count == 1)
    }

    /// De una carpeta en la que no hay nada, Apple dice 404: la barra lateral sale entera.
    @Test func anEmptyFolderDoesNotTakeTheRestDown() async throws {
        let store = LocalStore.inMemory()
        let output = try await RecipeRunner.load(recipe, client: makeClient(server(code: "40403")), context: testContext, cache: store.responses)
        #expect(output?.map(\.name) == ["Vacía", "Suelta"] && output?.first?.children == [])
        // También se guarda que está vacía: la próxima vez la caché ya está completa.
        #expect(await eventually { RecipeRunner.cached(recipe, context: testContext, cache: store.responses)?.isComplete == true })
    }

    /// Cualquier otro 404 sigue siendo un fallo.
    @Test func aFolderThatIsNotFoundIsAnError() async throws {
        await #expect(throws: MusicAPIError.self) {
            _ = try await RecipeRunner.load(recipe, client: makeClient(server(code: "40400")), context: testContext, cache: LocalStore.inMemory().responses)
        }
    }

    private func server(code: String) -> StubServer {
        StubServer { url, _ in
            url.path.contains("p.f1") ? .init(status: 404, body: Data(#"{"errors":[{"status":"404","code":"\#(code)"}]}"#.utf8))
                : .json(Sample.page([Sample.folder("p.f1", name: "Vacía"), Sample.playlist("p.1", name: "Suelta")]))
        }
    }
}

@Suite struct RecipeRunnerTests {
    let recipe = ListRecipe<Album, [String]>(first: .libraryAlbums(limit: 2), freshness: .seconds(60)) { $0.map(\.id) }

    func server(total: Int = 6) -> StubServer {
        StubServer { url, _ in
            let offset = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "offset" }?.value.flatMap(Int.init) ?? 0
            let ids = (offset..<min(offset + 2, total)).map { "l.\($0)" }
            return .json(Sample.page(ids.map { Sample.album($0) }, next: offset + 2 < total ? "/v1/me/library/albums?offset=\(offset + 2)" : nil, total: total))
        }
    }

    @Test func loadsEverythingAndFillsTheCache() async throws {
        let store = LocalStore.inMemory(), start = Date()
        let server = server()
        let output = try await RecipeRunner.load(recipe, client: makeClient(server), context: testContext, cache: store.responses)
        #expect(output == ["l.0", "l.1", "l.2", "l.3", "l.4", "l.5"])
        #expect(server.count(path: "/v1/me/library/albums") == 3)

        // Guardar va en segundo plano.
        #expect(await eventually { (try? await store.responses.statistics().entryCount) == 3 })
        let hit = try #require(RecipeRunner.cached(recipe, context: testContext, cache: store.responses))
        #expect(hit.output == output)
        #expect(hit.isComplete)
        #expect(hit.age <= Date().timeIntervalSince(start) + 1)
    }

    @Test func reportsProgressAsPagesArrive() async throws {
        let store = LocalStore.inMemory()
        let reports = Reports()
        _ = try await RecipeRunner.load(recipe, client: makeClient(server()), context: testContext, cache: store.responses, concurrency: 1) { await reports.add($0) }
        let all = await reports.all
        #expect(all.count == 3)
        #expect(all.first == ["l.0", "l.1"])
        #expect(all.last?.count == 6)
    }

    @Test func cacheWithAMissingPageIsPartial() async throws {
        let store = LocalStore.inMemory()
        _ = try await RecipeRunner.load(recipe, client: makeClient(server()), context: testContext, cache: store.responses)
        #expect(await eventually { (try? await store.responses.statistics().entryCount) == 3 })
        let lastKey = RawRequest(APIRequest<Page<Album>>.libraryAlbums(limit: 2).at(offset: 4), context: testContext).cacheKey
        #expect(try await store.responses.remove(forKey: lastKey))

        let hit = try #require(RecipeRunner.cached(recipe, context: testContext, cache: store.responses))
        #expect(hit.output == ["l.0", "l.1", "l.2", "l.3"])
        #expect(!hit.isComplete)
    }

    @Test func emptyCacheGivesNothing() {
        #expect(RecipeRunner.cached(recipe, context: testContext, cache: LocalStore.inMemory().responses) == nil)
    }

    @Test func anotherLanguageOrStorefrontDoesNotReuseTheCache() async throws {
        let store = LocalStore.inMemory()
        _ = try await RecipeRunner.load(recipe, client: makeClient(server()), context: testContext, cache: store.responses)
        #expect(await eventually { (try? await store.responses.statistics().entryCount) == 3 })
        #expect(RecipeRunner.cached(recipe, context: APIContext(storefront: "es", language: "es-ES"), cache: store.responses) == nil)
    }

    @Test func aFailingPageFailsTheLoadButKeepsWhatWasDownloaded() async throws {
        let store = LocalStore.inMemory()
        let failing = StubServer { url, _ in
            url.query?.contains("offset=2") == true ? .offline : .json(Sample.page([Sample.album("l.0"), Sample.album("l.1")], next: "/v1/me/library/albums?offset=2"))
        }
        await #expect(throws: MusicAPIError.self) {
            _ = try await RecipeRunner.load(recipe, client: makeClient(failing), context: testContext, cache: store.responses)
        }
        #expect(await eventually { (try? await store.responses.statistics().entryCount) == 1 })
        let hit = try #require(RecipeRunner.cached(recipe, context: testContext, cache: store.responses))
        #expect(hit.output == ["l.0", "l.1"])
        #expect(!hit.isComplete)
    }

    @Test func neverRunsMoreRequestsAtOnceThanAllowed() async throws {
        let gauge = Gauge()
        let slow = StubServer { url, _ in
            gauge.enter()
            // Se descuenta justo antes de contestar: después, la siguiente podría llegar sin que se hubiera ido esta.
            let answer = Gate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) {
                gauge.leave()
                answer.open()
            }
            let offset = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "offset" }?.value.flatMap(Int.init) ?? 0
            var reply = StubServer.Reply.json(Sample.page([Sample.album("l.\(offset)"), Sample.album("l.\(offset + 1)")], next: offset < 38 ? "/v1/me/library/albums?offset=\(offset + 2)" : nil, total: 40))
            reply.gate = answer
            return reply
        }
        let output = try await RecipeRunner.load(recipe, client: makeClient(slow), context: testContext, cache: LocalStore.inMemory().responses, concurrency: 3)
        #expect(output?.count == 40)
        #expect(gauge.peak <= 3)
        #expect(gauge.peak >= 2)
    }
}

actor Reports {
    private(set) var all: [[String]] = []
    func add(_ value: [String]) { all.append(value) }
}

/// Cuenta cuántas peticiones hay en vuelo a la vez.
final class Gauge: Sendable {
    private let state = Mutex<(current: Int, peak: Int)>((0, 0))
    func enter() { state.withLock { $0.current += 1; $0.peak = max($0.peak, $0.current) } }
    func leave() { state.withLock { $0.current -= 1 } }
    var peak: Int { state.withLock { $0.peak } }
}

@MainActor
@Suite(.timeLimit(.minutes(1))) struct RouteLoaderTests {
    /// Lo guardado a medias se pinta, pero no se puede tomar por la página entera.
    @Test func aPartialCacheIsNotTheWholePage() async throws {
        let store = LocalStore.inMemory()
        try store.state.set(testContext, for: .apiContext)
        let server = StubServer { url, _ in
            let isFirst = url.query?.contains("offset") != true
            return .json(Sample.page([Sample.album(isFirst ? "a" : "b")], next: isFirst ? "/v1/me/library/albums?offset=1" : nil, total: 2))
        }
        let recipe = ListRecipe<Album, PageContent>(first: .libraryAlbums(limit: 1), freshness: .seconds(60)) { .grid(title: "Álbumes", $0.map { MediaCard(id: $0.id, title: "") }) }
        func loader() -> RouteLoader<ListRecipe<Album, PageContent>> { RouteLoader(name: "prueba", recipe: recipe, access: makeAccess(server, store: store), cache: store.responses) }

        let head = Sample.data(Sample.page([Sample.album("a")], next: "/v1/me/library/albums?offset=1", total: 2))
        try await store.responses.store(head, forKey: RawRequest(recipe.first, context: testContext).cacheKey)
        let partial = loader()
        #expect(partial.cachedState()?.content?.cardTitles.count == 1 && partial.cachedState()?.isPartial == true)

        let whole = await collect(partial.subscribe()) { !$0.isRefreshing }.last
        #expect(whole?.content?.cardTitles.count == 2 && whole?.isPartial == false)
        #expect(await eventually { (try? await store.responses.statistics().entryCount) == 2 })
        #expect(loader().cachedState()?.isPartial == false)
    }

    /// Falla la primera vez, y solo cuando la prueba quiere.
    private struct Stubborn: PageRecipe {
        let absorbed = Shared(0), mayFail = Shared(false)
        var freshness: Duration { .seconds(60) }
        func start() -> Bool { false }
        func pendingSteps(after progress: Bool, context: APIContext) -> [RecipeStep] {
            progress ? [] : [RecipeStep(id: 0, request: RawRequest(APIRequest<Page<Album>>.libraryAlbums(limit: 1), context: context))]
        }
        func absorb(_ body: Data, step: Int, into progress: inout Bool) throws {
            let isFirst = absorbed.withLock { count in
                count += 1
                return count == 1
            }
            if isFirst {
                while !mayFail.withLock({ $0 }) { usleep(1000) }
                throw RecipeError.unexpectedStep
            }
            progress = true
        }
        func output(from progress: Bool) -> PageContent? { progress ? .grid(title: "Nueva", []) : nil }
    }

    /// El fallo de una carga cancelada que ya tiene otra en su lugar no se enseña encima de la nueva.
    @Test func aCancelledFailureIsNotShown() async throws {
        let store = LocalStore.inMemory(), recipe = Stubborn(), gate = Gate()
        try store.state.set(testContext, for: .apiContext)
        let server = StubServer { _, previous in
            var reply = StubServer.Reply()
            if previous > 0 { reply.gate = gate }
            return reply
        }
        let loader = RouteLoader(name: "prueba", recipe: recipe, access: makeAccess(server, store: store), cache: store.responses)
        let seen = Shared<[PageState]>([]), states = loader.subscribe()
        let listening = Task { for await state in states { seen.withLock { $0.append(state) } } }
        defer { listening.cancel() }
        #expect(await eventually { recipe.absorbed.withLock { $0 } == 1 })
        loader.invalidate()
        #expect(await eventually { server.received.count == 2 })
        recipe.mayFail.withLock { $0 = true }
        try await Task.sleep(for: .milliseconds(100))
        #expect(loader.isLoading, "la nueva sigue en marcha")
        gate.open()
        #expect(await eventually { seen.withLock { $0.last?.content != nil } })
        #expect(seen.withLock { $0.allSatisfy { $0.errorMessage == nil } })
    }
}
