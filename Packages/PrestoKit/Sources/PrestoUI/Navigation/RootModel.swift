import Metrics
import Observation
import SwiftUI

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
    var isVolumeExpanded = false
    /// La letra en el panel lateral. Excluyente con la cola.
    private(set) var isLyricsVisible = false
    /// La letra a pantalla completa, por encima de toda la ventana.
    private(set) var isLyricsFullScreen = false
    /// La barra del reproductor se centra en lo que deja libre la barra lateral. Con el ancho y no
    /// con la posición: al abrir un panel en una ventana estrecha, el sistema la desliza un momento.
    var sidebarWidth: CGFloat = 0
    var windowWidth: CGFloat = 0
    var sidebarVisibility = NavigationSplitViewVisibility.automatic
    @ObservationIgnored private var lyricsPaint: Metrics.Interval?
    /// Con la ventana tapada, minimizada o la pantalla bloqueada, nada avanza solo.
    var isWindowVisible = true

    @ObservationIgnored let source: any PageSource
    /// Preguntas y avisos de la edición de la biblioteca.
    @ObservationIgnored let editing = LibraryEditingModel()
    @ObservationIgnored let player: PlayerBarModel?
    @ObservationIgnored let search: SearchModel
    @ObservationIgnored let prefetcher: HoverPrefetcher
    @ObservationIgnored private var pages: [NavigationModel.Entry.ID: PageModel] = [:]
    @ObservationIgnored private var active: PageModel?
    @ObservationIgnored private let keyGuard = PlayerKeyGuard()
    private var isPresentingPanelAgain = false
    /// Cuándo se abrió o se cerró un panel por última vez.
    @ObservationIgnored private var panelChangedAt = ContinuousClock.now
    /// Más de lo que tarda el sistema en deslizar la columna y avisar.
    private static let panelSettling = Duration.seconds(1)
    @ObservationIgnored private var queuePaint: Metrics.Interval?
    @ObservationIgnored private var queueUnload: Task<Void, Never>?

    /// Páginas a cada lado de la actual que conservan su contenido en memoria.
    /// Las demás solo recuerdan el scroll y vuelven a leer de la caché.
    private static let retainedDistance = 6
    /// Crear el panel de la cola cuesta más de un fotograma; volver a enseñarlo, no. Se conserva
    /// un rato al cerrarlo, por si se vuelve a abrir, y después se suelta para no ocupar memoria.
    private static let queueRetention = Duration.seconds(60)

    init(source: any PageSource, initialRoute: Route, player: PlayerBarModel? = nil, search: (any SearchSource)? = nil, isDebugPanelVisible: Bool, defaults: UserDefaults = .standard) {
        self.source = source
        self.player = player
        self.isDebugPanelVisible = isDebugPanelVisible
        navigation = NavigationModel(section: initialRoute)
        let searchModel = SearchModel(source: search, pages: source, defaults: defaults)
        self.search = searchModel
        prefetcher = HoverPrefetcher { [weak source] route in
            if route == .search, searchModel.isLibraryOnly { return }
            source?.prefetch(route)
        }
        searchModel.open = { [weak self] in self?.open($0) }
        searchModel.scopeChanged = { [weak self] in self?.updateSearchLanding() }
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

    /// ⌘R: vuelve a pedir lo que se ve, sin quitarlo mientras llega. En Buscar con texto escrito, eso
    /// no es la página de categorías, que está debajo.
    func reloadPage() {
        if navigation.current.route == .search, search.isLibraryOnly || (search.source != nil && search.mode != .landing) {
            search.reload()
        } else {
            page(for: navigation.current).reload()
        }
    }

    func toggleQueue() {
        defer { panelChangedAt = .now }
        if !isQueueVisible, isLyricsVisible { toggleLyrics() }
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

    /// Alguno de los dos paneles laterales. A pantalla completa la letra ya se ve, y el panel se retira.
    var isPanelVisible: Bool { isQueueVisible || (isLyricsVisible && !isLyricsFullScreen) }

    /// La letra se ensancha con el texto, sin pasar del 40 % de lo que deja la barra lateral. La cola
    /// mide siempre lo mismo.
    func panelWidth(textScale: CGFloat) -> CGFloat {
        let base = QueuePanel.width
        guard isLyricsVisible, textScale > 1 else { return base }
        return max(base, min(base * textScale, (windowWidth - sidebarWidth) * 0.4)).rounded()
    }

    /// Lo que se le dice al sistema: que enseñe la columna o que la esconda.
    var isPanelPresented: Bool { isPanelVisible && !isPresentingPanelAgain }

    /// El sistema dice que ha cerrado la columna. Lo dice también al acabar de esconder un panel que se
    /// ha cerrado aquí, y para entonces puede haber otro recién abierto. El modelo manda: como la
    /// columna sí que está cerrada, se le vuelve a pedir que la abra.
    func systemClosedPanel(at now: ContinuousClock.Instant = .now) {
        guard isPanelVisible else { return }
        guard panelChangedAt.duration(to: now) <= Self.panelSettling else { return closePanel() }
        guard !isPresentingPanelAgain else { return }
        isPresentingPanelAgain = true
        Task { isPresentingPanelAgain = false }
    }

    func closePanel() {
        if isQueueVisible { toggleQueue() }
        if isLyricsVisible, !isLyricsFullScreen { toggleLyrics() }
    }

    func queueAppeared() {
        AfterCommit.run { [self] in
            queuePaint?.end()
            queuePaint = nil
        }
    }

    // MARK: Letra

    func toggleLyrics() {
        defer { panelChangedAt = .now }
        if !isLyricsVisible {
            if isQueueVisible { toggleQueue() }
            lyricsPaint = Metrics.begin("lyrics.paint")
        }
        isLyricsVisible.toggle()
        updateLyricsPresentation()
    }

    func toggleLyricsFullScreen() {
        // El panel de la letra se retira y vuelve.
        defer { panelChangedAt = .now }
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
        page.activate(paint: paint, subscribes: entry.route != .search || !search.isLibraryOnly)
        discardOldPages()
    }

    /// Las categorías solo se piden buscando en Apple Music.
    private func updateSearchLanding() {
        guard let active, active.route == .search else { return }
        if search.isLibraryOnly { active.deactivate() } else { active.activate(paint: nil) }
    }

    private func discardOldPages() {
        let positions = Dictionary(uniqueKeysWithValues: navigation.entries.enumerated().map { ($1.id, $0) })
        pages = pages.filter { positions[$0.key] != nil }
        for (id, page) in pages where abs(positions[id, default: 0] - navigation.index) > Self.retainedDistance {
            page.releaseContent()
        }
    }
}
