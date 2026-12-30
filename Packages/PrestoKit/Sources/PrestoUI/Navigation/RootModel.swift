import Metrics
import Observation

/// Estado de una ventana: historial, página de cada entrada y barra lateral.
@MainActor
@Observable
final class RootModel {
    let navigation: NavigationModel
    var isDebugPanelVisible: Bool
    private(set) var playlists: [SidebarPlaylist] = []
    /// Páginas con la vista creada: la visible y las últimas visitadas, ocultas. Volver a una de
    /// ellas es enseñarla, sin construir nada. El orden no cambia mientras vivan, para que sus
    /// vistas no se muevan.
    private(set) var livePages: [PageModel] = []
    private(set) var isQueueVisible = false
    /// El panel está creado, se vea o no.
    private(set) var isQueueLoaded = false
    var isVolumeExpanded = false
    /// Con la ventana tapada, minimizada o la pantalla bloqueada, nada avanza solo.
    var isWindowVisible = true

    @ObservationIgnored let source: any PageSource
    @ObservationIgnored let player: PlayerBarModel?
    @ObservationIgnored let prefetcher: HoverPrefetcher
    @ObservationIgnored private var pages: [NavigationModel.Entry.ID: PageModel] = [:]
    @ObservationIgnored private var active: PageModel?
    /// Primera página de cada sección visitada cuya vista sigue creada. Al volver a elegir la
    /// sección se reutiliza, empezando arriba.
    @ObservationIgnored private var sections: [Route: PageModel] = [:]
    /// Páginas vivas, de la que hace más que no se ve a la que se ve ahora.
    @ObservationIgnored private var recency: [PageModel] = []
    @ObservationIgnored private let keyGuard = PlayerKeyGuard()
    @ObservationIgnored private var queuePaint: Metrics.Interval?
    @ObservationIgnored private var queueUnload: Task<Void, Never>?

    /// Páginas a cada lado de la actual que conservan su contenido en memoria.
    /// Las demás solo recuerdan el scroll y vuelven a leer de la caché.
    private static let retainedDistance = 6
    /// Vistas de página que se conservan creadas, contando la visible. Con 1 se vuelve a construir
    /// la página en cada cambio, como antes. Cada una oculta ocupa memoria: ver `docs/fases/fase-6-rendimiento.md`.
    static let liveViewLimit = 5
    /// Crear el panel de la cola cuesta más de un fotograma; volver a enseñarlo, no. Se conserva
    /// un rato al cerrarlo, por si se vuelve a abrir, y después se suelta para no ocupar memoria.
    private static let queueRetention = Duration.seconds(60)

    init(source: any PageSource, initialRoute: Route, player: PlayerBarModel? = nil, isDebugPanelVisible: Bool) {
        self.source = source
        self.player = player
        self.isDebugPanelVisible = isDebugPanelVisible
        navigation = NavigationModel(section: initialRoute)
        prefetcher = HoverPrefetcher { [weak source] in source?.prefetch($0) }
        // La primera página tiene que estar en la lista antes de la primera pasada de la vista.
        keepAlive(page(for: navigation.current), isSection: true)
    }

    /// Página de una entrada del historial. Se crea la primera vez que se pide.
    func page(for entry: NavigationModel.Entry) -> PageModel {
        if let page = pages[entry.id] { return page }
        let page: PageModel
        if entry.id == navigation.entries[0].id, let kept = sections[entry.route] {
            page = kept
            page.restart()
        } else {
            page = PageModel(route: entry.route, source: source)
        }
        pages[entry.id] = page
        return page
    }

    /// Suelta las vistas ocultas. La página visible no cambia.
    func dropHiddenPages() {
        guard livePages.count > 1, let active else { return }
        livePages = [active]
        recency = [active]
        sections = sections.filter { $0.value === active }
    }

    /// Apunta `page` como la más reciente y suelta las vistas que sobran: las de páginas que ya
    /// no están en el historial ni son una sección, y las más antiguas por encima del límite.
    private func keepAlive(_ page: PageModel, isSection: Bool) {
        if isSection { sections[page.route] = page }
        recency.removeAll { $0 === page }
        recency.append(page)
        let reachable = Set((Array(pages.values) + Array(sections.values)).map(ObjectIdentifier.init))
        var live = livePages.filter { $0 === page || reachable.contains(ObjectIdentifier($0)) }
        if !live.contains(where: { $0 === page }) { live.append(page) }
        while live.count > Self.liveViewLimit, let oldest = recency.first(where: { old in old !== page && live.contains { $0 === old } }) {
            live.removeAll { $0 === oldest }
        }
        recency.removeAll { old in !live.contains { $0 === old } }
        sections = sections.filter { entry in live.contains { $0 === entry.value } }
        if live.map(ObjectIdentifier.init) != livePages.map(ObjectIdentifier.init) { livePages = live }
    }

    // MARK: Navegación

    func open(_ route: Route) { move { navigation.open(route) } }
    func select(section route: Route) { move { navigation.select(section: route) } }
    func goBack() { move { navigation.goBack() } }
    func goForward() { move { navigation.goForward() } }

    // MARK: Reproducción

    func play(_ track: TrackRow, in route: Route) {
        guard track.isPlayable else { return }
        source.play(track, in: route)
    }

    /// Botón de una fila: si es la que suena, pausa o reanuda; si no, la reproduce.
    func playOrPause(_ track: TrackRow, in route: Route) {
        if let player, player.canTogglePlayPause, player.marks.mark(for: track.id) != nil {
            player.togglePlayPause()
        } else {
            play(track, in: route)
        }
    }

    func toggleQueue() {
        if !isQueueVisible { queuePaint = Metrics.begin("queue.paint", "\(player?.queue.upcoming.count ?? 0)") }
        isQueueVisible.toggle()
        queueUnload?.cancel()
        queueUnload = nil
        if isQueueVisible {
            isQueueLoaded = true
        } else {
            queueUnload = Task { [weak self] in
                try? await Task.sleep(for: Self.queueRetention)
                if !Task.isCancelled { self?.isQueueLoaded = false }
            }
        }
    }

    func queueAppeared() {
        AfterCommit.run { [self] in
            queuePaint?.end()
            queuePaint = nil
        }
    }

    // MARK: Ciclo de vida

    /// Activa la página inicial. Se puede llamar más de una vez.
    func start() {
        guard active == nil else { return }
        UIAutomation.root = self
        keyGuard.start()
        activateCurrentPage()
    }

    func stop() {
        keyGuard.stop()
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
        // Antes de apuntarla, el historial ya no debe contar las entradas que se han ido.
        discardOldPages()
        keepAlive(page, isSection: entry.id == navigation.entries[0].id)
        page.activate(paint: paint)
    }

    private func discardOldPages() {
        let positions = Dictionary(uniqueKeysWithValues: navigation.entries.enumerated().map { ($1.id, $0) })
        pages = pages.filter { positions[$0.key] != nil }
        for (id, page) in pages where abs(positions[id, default: 0] - navigation.index) > Self.retainedDistance {
            // Una página con la vista creada conserva su contenido: si no, enseñaría un esqueleto al volver.
            if !livePages.contains(where: { $0 === page }) { page.releaseContent() }
        }
    }
}
