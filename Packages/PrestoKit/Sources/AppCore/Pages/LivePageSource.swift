import Foundation
import Metrics
import PrestoUI
import Store

/// Fuente de datos real de la interfaz: la API de Apple Music con la caché delante.
@MainActor
public final class LivePageSource: PageSource {
    private let access: APIAccess
    private let cache: ResponseCache
    private let recipes: (Route) -> any PageRecipe<PageContent>
    private var loaders: [Route: any RouteLoading] = [:]
    /// Rutas por orden de uso, la más reciente al final.
    private var recency: [Route] = []
    /// Páginas que se conservan montadas en memoria para volver a ellas sin leer el disco.
    private let capacity: Int
    /// Quien reproduce. Sin él, pulsar una canción no hace nada.
    var player: PlayerCoordinator?

    init(access: APIAccess, cache: ResponseCache, capacity: Int = 24, recipes: @escaping (Route) -> any PageRecipe<PageContent> = Recipes.recipe(for:)) {
        self.access = access
        self.cache = cache
        self.capacity = capacity
        self.recipes = recipes
        access.onContextChange = { [weak self] in self?.reset() }
    }

    public func cachedState(for route: Route) -> PageState? {
        loader(for: route).cachedState()
    }

    public func states(for route: Route) -> AsyncStream<PageState> {
        loader(for: route).subscribe()
    }

    public func prefetch(_ route: Route) {
        loader(for: route).prefetch()
    }

    public func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> {
        let (stream, continuation) = AsyncStream<[SidebarPlaylist]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let recipe = SidebarRecipe()
        if let context = access.context, let hit = RecipeRunner.cached(recipe, context: context, cache: cache) {
            continuation.yield(hit.output)
        }
        let task = Task { [access, cache] in
            let interval = Metrics.begin("sidebar.fromNetwork")
            do {
                let ready = try await access.ready()
                if let playlists = try await RecipeRunner.load(recipe, client: ready.client, context: ready.context, cache: cache) {
                    continuation.yield(playlists)
                }
                interval.end("ok")
            } catch {
                interval.end("error")
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    public func play(_ track: TrackRow, in route: Route) {
        // La página pulsada está montada: su contenido sale de memoria, sin leer el disco.
        player?.play(track, in: cachedState(for: route)?.content, routeName: route.name)
    }

    /// Número de páginas montadas en memoria.
    var loadedRouteCount: Int { loaders.count }

    // MARK: Cargadores

    private func loader(for route: Route) -> any RouteLoading {
        recency.removeAll { $0 == route }
        recency.append(route)
        if let loader = loaders[route] { return loader }
        let loader = makeLoader(recipes(route), name: route.name)
        loaders[route] = loader
        evict()
        return loader
    }

    private func makeLoader<Recipe: PageRecipe<PageContent>>(_ recipe: Recipe, name: String) -> any RouteLoading {
        RouteLoader(name: name, recipe: recipe, access: access, cache: cache)
    }

    /// Suelta las páginas menos usadas que nadie está mirando.
    private func evict() {
        var excess = loaders.count - capacity
        guard excess > 0 else { return }
        for route in recency.dropLast() where excess > 0 {
            guard let loader = loaders[route], !loader.isBusy else { continue }
            loaders[route] = nil
            excess -= 1
        }
        recency.removeAll { loaders[$0] == nil }
    }

    /// La cuenta ha cambiado de tienda: nada de lo montado vale.
    private func reset() {
        loaders.values.forEach { $0.cancel() }
        loaders = [:]
        recency = []
    }
}
