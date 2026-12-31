import Foundation
import MusicAPI
import PrestoUI
import Store
import Testing
@testable import AppCore

/// Mide lo que tarda una página de catálogo en salir de la caché en disco: leer, descomprimir,
/// decodificar y traducir. Es lo que espera el primer fotograma. Para que valgan las cifras:
///
///     swift test -c release -Xswiftc -enable-testing --filter CachePaintPerformanceTests
@Suite(.serialized) struct CachePaintPerformanceTests {
    /// Carpeta con las respuestas públicas enteras: `api-recon/raw` dentro de `PRESTO_FIXTURES_DIR`. Sin ella, se salta.
    private static let recordings = URL(filePath: ProcessInfo.processInfo.environment["PRESTO_FIXTURES_DIR"] ?? "/var/empty")
        .appending(path: "api-recon/raw")

    @Test(.enabled(if: FileManager.default.fileExists(atPath: recordings.path)))
    func recordedPages() async throws {
        try await measure("Novedades", .browse, ["new-tiles-min"], minimum: 18)
        try await measure("Radio", .radio, ["radio-tiles-min"], minimum: 15)
        try await measure("artista", .artist(id: "313845115", library: false), ["artist-norel"], minimum: 6)
        try await measure("álbum con pie", .album(id: "1848167516", library: false), ["album-norel"], minimum: 4)
        try await measure("resultados de búsqueda", .shelf(id: "search:rosalia", title: ""), ["search-final"], minimum: 6)
    }

    private func measure(_ name: String, _ route: Route, _ files: [String], minimum: Int) async throws {
        try await measure(name, Recipes.recipe(for: route), files, minimum: minimum)
    }

    private func measure<Recipe: PageRecipe<PageContent>>(_ name: String, _ recipe: Recipe, _ files: [String], minimum: Int) async throws {
        let store = try LocalStore.temporary()
        let steps = recipe.pendingSteps(after: recipe.start(), context: testContext)
        var bytes = 0
        for (step, file) in zip(steps, files) {
            let body = try Data(contentsOf: Self.recordings.appending(path: file + ".json"))
            bytes += body.count
            try await store.responses.store(body, forKey: step.request.cacheKey)
        }
        let clock = ContinuousClock()
        var shelves = 0
        let times = (0..<31).map { _ in
            clock.measure { shelves = RecipeRunner.cached(recipe, context: testContext, cache: store.responses)?.output.shelves.count ?? 0 }
        }
        #expect(shelves >= minimum, "\(name)")
        let sorted = times.sorted()
        func text(_ time: Duration) -> String { String(format: "%.1f ms", Double(time.components.attoseconds) / 1e15) }
        print("caché → \(name): \(bytes / 1024) KB · primera \(text(times[0])) · mediana \(text(sorted[15])) · máximo \(text(sorted[30])) · \(shelves) filas")
        #expect(sorted[15] < .seconds(1))
    }
}
