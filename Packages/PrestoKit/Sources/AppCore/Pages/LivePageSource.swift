import Foundation
import LibrarySync
import Metrics
import PrestoUI
import Store

/// Fuente de datos real de la interfaz: la biblioteca local para lo que es del usuario y la API de
/// Apple Music, con la caché delante, para lo demás.
@MainActor
public final class LivePageSource: PageSource {
    private let access: APIAccess
    private let cache: ResponseCache
    private let library: LibraryService
    private let sidebar: SidebarFeed
    private let recipes: (Route) -> any PageRecipe<PageContent>
    private var loaders: [Route: any RouteLoading] = [:]
    /// Rutas por orden de uso, la más reciente al final.
    private var recency: [Route] = []
    /// Páginas que se conservan montadas en memoria para volver a ellas sin leer el disco.
    private let capacity: Int

    init(access: APIAccess, cache: ResponseCache, library: LibraryService, capacity: Int = 24, recipes: @escaping (Route) -> any PageRecipe<PageContent> = Recipes.recipe(for:)) {
        self.access = access
        self.cache = cache
        self.library = library
        sidebar = SidebarFeed(access: access, cache: cache, library: library)
        self.capacity = capacity
        self.recipes = recipes
        access.onContextChange = { [weak self] in self?.reset() }
        library.onChange = { [weak self] in self?.libraryChanged($0) }
        library.onAccountChange = { [weak self] in await self?.accountChanged() }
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
        sidebar.subscribe()
    }

    public func play(_ track: TrackRow, in route: Route) {
        // La reproducción llega en la fase 2.
        Metrics.event("player.requested", route.name)
    }

    /// Busca en la biblioteca local mientras se escribe. No toca la red y cuesta menos de 1 ms, así
    /// que se puede llamar con cada letra desde el hilo principal.
    public func searchLibrary(_ text: String, limitPerKind: Int = 20) -> LibrarySearchContent {
        (try? library.store.search(text, limitPerKind: limitPerKind)).map(LibrarySearchContent.init) ?? LibrarySearchContent()
    }

    /// Número de páginas montadas en memoria.
    var loadedRouteCount: Int { loaders.count }

    /// Alguna página está pidiendo datos.
    var isLoading: Bool { loaders.values.contains(where: \.isLoading) }

    // MARK: Cargadores

    private func loader(for route: Route) -> any RouteLoading {
        recency.removeAll { $0 == route }
        recency.append(route)
        if let loader = loaders[route] { return loader }
        let loader: any RouteLoading
        if let page = LibraryPage(route) {
            loader = LibraryRouteLoader(name: route.name, page: page, library: library) { [unowned self] in apiLoader(for: route) }
        } else {
            loader = apiLoader(for: route)
        }
        loaders[route] = loader
        evict()
        return loader
    }

    private func apiLoader(for route: Route) -> any RouteLoading {
        let recipe = recipes(route)
        return makeLoader(recipe, name: route.name)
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

    private func libraryChanged(_ changes: Set<LibraryChange>) {
        loaders.values.forEach { $0.libraryChanged(changes) }
        sidebar.libraryChanged(changes)
    }

    /// La cuenta del sistema es otra: fuera las respuestas guardadas de la anterior.
    private func accountChanged() async {
        _ = try? await cache.removeAll(withPrefix: "/v1/me/")
        await access.verifyStorefront()
        loaders.values.forEach { $0.invalidate() }
    }

    /// La cuenta ha cambiado de tienda: nada de lo montado vale.
    private func reset() {
        loaders.values.forEach { $0.cancel() }
        loaders = [:]
        recency = []
    }
}
