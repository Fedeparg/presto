import Metrics
import Observation
import SwiftUI

/// Estado de una ventana: historial, página de cada entrada y barra lateral.
@MainActor
@Observable
final class RootModel {
    let navigation: NavigationModel
    var isDebugPanelVisible: Bool
    /// Lo que la barra lateral enseña del usuario.
    private(set) var sidebar: SidebarContents
    /// Fijado elegido en la barra lateral, hasta que se elija otra sección: solo se cambia con `select(section:)`.
    private var selectedPin: SidebarPin?
    /// Carpeta marcada, hasta que se vaya a otra página por el medio que sea.
    private var selectedFolder: String?
    private(set) var isQueueVisible = false
    /// El panel está creado, se vea o no.
    let queueMount = QueueMount()
    var isVolumeExpanded = false {
        didSet { if isVolumeExpanded, !oldValue { isVolumeNewest = true } }
    }
    /// El volumen se abrió después que el panel lateral: Escape cierra lo último abierto.
    @ObservationIgnored private(set) var isVolumeNewest = false
    /// La letra en el panel lateral. Excluyente con la cola.
    private(set) var isLyricsVisible = false
    /// El panel que se está cerrando: ya no cuenta como abierto, pero sigue pintado hasta que acaba de irse.
    private(set) var leavingPanel: FullScreenPanel?
    @ObservationIgnored private var leaving: Task<Void, Never>?
    @ObservationIgnored let panelMotion = PanelMotion()
    /// La letra a pantalla completa, por encima de toda la ventana.
    private(set) var isLyricsFullScreen = false
    /// Cómo sube y baja.
    let nowPlaying = NowPlayingMotion()
    /// Fila que la página tiene que dejar a la vista. La borra quien la atiende.
    var revealRequest: RevealRequest?
    /// La página de la que son la barra de herramientas y su campo de buscar: la que se ve, desde un momento
    /// después de verse. Poner y quitar cosas de esa barra cuesta 20 ms por cada una, tanto como la página entera:
    /// hecho a la vez, cambiar de sección tardaba el doble en verse.
    private(set) var toolbarPage: PageModel?

    func updateToolbar() {
        let page = page(for: navigation.current)
        guard page !== toolbarPage else { return }
        toolbarPage?.isFilterFocused = false
        toolbarPage = page
    }

    /// Sube cada vez que se pide escribir en el campo de buscar de la página (⌥⌘F).
    var findRequest = 0
    /// Lo que acompaña a la carátula a pantalla completa. Al abrirla, siempre la letra.
    var fullScreenPanel = FullScreenPanel.lyrics
    /// La barra del reproductor se centra en lo que deja libre la barra lateral. Con el ancho y no
    /// con la posición: al abrir un panel en una ventana estrecha, el sistema la desliza un momento.
    var sidebarWidth: CGFloat = 0
    var windowWidth: CGFloat = 0 {
        didSet { if windowWidth != oldValue { makeRoomForPanel() } }
    }
    /// «Reducir movimiento» del sistema. Lo dice la ventana.
    @ObservationIgnored var reducesMotion = false
    private(set) var sidebarVisibility = NavigationSplitViewVisibility.automatic
    @ObservationIgnored private(set) var panelRoom = PanelRoom()
    @ObservationIgnored private var lyricsPaint: Metrics.Interval?
    /// Con la ventana tapada, minimizada o la pantalla bloqueada, nada avanza solo.
    var isWindowVisible = true
    /// La ventana está en la pantalla completa de macOS, donde Escape es la tecla de salir.
    var isWindowFullScreen = false
    /// Para pruebas: si Presto cuenta como en primer plano. `nil`, lo que diga el sistema.
    var simulatedActivity: Bool?
    /// Para medir: las piezas de la ventana que se quitan, para saber cuánto pone cada una.
    var removedPieces: Set<UIAutomation.WindowPiece> = []

    @ObservationIgnored let source: any PageSource
    @ObservationIgnored private let defaults: UserDefaults
    /// Preguntas y avisos de la edición de la biblioteca.
    @ObservationIgnored let editing = LibraryEditingModel()
    @ObservationIgnored let drags = DragBoard()
    /// El panel de «Obtener información».
    @ObservationIgnored let info = InfoModel()
    @ObservationIgnored let player: PlayerBarModel?
    @ObservationIgnored let search: SearchModel
    /// Lo elegido en Artistas.
    @ObservationIgnored let artists: LibraryArtistsModel
    @ObservationIgnored let prefetcher: HoverPrefetcher
    @ObservationIgnored private let lists = ListShelf()
    @ObservationIgnored private var pages: [NavigationModel.Entry.ID: PageModel] = [:]
    /// The first entry of the last sections chosen, the most recent last. Their pages stay in memory.
    @ObservationIgnored private var sections: [NavigationModel.Entry] = []
    static let keptSections = 5
    @ObservationIgnored private var active: PageModel?
    @ObservationIgnored private var queuePaint: Metrics.Interval?
    /// La de lo que hay en pantalla y en el historial (`PageSource.pageGeneration`).
    @ObservationIgnored private var generation: Int
    /// La ventana está abierta y pendiente de la barra lateral.
    @ObservationIgnored private(set) var isFollowingSidebar = false
    @ObservationIgnored private var newSidebar: SidebarContents
    @ObservationIgnored private var sidebarDelivery: Task<Void, Never>?

    /// Páginas a cada lado de la actual que conservan su contenido en memoria.
    /// Las demás solo recuerdan el scroll y vuelven a leer de la caché.
    private static let retainedDistance = 6
    /// Tiempo mínimo entre dos cambios de la barra lateral.
    private static let sidebarWindow = Duration.milliseconds(100)
    /// New versions of Presto. Nil in the tests and in the interface with fake data.
    @ObservationIgnored var updates: UpdateModel?
    /// Crear el panel de la cola cuesta más de un fotograma; volver a enseñarlo, no. Se conserva
    /// un rato al cerrarlo, por si se vuelve a abrir, y después se suelta para no ocupar memoria.
    @ObservationIgnored private let queueRetention: Duration
    @ObservationIgnored private var queueHover: Task<Void, Never>?

    init(source: any PageSource, initialRoute: Route, player: PlayerBarModel? = nil, search: (any SearchSource)? = nil, isDebugPanelVisible: Bool, defaults: UserDefaults = .standard, queueRetention: Duration = .seconds(60)) {
        self.source = source
        self.queueRetention = queueRetention
        let sidebar = source.cachedSidebar()
        self.sidebar = sidebar
        newSidebar = sidebar
        generation = source.pageGeneration
        self.defaults = defaults
        self.player = player
        self.isDebugPanelVisible = isDebugPanelVisible
        navigation = NavigationModel(section: initialRoute)
        let searchModel = SearchModel(source: search, pages: source, defaults: defaults)
        self.search = searchModel
        artists = LibraryArtistsModel(source: source)
        prefetcher = HoverPrefetcher { [weak source] route in
            if route == .search, searchModel.isLibraryOnly { return }
            source?.prefetch(route)
        }
        searchModel.open = { [weak self] in self?.open($0) }
        searchModel.scopeChanged = { [weak self] in self?.updateSearchLanding() }
    }

    /// Abre algo de «Búsquedas recientes», que pasa a ser lo primero. Una canción lleva a su álbum, que se le pregunta a
    /// Apple si no se sabe; lo que no tiene página, suena.
    func open(_ recent: RecentSearch) {
        search.recents?.add(recent)
        let card = recent.card
        guard recent.kind == .song else { return card.open(in: self) }
        let target = LibraryTarget.card(card), links = source.links(of: target)
        if let album = recent.route ?? links.album { open(album) } else if links.canFindMore { perform(.goToAlbum(nil), on: target) } else { source.play(card) }
    }

    /// Página de una entrada del historial. Se crea la primera vez que se pide.
    func page(for entry: NavigationModel.Entry) -> PageModel {
        if let page = pages[entry.id] { return page }
        let page = PageModel(route: entry.route, source: source, defaults: defaults, lists: lists)
        pages[entry.id] = page
        return page
    }

    /// The sections whose pages are kept mounted: those that can be shown again as new.
    var heldSections: Set<NavigationModel.Entry.ID> { Set(sections.map(\.id).filter { pages[$0]?.canStartOver == true }) }

    // MARK: Navegación

    func open(_ route: Route) {
        search.noteOpened(route, from: page(for: navigation.current))
        move { navigation.open(route) }
    }
    func select(section route: Route) {
        selectedPin = nil
        selectedFolder = nil
        move {
            // A section seen a moment ago still has its page mounted underneath, and showing it takes a fraction of
            // building it again. To the history and to the eye it is a new visit.
            guard route != navigation.section || navigation.index > 0, let entry = sections.last(where: { $0.route == route }), pages[entry.id]?.startOver() == true else { return navigation.select(section: route) }
            navigation.select(section: entry)
            return true
        }
    }

    /// Fila elegida de la barra lateral. Siempre es una que existe: si el fijado o la carpeta ya no
    /// están (se han quitado en otro dispositivo), la de la sección. Un álbum, un artista o una canción
    /// no tienen fila propia: entonces, «Fijados», que es de donde venían.
    var sidebarItem: SidebarItem {
        if let selectedFolder, sidebar.playlists.contains(where: { $0.contains(folder: selectedFolder) }) { return .folder(id: selectedFolder) }
        if let selectedPin {
            if sidebar.pins.contains(where: { $0.id == selectedPin.id }) { return .pin(id: selectedPin.id) }
            if !sidebar.playlists.contains(where: { $0.contains(route: selectedPin.route) }) { return .section(.pins) }
        }
        return .section(navigation.section)
    }

    /// Pulsar una fila de la barra lateral, aunque sea la ya elegida.
    func select(_ item: SidebarItem) {
        switch item {
        case .section(let route):
            select(section: route)
        case .pin(let id):
            guard let pin = sidebar.pins.first(where: { $0.id == id }) else { return }
            select(section: pin.route)
            selectedPin = pin
        case .folder(let id):
            // Sin página: se queda la que hay. Se puede marcar para llegar a ella con las flechas y desplegarla.
            selectedFolder = id
        }
    }
    func goBack() { move { navigation.goBack() } }
    func goForward() { move { navigation.goForward() } }

    /// ⌘F: la página Buscar con el cursor en el campo, se esté donde se esté.
    func showSearch() {
        if navigation.current.route != .search { select(section: .search) }
        closeFullScreenLyrics()
        search.requestFocus()
    }

    // MARK: Reproducción

    func play(_ card: MediaCard) {
        search.notePlayed(card, from: page(for: navigation.current))
        source.play(card)
    }

    func play(_ track: TrackRow, in route: Route) {
        guard track.isPlayable else { return }
        search.notePlayed(track, in: route)
        if let (tracks, arrangement) = arrangedTracks(of: route), !track.isVideo {
            source.play(tracks, from: track, shuffled: false, in: route, as: arrangement)
        } else {
            source.play(track, in: route)
        }
    }

    /// Los botones de la cabecera de un álbum o de una playlist.
    func playAll(in route: Route, shuffled: Bool) {
        if let (tracks, arrangement) = arrangedTracks(of: route) {
            source.play(tracks, from: nil, shuffled: shuffled, in: route, as: arrangement)
        } else {
            source.playAll(in: route, shuffled: shuffled)
        }
    }

    /// El ratón está, o ya no, sobre «Reproducir». Con la lista ordenada o filtrada a mano, la primera es otra.
    func preparePlayAll(in route: Route, isInside: Bool) {
        if !isInside || arrangedTracks(of: route) == nil { source.preparePlayAll(in: route, isInside: isInside) }
    }

    /// La lista que se ve, si el usuario la ha ordenado o está buscando en ella: entonces suena esa. `nil` si es
    /// la de la página, que la fuente ya conoce, también lo que aún no ha llegado de ella.
    private func arrangedTracks(of route: Route) -> (tracks: [TrackRow], arrangement: ListArrangement)? {
        let page = page(for: navigation.current)
        guard page.route == route, let arrangement = page.arrangement, let tracks = page.shown?.tracks, !tracks.isEmpty else { return nil }
        return (tracks, arrangement)
    }

    /// Botón de una fila: si es la que suena, pausa o reanuda; si no, la reproduce.
    func playOrPause(_ track: TrackRow, in route: Route) {
        if let player, player.canTogglePlayPause, player.marks.mark(for: track.id) != nil {
            player.togglePlayPause()
        } else {
            play(track, in: route)
        }
    }

    /// ⌘R: vuelve a pedir lo que se ve, sin quitarlo mientras llega. En Buscar, con el panel abierto o con
    /// resultados, eso no son las categorías, que están debajo.
    func reloadPage() {
        if navigation.current.route == .search, search.reloadsItself {
            search.reload()
        } else {
            page(for: navigation.current).reload()
            // Recargar una lista de la biblioteca es preguntar a Apple si ha cambiado algo de ella, y lo del artista
            // elegido llega con eso. Si no se había podido cargar, hay que volver a pedirlo.
            if let detail = shownArtist, detail.state.content == nil || detail.state.errorMessage != nil { detail.reload() }
        }
    }

    func toggleQueue() { movePanels { switchQueue() } }

    /// El ratón se para en el botón de la cola, o se va. La lista se crea ya, sin enseñarla, y al pulsar queda
    /// menos por hacer: son unos 45 ms. Si no se pulsa, se quita como al cerrar.
    func queueButtonHovered(_ inside: Bool) {
        queueHover?.cancel()
        queueHover = nil
        guard inside, !isQueueVisible, canToggleQueue else { return }
        queueHover = Task { [weak self] in
            // De paso hacia el volumen no cuenta.
            try? await Task.sleep(for: .milliseconds(60))
            guard let self, !Task.isCancelled, !isQueueVisible else { return }
            queueMount.load()
            queueMount.unload(after: queueRetention)
        }
    }

    /// Abre o cierra paneles, con su movimiento.
    private func movePanels(_ change: () -> Void) {
        let old: FullScreenPanel? = isQueueVisible ? .queue : isLyricsVisible ? .lyrics : nil
        panelMotion.panel(reducesMotion: reducesMotion) {
            change()
            if isPanelVisible != (old != nil) { panelMotion.awaits(.inspector, isShown: isPanelVisible) }
            leaving?.cancel()
            leavingPanel = isPanelVisible || isLyricsFullScreen || !panelMotion.canAnimate ? nil : old ?? leavingPanel
            updateLyricsPresentation()
            // Con movimiento propio las columnas se colocan de una vez: la que vuelve no espera a que se vaya la otra.
            makeRoomForPanel(isPanelGone: !isPanelVisible && panelMotion.canAnimate)
            tellPanels()
        }
        panelMotion.settle()
        guard leavingPanel != nil else { return }
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(PanelMotion.duration + 0.05))
            guard let self, !Task.isCancelled else { return }
            leavingPanel = nil
            updateLyricsPresentation()
        }
    }

    private func switchQueue() {
        if !isQueueVisible, isLyricsVisible { switchLyrics() }
        if !isQueueVisible { queuePaint = Metrics.begin("queue.paint", "\(player?.queue.upcoming.count ?? 0)") }
        isQueueVisible.toggle()
        if isQueueVisible {
            isVolumeNewest = false
            queueMount.load()
        } else {
            queueMount.unload(after: queueRetention)
        }
    }

    /// Alguno de los dos paneles laterales. A pantalla completa sigue abierto debajo, vacío: cerrarlo
    /// cambia el ancho de la página, que no se ve, y la evalúa entera en cada paso de la animación.
    var isPanelVisible: Bool { isQueueVisible || isLyricsVisible }

    /// La cola y la letra se ensanchan con el texto, sin pasar del 40 % de lo que deja la barra lateral.
    func panelWidth(textScale: CGFloat) -> CGFloat {
        let base = QueuePanel.width
        guard textScale > 1 else { return base }
        return max(base, min(base * textScale, (windowWidth - sidebarWidth) * 0.4)).rounded()
    }

    var isSidebarShown: Bool { sidebarVisibility != .detailOnly }

    private func makeRoomForPanel(isPanelGone: Bool = false) {
        let panel = isPanelVisible ? panelWidth(textScale: TextSize.scale(TextSize.percent())) : nil
        guard windowWidth > 0, let isShown = panelRoom.showsSidebar(isShown: isSidebarShown, window: windowWidth, sidebar: sidebarWidth, panel: panel, isPanelGone: isPanelGone) else { return }
        panelMotion.panel(reducesMotion: reducesMotion) {
            sidebarVisibility = isShown ? .automatic : .detailOnly
            panelMotion.awaits(.sidebar, isShown: isShown)
            tellPanels()
        }
    }

    /// Lo avisa otra vez, ya cambiado. `@Observable` avisa antes de guardar y SwiftUI, si tiene otra transacción pendiente, repinta
    /// en ese mismo aviso: quien lo hace se queda con lo de antes, como el hueco de la barra con el panel ya cerrado. Lo que aún
    /// no se ha repintado no lo hace dos veces.
    private func tellPanels() {
        withMutation(keyPath: \.isQueueVisible) {}
        withMutation(keyPath: \.isLyricsVisible) {}
        withMutation(keyPath: \.leavingPanel) {}
        withMutation(keyPath: \.sidebarVisibility) {}
        withMutation(keyPath: \.isLyricsFullScreen) {}
    }

    /// La columna del panel ha acabado de irse.
    func panelColumnClosed() { makeRoomForPanel(isPanelGone: true) }

    /// Lo que dice el sistema de la barra lateral: porque la han enseñado u ocultado con el menú, o al acabar una
    /// animación que puede ser ya de otra orden.
    func sidebarReported(_ visibility: NavigationSplitViewVisibility) {
        guard (visibility != .detailOnly) != isSidebarShown else { return panelRoom.confirm() }
        let wanted = sidebarVisibility
        sidebarVisibility = visibility
        switch panelRoom.report(isShown: isSidebarShown) {
        case .outdated: Task { sidebarVisibility = wanted }
        case .takesPanelPlace: closePanel()
        case .chosen: break
        }
    }

    func closePanel() {
        if isQueueVisible { toggleQueue() }
        if isLyricsVisible, !isLyricsFullScreen { toggleLyrics() }
    }

    /// Lo que ya está abierto siempre se puede cerrar, aunque la música se haya acabado. A pantalla completa
    /// los paneles están debajo.
    var canToggleQueue: Bool { !isLyricsFullScreen && (isQueueVisible || hasContent || player?.summary.hasQueue == true) }
    var canToggleLyrics: Bool { !isLyricsFullScreen && (isLyricsVisible || mayHaveLyrics) }
    /// Sin letra se abre con la cola.
    var canToggleNowPlaying: Bool { isLyricsFullScreen || hasContent }
    private var mayHaveLyrics: Bool { player?.summary.mayHaveLyrics == true }
    private var hasContent: Bool { player?.summary.hasContent == true }

    /// La cola y la letra se quedan sin nada que enseñar cuando se olvida la cuenta. Si la música sigue, no.
    private func closeEmptyPanels() {
        guard !hasContent else { return }
        closeFullScreenLyrics()
        closePanel()
    }

    func queueAppeared() {
        AfterCommit.run { [self] in
            queuePaint?.end()
            queuePaint = nil
        }
    }

    // MARK: Letra

    func toggleLyrics() { movePanels { switchLyrics() } }

    private func switchLyrics() {
        if !isLyricsVisible {
            if isQueueVisible { switchQueue() }
            lyricsPaint = Metrics.begin("lyrics.paint")
        }
        isLyricsVisible.toggle()
        if isLyricsVisible { isVolumeNewest = false }
    }

    func toggleLyricsFullScreen() {
        if !isLyricsFullScreen {
            lyricsPaint = Metrics.begin("lyrics.paint", "full")
            fullScreenPanel = .lyrics
        }
        nowPlaying.closed = { [weak self] in self?.updateLyricsPresentation() }
        nowPlaying.show(!isLyricsFullScreen, reducesMotion: reducesMotion) {
            isLyricsFullScreen.toggle()
            updateLyricsPresentation()
            tellPanels()
        }
    }

    /// Desde el menú.
    func toggleNowPlaying() { if isLyricsFullScreen { toggleLyricsFullScreen() } else { openNowPlaying() } }

    /// Desde la carátula de la cápsula, el menú o el minirreproductor. Una canción sin letra se abre con la cola al lado.
    func openNowPlaying() {
        guard hasContent, !isLyricsFullScreen else { return }
        toggleLyricsFullScreen()
        if !mayHaveLyrics { fullScreenPanel = .queue }
    }

    func closeFullScreenLyrics() {
        if isLyricsFullScreen { toggleLyricsFullScreen() }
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
        player?.setLyricsPresented(isLyricsVisible || nowPlaying.isMounted || leavingPanel == .lyrics)
    }

    // MARK: Ciclo de vida

    /// Activa la página inicial. Se puede llamar más de una vez.
    func start() {
        guard active == nil else { return }
        // Antes de enseñar nada: la ventana puede reabrirse con otra cuenta.
        forgetIfNeeded()
        UIAutomation.root = self
        activateCurrentPage()
        if MiniPlayerPresence.shared.takeFullScreenRequest() { openNowPlaying() }
    }

    /// Su ventana está abierta.
    var isOpen: Bool { active != nil }

    func stop() {
        leaving?.cancel()
        leavingPanel = nil
        player?.setLyricsPresented(false)
        isLyricsVisible = false
        isLyricsFullScreen = false
        nowPlaying.reset()
        active?.deactivate()
        active = nil
        MiniPlayerPresence.shared.mainWindowClosed()
    }

    /// Mantiene al día la barra lateral, y suelta las páginas si cambia la cuenta, hasta que se cancele la tarea.
    func followSidebar() async {
        let pageResets = source.pageResets()
        forgetIfNeeded()
        isFollowingSidebar = true
        defer { isFollowingSidebar = false }
        let (allPlaylists, allPins, accounts) = (source.sidebarPlaylists(), source.sidebarPins(), source.sidebarAccount())
        async let playlists: Void = follow(allPlaylists) { $0.playlists = $1 }
        async let pins: Void = follow(allPins) { $0.pins = $1 }
        async let account: Void = follow(accounts) { $0.account = $1 }
        async let resets: Void = followResets(pageResets)
        _ = await (playlists, pins, account, resets)
    }

    private func followResets(_ resets: AsyncStream<Void>) async {
        for await _ in resets { forgetPages() }
    }

    /// La cuenta ha cambiado con la ventana cerrada: el sistema cancela entonces la tarea de la vista, así
    /// que el aviso no llegó, y el modelo se conserva hasta que se vuelva a abrir. Ya nadie va a decir que lo
    /// de la barra lateral no vale, porque sin sesión no hay nada nuevo que enseñar.
    private func forgetIfNeeded() {
        guard source.pageGeneration != generation else { return }
        newSidebar = source.cachedSidebar()
        sidebar = newSidebar
        forgetPages()
    }

    private func forgetPages() {
        generation = source.pageGeneration
        // El historial y lo buscado también son de la otra cuenta. Se sigue en la misma sección si es
        // de las fijas.
        let section: Route = switch navigation.section {
        case .album, .artist, .playlist: .home
        case let fixed: fixed
        }
        selectedPin = nil
        selectedFolder = nil
        pages = [:]
        sections = []
        lists.clear()
        search.reset()
        artists.reset()
        editing.reset()
        info.close()
        closeEmptyPanels()
        navigation.restart(section: section)
        // Sin página activa aún no se ha enseñado nada, o ya se ha cerrado la ventana.
        if active != nil { activateCurrentPage() }
    }

    private func follow<Value: Sendable>(_ updates: AsyncStream<Value>, _ change: (inout SidebarContents, Value) -> Void) async {
        for await update in updates {
            change(&newSidebar, update)
            deliverSidebar()
        }
    }

    /// Junta los cambios que llegan seguidos y los enseña de una vez, para no colocar las filas dos
    /// veces. Lo guardado ya está desde el primer fotograma (`cachedSidebar`): si los fijados llegan con
    /// el grupo desplegado, la lista del sistema avisa de que la cambian mientras se coloca («reentrant
    /// operation in its NSTableView delegate»).
    private func deliverSidebar() {
        guard sidebarDelivery == nil else { return }
        sidebarDelivery = Task { [weak self] in
            await Task.yield()
            if let self, sidebar != newSidebar { sidebar = newSidebar }
            try? await Task.sleep(for: Self.sidebarWindow)
            guard let self else { return }
            sidebarDelivery = nil
            if sidebar != newSidebar { deliverSidebar() }
        }
    }

    /// Todo lo que lleva a una página pasa por aquí. La letra a pantalla completa se cierra, también si ya se
    /// estaba en ella: la taparía, y parecería que la orden no hace nada.
    private func move(_ change: () -> Bool) {
        closeFullScreenLyrics()
        guard change() else { return }
        selectedFolder = nil
        activateCurrentPage()
    }

    private func activateCurrentPage() {
        let entry = navigation.current
        let paint = Metrics.begin("page.paint", entry.route.name), isReturn = active != nil && pages[entry.id] != nil
        active?.deactivate()
        PaintMonitor.shared.painted(.nothing)
        let page = page(for: entry)
        active = page
        page.activate(paint: paint, isReturn: isReturn, subscribes: entry.route != .search || !search.isLibraryOnly)
        discardOldPages()
    }

    /// Las categorías solo se piden buscando en Apple Music.
    private func updateSearchLanding() {
        guard let active, active.route == .search else { return }
        if search.isLibraryOnly { active.deactivate() } else { active.activate(paint: nil) }
    }

    private func discardOldPages() {
        let positions = Dictionary(uniqueKeysWithValues: navigation.entries.enumerated().map { ($1.id, $0) })
        let section = navigation.entries[0]
        sections = sections.filter { $0.route != section.route && pages[$0.id]?.canStartOver == true }.suffix(Self.keptSections - 1) + [section]
        let kept = heldSections
        pages = pages.filter { positions[$0.key] != nil || kept.contains($0.key) }
        for (id, page) in pages where !kept.contains(id) && abs(positions[id, default: 0] - navigation.index) > Self.retainedDistance {
            page.releaseContent()
        }
    }
}

/// Fila que se puede elegir en la barra lateral. Un fijado y su playlist abren la misma página,
/// pero son dos filas, y solo se marca la que se ha pulsado.
enum SidebarItem: Hashable {
    case section(Route)
    case pin(id: String)
    case folder(id: String)
}

private extension SidebarPlaylist {
    /// Si abre esa página o tiene dentro una que la abre.
    func contains(route: Route) -> Bool { self.route == route || children.contains { $0.contains(route: route) } }
    /// Si es esa carpeta o la tiene dentro.
    func contains(folder id: String) -> Bool { route == nil && (self.id == id || children.contains { $0.contains(folder: id) }) }
}
