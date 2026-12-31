import Foundation
import MusicAPI
import PrestoUI
import Store
import Testing
@testable import AppCore

/// Servidor con las respuestas de catálogo grabadas.
private func catalogServer(account: Bool = true, fails: @escaping @Sendable (URL) -> Bool = { _ in false }) -> StubServer {
    StubServer { url, _ in
        if fails(url) { return .offline }
        let query = url.query ?? ""
        let name: String? = switch url.path {
        case "/v1/editorial/es/groupings": query.contains("name=music") ? "editorial-grouping-music" : "editorial-grouping-radio"
        case "/v1/me/recent/radio-stations" where account: "me-recent-radio-stations"
        case "/v1/catalog/es/stations" where account: "me-personal-station"
        case "/v1/me/library/artists/r.1/catalog": "me-library-artist-catalog"
        case "/v1/catalog/es/artists/9200001": "artist-detail"
        case "/v1/editorial/es/rooms/6851889799": "editorial-room-albums"
        default: nil
        }
        guard let name, let body = try? fixture(name) else {
            return .init(status: 403, body: Data(#"{"errors":[{"status":"403","code":"40300","title":"Forbidden"}]}"#.utf8))
        }
        return .init(body: body)
    }
}

@MainActor
@Suite struct CatalogLoadingTests {
    private func makeSource(_ server: StubServer, _ store: LocalStore) throws -> LivePageSource {
        try store.state.set(testContext, for: .apiContext)
        let access = makeAccess(server, store: store)
        return LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
    }

    private func load(_ route: Route, _ source: LivePageSource) async -> PageState? {
        await collect(source.states(for: route)) { !$0.isRefreshing && ($0.content != nil || $0.errorMessage != nil) }.last
    }

    private func entries(_ store: LocalStore, _ count: Int) async -> Bool {
        await eventually { (try? await store.responses.statistics().entryCount) == count }
    }

    @Test func pagesPaintFromDiskOnTheNextLaunch() async throws {
        let store = try LocalStore.temporary()
        let first = try makeSource(catalogServer(), store)
        for route in [Route.browse, .radio, .artist(id: "9200001", library: false)] { #expect(await load(route, first)?.errorMessage == nil) }
        // Novedades, tres de Radio y una del artista.
        #expect(await entries(store, 5))

        let offline = catalogServer { _ in true }
        let second = try makeSource(offline, store)
        #expect(second.cachedState(for: .browse)?.content?.shelves.count == 8)
        #expect(second.cachedState(for: .radio)?.content?.shelves.map(\.id).contains("own-stations") == true)
        #expect(second.cachedState(for: .artist(id: "9200001", library: false))?.content?.title == "ROSALÍA")
        // Todo es reciente y está completo: no se pide nada.
        #expect(await load(.radio, second)?.errorMessage == nil)
        #expect(offline.received.isEmpty)
    }

    @Test func radioLoadsWithoutTheAccountParts() async throws {
        let store = try LocalStore.temporary()
        let state = await load(.radio, try makeSource(catalogServer(account: false), store))
        #expect(state?.errorMessage == nil)
        #expect(state?.content?.shelves.first?.title == "On Air Now")
        #expect(state?.content?.shelves.contains { $0.id == "own-stations" } == false)
        #expect(await entries(store, 1))
        // Lo guardado está incompleto: se pinta y se vuelve a intentar.
        let context = testContext
        let hit = try #require(RecipeRunner.cached(RadioRecipe(freshness: .zero, title: ""), context: context, cache: store.responses))
        #expect(!hit.isComplete && hit.output.shelves.count == 6)
    }

    @Test func aFailedOptionalPartKeepsWhatWasSaved() async throws {
        let store = try LocalStore.temporary()
        _ = await load(.radio, try makeSource(catalogServer(), store))
        #expect(await entries(store, 3))
        let recipe = RadioRecipe(freshness: .zero, title: "")
        let output = try await RecipeRunner.load(recipe, client: makeClient(catalogServer(account: false)), context: testContext, cache: store.responses)
        #expect(output?.shelves.dropFirst().first?.id == "own-stations")
    }

    @Test func aFailedMainPartIsAnError() async throws {
        let source = try makeSource(catalogServer { $0.path.contains("/editorial/") }, LocalStore.inMemory())
        #expect(await load(.radio, source) == PageState(errorMessage: Strings.text("error.offline")))
        #expect(await load(.browse, source)?.errorMessage == Strings.text("error.offline"))
        #expect(await load(.artist(id: "r.2", library: true), source)?.errorMessage == Strings.text("error.account"))
    }

    @Test func aRoomWithoutItsSecondPageIsPartial() async throws {
        let store = try LocalStore.temporary()
        let route = Route.shelf(id: "room:6851889799", title: "New This Week")
        let source = try makeSource(catalogServer(), store)
        let state = await load(route, source)
        // La primera página se queda a la vista aunque la segunda falle.
        #expect(state?.content?.cards.count == 4 && state?.errorMessage != nil)
        #expect(await entries(store, 1))
        #expect(try makeSource(catalogServer(), store).cachedState(for: route)?.content?.cards.first?.title == "HOMELESS")
    }
}

@MainActor
@Suite struct SearchSourceTests {
    /// - Parameter gates: retienen la respuesta a ese texto hasta que se abre.
    private func server(holding gates: [String: Gate] = [:]) -> StubServer {
        StubServer { url, _ in
            let term = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "term" }?.value
            return .init(body: (try? fixture("search-suggestions")) ?? Data(), gate: term.flatMap { gates[$0] })
        }
    }

    private func source(_ server: StubServer, delay: Duration = .zero) throws -> LiveSearchSource {
        let store = LocalStore.inMemory()
        try store.state.set(testContext, for: .apiContext)
        return LiveSearchSource(access: makeAccess(server, store: store), delay: delay)
    }

    @Test func suggestionsMixTextsAndItems() async throws {
        let suggestions = try await source(server()).suggestions(for: "rosal")
        try #require(suggestions.count == 8)
        #expect(suggestions[1] == .term(search: "rosalia lux", display: "rosalia lux"))
        let items = suggestions.compactMap { if case .item(let card) = $0 { card } else { nil } }
        try #require(items.map(\.title) == ["ROSALÍA", "LUX", "LUX (Complete Works)", "La Perla", "ROSALÍA Essentials"])
        #expect(items[0].subtitle == Strings.text("kind.artist") && items[0].shape == .circle)
        #expect(items[1].subtitle == Strings.text("kind.album") + " · ROSALÍA")
        guard case .track? = items[3].playable else { Issue.record("la canción no se puede reproducir"); return }
    }

    @Test func emptyTextAsksNothing() async throws {
        let server = server()
        let source = try source(server)
        #expect(try await source.suggestions(for: "").isEmpty)
        #expect(try await source.suggestions(for: "  \n").isEmpty)
        #expect(server.received.isEmpty)
    }

    @Test func aNewKeystrokeCancelsThePreviousOne() async throws {
        // Sin abrirlas nunca: si no se cancelaran, no acabarían.
        let server = server(holding: ["ro": Gate(), "rosa": Gate()])
        let source = try source(server)
        let first = Task { try await source.suggestions(for: "ro") }
        #expect(await eventually { server.received.count == 1 })
        let second = Task { try await source.suggestions(for: "ros") }
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(try await second.value.count == 8)
        // Borrar todo también cancela.
        let third = Task { try await source.suggestions(for: "rosa") }
        #expect(await eventually { server.received.count == 3 })
        #expect(try await source.suggestions(for: "").isEmpty)
        await #expect(throws: CancellationError.self) { try await third.value }
    }

    @Test func fastTypingAsksOnlyForTheLastText() async throws {
        let server = server()
        let source = try source(server, delay: .milliseconds(100))
        let tasks = ["r", "ro", "ros"].map { text in Task { try await source.suggestions(for: text) } }
        #expect(try await tasks[2].value.count == 8)
        #expect(server.received.count == 1 && server.received[0].query?.contains("term=ros&") == true)
    }

    @Test func goingBackToATextIsInstant() async throws {
        let server = server()
        let source = try source(server)
        let first = try await source.suggestions(for: "ros")
        #expect(try await source.suggestions(for: " ros ") == first)
        #expect(server.received.count == 1)
    }

    /// ⌘R con las sugerencias a la vista: si salieran de memoria, no haría nada.
    @Test func askingAgainGoesToTheNetwork() async throws {
        let server = server()
        let source = try source(server)
        _ = try await source.suggestions(for: "ros")
        #expect(try await source.suggestions(for: "ros", isRepeat: true).count == 8)
        #expect(server.received.count == 2)
    }

    @Test func failuresAreReported() async throws {
        let source = try source(StubServer { _, _ in .offline })
        await #expect(throws: MusicAPIError.self) { try await source.suggestions(for: "ros") }
    }

    @Test func resultsAreAPage() throws {
        let source = try source(server())
        #expect(source.results(for: "  la   perla ") == .shelf(id: "search:la perla", title: "la perla"))
        #expect(source.results(for: " ") == nil)
    }
}
