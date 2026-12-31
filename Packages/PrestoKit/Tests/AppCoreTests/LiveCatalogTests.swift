import Foundation
import MusicAPI
import PrestoUI
import Store
import Testing
@testable import AppCore

/// Las páginas de catálogo, de punta a punta contra Apple: petición, decodificación y traducción.
/// Desactivada por defecto: `PRESTO_LIVE_TESTS=1 swift test`. Solo GET y sin token de usuario.
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PRESTO_LIVE_TESTS"] == "1"))
struct LiveCatalogTests {
    @Test func everyCatalogPageHasContent() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "presto-live-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let tokens = WebDeveloperTokenProvider(cacheFile: folder.appending(path: "token.json"))
        _ = try await tokens.developerToken()
        // Sin token de usuario, lo que depende de la cuenta falla antes de salir a la red.
        let client = MusicAPIClient(developerTokens: tokens, userTokens: nil, storefront: "es", language: "en-GB", retryPolicy: RetryPolicy(rateLimitRetries: 0))
        let store = LocalStore.inMemory()

        func load(_ route: Route) async throws -> PageContent {
            func run(_ recipe: some PageRecipe<PageContent>) async throws -> PageContent? {
                try await RecipeRunner.load(recipe, client: client, context: testContext, cache: store.responses)
            }
            let start = ContinuousClock.now
            let content = try #require(try await run(Recipes.recipe(for: route)))
            let elapsed = start.duration(to: .now).formatted(.units(allowed: [.milliseconds]))
            print("\(route.name): «\(content.title)» · \(elapsed) · \(content.shelves.count) filas, \(content.cards.count) tarjetas, \(content.trackTitles.count) canciones")
            #expect(!content.shelves.isEmpty || !content.cards.isEmpty || !content.trackTitles.isEmpty, "\(route.name)")
            return content
        }

        let browse = try await load(.browse)
        #expect(browse.shelves.count >= 10)
        let radio = try await load(.radio)
        #expect(radio.shelves.first?.items.allSatisfy { if case .station(_, isLive: true) = $0.playable { true } else { false } } == true)
        let artist = try await load(.artist(id: "313845115", library: false))
        let album = try await load(.album(id: "1848167516", library: false))
        let playlist = try await load(.playlist(id: "pl.e88ddddd4fca4fa2bdc7ed276c7d9b35", library: false))
        let landing = try await load(.search)
        let search = LiveSearchSource(access: makeAccess(StubServer { _, _ in .offline }, store: store))
        let results = try await load(try #require(search.results(for: "rosalia")))

        // «Ver todo» de cada clase de página, un programa de radio y los enlaces de la búsqueda.
        var routes = [browse.shelves.first { $0.seeAll != nil }?.seeAll, radio.shelves.last?.items.first?.route]
        guard case .artist(let header, _) = artist else { throw CocoaError(.coderInvalidValue) }
        routes += [header.highlights?.seeAll, artist.shelves.first { $0.id == ViewName.similarArtists }?.seeAll]
        routes += [album, playlist].map { $0.shelves.last { $0.seeAll != nil }?.seeAll }
        routes += ["songs", "albums"].map { id in results.shelves.first { $0.id == id }?.seeAll }
        routes += [landing.shelves.first?.items.first?.route, landing.shelves.flatMap(\.items).first { $0.title == "Charts" }?.route]
        for route in routes { _ = try await load(try #require(route)) }
    }
}
