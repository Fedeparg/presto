import Metrics
import Observation

/// Estado de una ventana: historial, página de cada entrada y barra lateral.
@MainActor
@Observable
final class RootModel {
    let navigation: NavigationModel
    var isDebugPanelVisible: Bool
    private(set) var playlists: [SidebarPlaylist] = []
    private(set) var isQueueVisible = false
    /// El panel está creado, se vea o no.
    private(set) var isQueueLoaded = false
    var isVolumeExpanded = false {
        didSet { if isVolumeExpanded, !oldValue { isVolumeNewest = true } }
    }
    /// El volumen se abrió después que el panel lateral: Escape cierra lo último abierto.
    @ObservationIgnored private(set) var isVolumeNewest = false
    /// La letra en el panel lateral. Excluyente con la cola.
    private(set) var isLyricsVisible = false
    /// La letra a pantalla completa, por encima de toda la ventana.
    private(set) var isLyricsFullScreen = false
    @ObservationIgnored private var lyricsPaint: Metrics.Interval?
    /// Con la ventana tapada, minimizada o la pantalla bloqueada, nada avanza solo.
    var isWindowVisible = true
    /// La ventana está en la pantalla completa de macOS, donde Escape es la tecla de salir.
    var isWindowFullScreen = false
    /// Para pruebas: si Presto cuenta como en primer plano. `nil`, lo que diga el sistema.
    var simulatedActivity: Bool?

    @ObservationIgnored let source: any PageSource
    /// Preguntas y avisos de la edición de la biblioteca.
    @ObservationIgnored let editing = LibraryEditingModel()
    @ObservationIgnored let player: PlayerBarModel?
    @ObservationIgnored let search: SearchModel
    @ObservationIgnored let prefetcher: HoverPrefetcher
    @ObservationIgnored private var pages: [NavigationModel.Entry.ID: PageModel] = [:]
    @ObservationIgnored private var active: PageModel?
    @ObservationIgnored private let keyGuard = PlayerKeyGuard()
    @ObservationIgnored private var queuePaint: Metrics.Interval?
    @ObservationIgnored private var queueUnload: Task<Void, Never>?

    /// Páginas a cada lado de la actual que conservan su contenido en memoria.
    /// Las demás solo recuerdan el scroll y vuelven a leer de la caché.
    private static let retainedDistance = 6
    /// Crear el panel de la cola cuesta más de un fotograma; volver a enseñarlo, no. Se conserva
    /// un rato al cerrarlo, por si se vuelve a abrir, y después se suelta para no ocupar memoria.
    private static let queueRetention = Duration.seconds(60)

    init(source: any PageSource, initialRoute: Route, player: PlayerBarModel? = nil, search: (any SearchSource)? = nil, isDebugPanelVisible: Bool) {
        self.source = source
        self.player = player
        self.isDebugPanelVisible = isDebugPanelVisible
        navigation = NavigationModel(section: initialRoute)
        prefetcher = HoverPrefetcher { [weak source] in source?.prefetch($0) }
        self.search = SearchModel(source: search, pages: source)
        self.search.open = { [weak self] in self?.open($0) }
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

    /// ⌘F: la página Buscar con el cursor en el campo, se esté donde se esté.
    func showSearch() {
        if navigation.current.route != .search { select(section: .search) }
        search.requestFocus()
    }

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
        if !isQueueVisible, isLyricsVisible { toggleLyrics() }
        if !isQueueVisible { queuePaint = Metrics.begin("queue.paint", "\(player?.queue.upcoming.count ?? 0)") }
        isQueueVisible.toggle()
        queueUnload?.cancel()
        queueUnload = nil
        if isQueueVisible {
            isVolumeNewest = false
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

    // MARK: Letra

    func toggleLyrics() {
        if !isLyricsVisible {
            if isQueueVisible { toggleQueue() }
            lyricsPaint = Metrics.begin("lyrics.paint")
        }
        isLyricsVisible.toggle()
        if isLyricsVisible { isVolumeNewest = false }
        updateLyricsPresentation()
    }

    func toggleLyricsFullScreen() {
        if !isLyricsFullScreen { lyricsPaint = Metrics.begin("lyrics.paint", "full") }
        isLyricsFullScreen.toggle()
        updateLyricsPresentation()
    }

    /// La letra ya está en pantalla. Mientras solo se vea el indicador de carga no cuenta.
    func lyricsAppeared(_ state: LyricsState) {
        guard !state.isLoading, lyricsPaint != nil else { return }
        AfterCommit.run { [self] in
            lyricsPaint?.end()
            lyricsPaint = nil
        }
    }

    private func updateLyricsPresentation() {
        player?.setLyricsPresented(isLyricsVisible || isLyricsFullScreen)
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
        player?.setLyricsPresented(false)
        isLyricsVisible = false
        isLyricsFullScreen = false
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
