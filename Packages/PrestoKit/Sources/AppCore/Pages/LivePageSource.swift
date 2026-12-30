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
    /// Tarjeta pulsada cuyas canciones se están pidiendo. Otra orden de reproducir la cancela.
    private var cardTask: Task<Void, Never>?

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

    // MARK: Reproducir

    public func play(_ track: TrackRow, in route: Route) {
        cardTask?.cancel()
        // La página pulsada está montada: su contenido sale de memoria, sin leer el disco.
        player?.play(track, in: cachedState(for: route)?.content, routeName: route.name)
    }

    public func playAll(in route: Route, shuffled: Bool) {
        cardTask?.cancel()
        player?.playAll(in: cachedState(for: route)?.content, shuffled: shuffled, routeName: route.name)
    }

    public func playNext(_ track: TrackRow, in route: Route) {
        player?.enqueue(track, in: cachedState(for: route)?.content, next: true)
    }

    public func playLast(_ track: TrackRow, in route: Route) {
        player?.enqueue(track, in: cachedState(for: route)?.content, next: false)
    }

    /// Reproduce un álbum, una playlist o una emisora desde su tarjeta, sin entrar en ella.
    public func play(_ card: MediaCard) {
        guard let player, let route = card.route else { return }
        cardTask?.cancel()
        if case .station = route { return player.playStation(card) }
        // Si la página ya está guardada, suena en el acto.
        if player.playAll(in: cachedState(for: route)?.content, shuffled: false, routeName: route.name) { return }
        player.showLoading(card)
        cardTask = Task { [weak self] in
            guard let self else { return }
            for await state in self.states(for: route) {
                if Task.isCancelled { return }
                if player.playAll(in: state.content, shuffled: false, routeName: route.name) { return }
                // Ha llegado la página y no tiene nada reproducible, o ha fallado sin nada guardado.
                if state.errorMessage != nil || (state.content != nil && !state.isRefreshing) { break }
            }
            if !Task.isCancelled { player.cancelLoading() }
        }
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
