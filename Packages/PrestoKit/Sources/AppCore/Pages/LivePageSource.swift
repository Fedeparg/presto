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
    /// Quien reproduce. Sin él, pulsar una canción no hace nada.
    var player: PlayerCoordinator? {
        didSet { player?.onError = { [weak self] in self?.notices.send(ErrorText.describe($0)) } }
    }
    /// Avisos que no son de la edición de la biblioteca: lo que no se ha podido reproducir.
    private let ownNotices = NoticeHub()
    private var notices: NoticeHub { editor?.hub ?? ownNotices }
    /// Quien edita la biblioteca. Sin él, o desactivado, no se ofrece ninguna orden.
    var editor: LibraryEditor? {
        didSet {
            editor?.onChange = { [weak self] in self?.libraryEdited($0) }
            editor?.onFavoriteChange = { [weak self] in self?.favoriteFeed.edited($0, $1) }
        }
    }
    let favoriteFeed: FavoriteFeed
    /// Tarjeta pulsada cuyas canciones se están pidiendo. Otra orden de reproducir la cancela.
    private var cardTask: Task<Void, Never>?

    init(access: APIAccess, cache: ResponseCache, library: LibraryService, capacity: Int = 24, recipes: @escaping (Route) -> any PageRecipe<PageContent> = Recipes.recipe(for:)) {
        self.access = access
        self.cache = cache
        self.library = library
        sidebar = SidebarFeed(access: access, cache: cache, library: library)
        favoriteFeed = FavoriteFeed(access: access, store: library.store)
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

    // MARK: Reproducir

    public func play(_ track: TrackRow, in route: Route) {
        cardTask?.cancel()
        // La página pulsada está montada: su contenido sale de memoria, sin leer el disco.
        player?.play(track, in: cachedState(for: route)?.content, routeName: route.name)
    }

    public func prepare(_ track: TrackRow, in route: Route) { player?.prepare(track) }

    public func cancelPreparation(of track: TrackRow) { player?.cancelPreparation(of: track) }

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

    public func play(_ card: MediaCard) { play(card, orElse: []) }

    /// Reproduce un álbum, una playlist o una emisora desde su tarjeta, sin entrar en ella.
    public func play(_ card: MediaCard, orElse others: [MediaCard]) {
        guard let player else { return }
        cardTask?.cancel()
        start(card, with: player) { [weak self] in
            guard let self, let next = others.first else { return false }
            Metrics.event("player.fallback", next.id)
            self.play(next, orElse: Array(others.dropFirst()))
            return true
        }
    }

    /// - Parameter fallback: qué hacer si no llega a sonar. Devuelve `false` si no queda nada que probar.
    private func start(_ card: MediaCard, with player: PlayerCoordinator, fallback: @escaping @MainActor () -> Bool) {
        defer { player.fallback = fallback }
        // Una canción suelta (resultados de búsqueda, listas de éxitos) suena ella sola.
        if case .track(let row) = card.playable { return player.play(row, in: nil, routeName: "card") }
        if case .tracks(let rows) = card.playable {
            player.playAll(in: .tracks(title: card.title, rows), shuffled: false, from: card, routeName: "card")
            return
        }
        if PlayableMapper.station(card) != nil { return player.playStation(card) }
        guard let route = card.route else { return }
        // Si la página ya está guardada, suena en el acto.
        if player.playAll(in: cachedState(for: route)?.content, shuffled: false, from: card, routeName: route.name) { return }
        player.showLoading(card)
        cardTask = Task { [weak self] in
            guard let self else { return }
            var message: String?
            for await state in self.states(for: route) {
                if Task.isCancelled { return }
                if player.playAll(in: state.content, shuffled: false, from: card, routeName: route.name) {
                    player.fallback = fallback
                    return
                }
                // Ha llegado la página y no tiene nada reproducible, o ha fallado sin nada guardado.
                message = state.errorMessage
                if message != nil || (state.content != nil && !state.isRefreshing) { break }
            }
            guard !Task.isCancelled, !fallback() else { return }
            player.cancelLoading()
            self.notices.send(message ?? Strings.text("error.playback"))
        }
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

    /// Suelta todas las páginas montadas que nadie está mirando ni cargando. Volver a una de ellas
    /// la lee otra vez del disco. Devuelve cuántas ha soltado.
    @discardableResult
    func releaseIdlePages() -> Int {
        let idle = loaders.filter { !$0.value.isBusy }.map(\.key)
        for route in idle { loaders[route] = nil }
        recency.removeAll { loaders[$0] == nil }
        return idle.count
    }

    private func libraryChanged(_ changes: Set<LibraryChange>) {
        loaders.values.forEach { $0.libraryChanged(changes) }
        sidebar.libraryChanged(changes)
    }

    private func libraryEdited(_ changes: Set<LibraryChange>) {
        loaders.values.forEach { $0.libraryEdited(changes) }
        sidebar.libraryChanged(changes)
    }

    // MARK: Editar la biblioteca

    public var canEditLibrary: Bool { editor?.isEnabled == true }

    public func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? {
        editor?.menu(for: target)
    }

    public func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) {
        // La página de la que sale, o la de la tarjeta, si está montada: de ella salen la carátula
        // del álbum y sus canciones.
        let route: Route? = switch target {
        case .track(_, let route): route
        case .card(let card): card.route
        }
        editor?.perform(command, on: target, content: route.flatMap { loaders[$0]?.cachedState()?.content })
    }

    public func libraryNotices() -> AsyncStream<LibraryNotice> {
        notices.notices()
    }

    // MARK: Favoritos

    public var favorites: FavoriteMarks? { favoriteFeed.marks }

    public func loadFavorite(of track: TrackRow, at index: Int, in route: Route) {
        favoriteFeed.show(track, at: index) { PlayableMapper.rows(in: loaders[route]?.cachedState()?.content).rows }
    }

    public func loadFavorite(ofArtist id: String) { favoriteFeed.show(artist: id) }

    /// La cuenta del sistema es otra: fuera las respuestas guardadas de la anterior.
    private func accountChanged() async {
        favoriteFeed.reset()
        _ = try? await cache.removeAll(withPrefix: "/v1/me/")
        await access.verifyStorefront()
        loaders.values.forEach { $0.invalidate() }
    }

    /// La cuenta ha cambiado de tienda: nada de lo montado vale.
    private func reset() {
        favoriteFeed.reset()
        loaders.values.forEach { $0.cancel() }
        loaders = [:]
        recency = []
    }
}
