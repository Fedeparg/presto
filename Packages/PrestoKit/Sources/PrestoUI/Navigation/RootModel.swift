import Metrics
import Observation

/// Estado de una ventana: historial, página de cada entrada y barra lateral.
@MainActor
@Observable
final class RootModel {
    let navigation: NavigationModel
    var isDebugPanelVisible: Bool
    private(set) var playlists: [SidebarPlaylist] = []

    @ObservationIgnored let source: any PageSource
    @ObservationIgnored let prefetcher: HoverPrefetcher
    @ObservationIgnored private var pages: [NavigationModel.Entry.ID: PageModel] = [:]
    @ObservationIgnored private var active: PageModel?

    /// Páginas a cada lado de la actual que conservan su contenido en memoria.
    /// Las demás solo recuerdan el scroll y vuelven a leer de la caché.
    private static let retainedDistance = 6

    init(source: any PageSource, initialRoute: Route, isDebugPanelVisible: Bool) {
        self.source = source
        self.isDebugPanelVisible = isDebugPanelVisible
        navigation = NavigationModel(section: initialRoute)
        prefetcher = HoverPrefetcher { [weak source] in source?.prefetch($0) }
    }

    /// Página de una entrada del historial. Se crea la primera vez que se pide.
    func page(for entry: NavigationModel.Entry) -> PageModel {
        if let page = pages[entry.id] { return page }
        let page = PageModel(route: entry.route, source: source)
        pages[entry.id] = page
        return page
    }

    // MARK: Navegación

    func open(_ route: Route) { move { navigation.open(route) } }
    func select(section route: Route) { move { navigation.select(section: route) } }
    func goBack() { move { navigation.goBack() } }
    func goForward() { move { navigation.goForward() } }

    func play(_ track: TrackRow, in route: Route) {
        guard track.isPlayable else { return }
        source.play(track, in: route)
    }

    /// Activa la página inicial. Se puede llamar más de una vez.
    func start() {
        guard active == nil else { return }
        UIAutomation.root = self
        activateCurrentPage()
    }

    func stop() {
        active?.deactivate()
        active = nil
    }

    /// Mantiene al día las playlists de la barra lateral hasta que se cancele la tarea.
    func followPlaylists() async {
        for await update in source.sidebarPlaylists() where update != playlists {
            playlists = update
        }
    }

    private func move(_ change: () -> Bool) {
        guard change() else { return }
        activateCurrentPage()
    }

    private func activateCurrentPage() {
        let entry = navigation.current
        let paint = Metrics.begin("page.paint", entry.route.name)
        active?.deactivate()
        PaintMonitor.shared.painted(.nothing)
        let page = page(for: entry)
        active = page
        page.activate(paint: paint)
        discardOldPages()
    }

    private func discardOldPages() {
        let positions = Dictionary(uniqueKeysWithValues: navigation.entries.enumerated().map { ($1.id, $0) })
        pages = pages.filter { positions[$0.key] != nil }
        for (id, page) in pages where abs(positions[id, default: 0] - navigation.index) > Self.retainedDistance {
            page.releaseContent()
        }
    }
}
