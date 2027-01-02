import AppKit

/// Mueve la ventana principal desde código, para guiones de medición y pruebas.
///
/// Sigue el mismo camino que los clics del usuario, así que las medidas `page.paint`
/// son equivalentes. Si no hay ninguna ventana abierta, no hace nada.
@MainActor
public enum UIAutomation {
    /// Something is reading the window through accessibility.
    public static var isReadByAssistiveApp: Bool { PageModel.isRead }

    /// La última ventana que ha aparecido.
    static weak var root: RootModel?

#if PRESTO_PUBLICA
    // Las vistas los consultan, pero en la app que se reparte no hay quien los ponga: valen siempre lo mismo.
    static var acceptsGesturesWhileInactive: Bool { false }
    static var simulatesHover: Bool { false }
    static var disablesAnimations: Bool { false }
    static var ignoresOcclusion: Bool { false }
    static var openSettings: (() -> Void)? { nil }
    static var settingsDisplayHeight: CGFloat? { nil }
    static var keyWindow: NSWindow? { nil }
    static var windowScreens: [CGRect]? { nil }
#else
    /// En una ventana inactiva el primer clic solo la activa y los gestos no lo reciben. Con la
    /// pantalla bloqueada no se puede activar: sin esto, una prueba no podría usarlos. Hay que
    /// ponerlo antes de crear la ventana.
    public static var acceptsGesturesWhileInactive = false

    /// Pinta tarjetas y filas como si el ratón estuviera encima de todas: el sistema solo avisa
    /// del ratón de verdad. Afecta a lo que se pinte a partir de entonces.
    public static var simulatesHover = false

    /// Los desplazamientos automáticos son instantáneos: en una ventana que no se compone
    /// (pantalla bloqueada) una animación no avanza nunca.
    public static var disablesAnimations = false

    /// Que cuente solo lo que se ponga en `isWindowVisible`, y no que otra ventana la tape.
    public static var ignoresOcclusion = false

    /// En las pruebas, qué hacer en vez de abrir los Ajustes de la app.
    public static var openSettings: (() -> Void)?
    /// Como si la pantalla tuviera ese alto libre al abrir los Ajustes. Solo cuenta la primera vez: después
    /// el sistema conserva la ventana.
    public static var settingsDisplayHeight: CGFloat?
    /// La que haría de ventana activa: con la app detrás no hay ninguna.
    public static weak var keyWindow: NSWindow?
    /// Como si las pantallas fueran esas al colocar el minirreproductor: aparcado fuera, no hay que meterlo en ninguna.
    public static var windowScreens: [CGRect]?
#endif

    /// Como pulsar «Cerrar sesión…» en Ajustes, para capturar la pregunta. No la contesta.
    public static func askToSignOut(in settings: SettingsModel) { settings.askToSignOut() }

    /// How tall Settings opens where there is room for all of it.
    public static func settingsHeight(of settings: SettingsModel) -> CGFloat { SettingsView.idealHeight(of: settings) }

    /// Como ⌘N.
    public static func askNewPlaylist() { root?.editing.ask(.newEmptyPlaylist) }

    /// Como pulsar una sección en la barra lateral.
    public static func select(section: Route) { root?.select(section: section) }
    /// Como pulsar una tarjeta.
    public static func open(_ route: Route) { root?.open(route) }
    /// Como ⌘[ o el botón de volver.
    public static func goBack() { root?.goBack() }
    /// Como ⌘].
    public static func goForward() { root?.goForward() }
    /// Como ⌘L.
    public static func goToCurrentSong() { root?.goToCurrentSong() }
    /// La entrada del historial que se ve: es otra al abrir una página, aunque sea la misma ruta.
    public static var currentEntry: AnyHashable? { root.map { $0.navigation.current.id } }
    /// Como Esc en una lista: suelta lo elegido.
    public static func deselectTrack() { songList?.clearSelection() }
    /// La canción seleccionada en lo que se ve.
    public static var selectedTrackID: String? { root?.selectedTrack?.track.id }
    /// Como ⌘R.
    public static func reload() { root?.reloadPage() }
    /// La página que se ve está esperando a que la actualicen porque lo ha pedido el usuario.
    public static var isReloading: Bool { root.map { $0.page(for: $0.navigation.current).isReloading } ?? false }
    /// Lo que se ve es lo guardado porque no se ha podido actualizar.
    public static var showsSavedContent: Bool {
        root.map { root in
            let state = root.page(for: root.navigation.current).state
            return state.content != nil && state.errorMessage != nil
        } ?? false
    }
    /// Como ⌘F.
    public static func showSearch() { root?.showSearch() }
    /// Escribe en el buscador y, si se pide, abre los resultados.
    public static func search(_ text: String, showsResults: Bool = false) {
        root?.search.setText(text)
        if showsResults { root?.search.submit() }
    }
    /// El tamaño del texto, en tantos por ciento. Se guarda, como desde el menú.
    public static var textSize: Int {
        get { TextSize.percent() }
        set { UserDefaults.standard.set(newValue, forKey: TextSize.key) }
    }
    /// Los tamaños que hay.
    public static var textSizes: [Int] { TextSize.steps }
    /// Buscar solo en la biblioteca, como con el selector de ámbito. Se guarda, como al elegirlo.
    public static var isSearchingLibrary: Bool {
        get { root?.search.scope == .library }
        set { root?.search.setScope(newValue ? .library : .appleMusic) }
    }
    /// Lo escrito en el buscador.
    public static var searchText: String { root?.search.text ?? "" }
    /// Las sugerencias que se ven.
    public static var searchSuggestionCount: Int { root?.search.shownSuggestions.count ?? 0 }
    /// Si se ve el panel de debajo del campo.
    public static var isSearchPanelShown: Bool { root?.search.isPanelShown == true }
    /// Canciones, álbumes, artistas y playlists de la biblioteca que se han encontrado.
    public static var searchLibraryCount: Int {
        guard let library = root?.search.library else { return 0 }
        return library.songs.count + library.albums.count + library.artists.count + library.playlists.count
    }
    /// Si se ven resultados (no las categorías ni la lista de mientras se escribe).
    public static var isShowingSearchResults: Bool { if case .results = root?.search.mode { true } else { false } }
    public static var hasNoSearchResults: Bool { root?.search.hasNoResults == true }
    /// Su título.
    public static var selectedTrackTitle: String? { root?.selectedTrack?.track.title }
    /// Las filas elegidas de la lista de canciones que se ve.
    public static var selectedRows: IndexSet { songList?.selection.rows ?? [] }
    /// Elige las primeras de esa lista, o ninguna, sin pasar por el ratón ni el teclado: para medir lo que tarda.
    public static func selectRows(_ count: Int) { songList?.selectAll(count: count) }
    /// Como un clic en esa fila.
    public static func selectRow(_ row: Int) { songList?.click(row) }
    /// Como pulsar la cabecera de una columna: `title`, `artist`, `album` o `time`.
    public static func pressColumn(_ field: String) {
        if let field = ListSort.Field(rawValue: field) { shownPage?.press(field) }
    }
    /// Ordena la página que se ve: `artist`, `-artist` (al revés) o vacío (su orden).
    public static func sortPage(_ code: String) { shownPage?.sort(by: ListSort(code: code)) }
    /// El orden de la página que se ve, igual que en `sortPage`.
    public static var pageSort: String { shownPage?.request.sort?.code ?? "" }
    /// Olvida el orden de cada sección, que se guarda de una vez para otra.
    public static func forgetSorts() { ListSortMemory.forgetAll(in: .standard) }
    /// Como escribir en el campo de buscar de la página.
    public static func findInPage(_ text: String) { shownPage?.filter(text) }
    /// What the page is filtered by.
    public static var pageFilter: String { shownPage?.request.filter ?? "" }
    /// Like ⌥⌘F.
    public static func askToFindInPage() { root?.findInPage() }
    /// Está ordenando o filtrando fuera del hilo principal.
    public static var isListingPage: Bool { shownPage?.listing != nil }
    /// Las canciones o tarjetas que enseña la página, en su orden.
    public static var shownItemIDs: [String] {
        switch shownPage?.shown {
        case .grid(_, let cards): cards.map(\.id)
        case let content: content?.tracks.map(\.id) ?? []
        }
    }
    private static var shownPage: PageModel? { root.map { $0.page(for: $0.navigation.current) } }
    private static var songList: PageModel? {
        root.flatMap { $0.navigation.current.route == .search ? $0.search.resultsPage : $0.shownArtist ?? $0.page(for: $0.navigation.current) }
    }
    /// Lo elegido en Artistas.
    public static var chosenArtist: Route? { root?.artists.choice }
    /// La página de la derecha, en Artistas a dos columnas.
    public static var shownArtist: Route? { root?.shownArtist?.route }
    /// La ruta que se ve.
    public static var currentRoute: Route? { root?.navigation.current.route }
    /// La ventana principal escucha los cambios de la barra lateral y de la cuenta. Cerrada, no.
    public static var isFollowingSidebar: Bool { root?.isFollowingSidebar == true }
    /// Como pulsar el botón de la cola.
    public static func toggleQueue() { root?.toggleQueue() }
    /// El ratón, parado en el botón de la cola o fuera de él.
    public static func hoverQueueButton(_ inside: Bool) { root?.queueButtonHovered(inside) }
    /// Quita la lista sin esperar a que pase el plazo que se conserva cerrada.
    public static func forgetQueue() { root?.queueMount.unload() }
    /// A panel has just moved the sidebar and the system has not answered: until then, hiding it is taken for a late answer
    /// and undone.
    public static var isSidebarMoving: Bool { root?.panelRoom.isWaiting() == true }
    /// Como pulsar el altavoz.
    public static func toggleVolume() { root?.isVolumeExpanded.toggle() }

    /// Cómo llama VoiceOver al deslizador del progreso.
    public static var playbackPositionLabel: String { L10n.playbackPosition.text }
    public static var isVolumeExpanded: Bool { root?.isVolumeExpanded == true }
    public static var isSearchFieldFocused: Bool { root?.search.isFieldFocused == true }

    /// Como pulsar el botón de la letra.
    public static func toggleLyrics() { root?.toggleLyrics() }
    /// Como pulsar el botón de pantalla completa de la letra, o cerrarla.
    public static func toggleLyricsFullScreen() { root?.toggleLyricsFullScreen() }

    /// While «Now Playing» rises, where its buttons are seen, from the top left of the window: close, and go to the mini player.
    public static var risingButtons: [CGPoint] {
        guard let motion = root?.nowPlaying, motion.stage == .rising, let sheet = motion.sheet, let height = sheet.window?.contentView?.bounds.height else { return [] }
        func readers(in view: NSView) -> [RisingButton.Reader] { ((view as? RisingButton.Reader).map { [$0] } ?? []) + view.subviews.flatMap(readers) }
        return readers(in: sheet).map { motion.shown($0.convert($0.bounds, to: nil)) }.sorted { $0.minX < $1.minX }.map { CGPoint(x: $0.midX, y: height - $0.midY) }
    }

    public static var isLyricsVisible: Bool { root?.isLyricsVisible == true }
    public static var isLyricsFullScreen: Bool { root?.isLyricsFullScreen == true }
    public static var isFullScreenQueue: Bool { isLyricsFullScreen && root?.fullScreenPanel == .queue }
    public static var isQueueVisible: Bool { root?.isQueueVisible == true }
    /// Cuántas veces la ha tapado otra ventana sin que contara.
    public private(set) static var ignoredOcclusions = 0

    static func windowVisibilityChanged(_ isVisible: Bool, in root: RootModel) {
        if ignoresOcclusion {
            if !isVisible { ignoredOcclusions += 1 }
        } else {
            root.isWindowVisible = isVisible
        }
    }

    /// Si Presto cuenta como en primer plano, para lo que solo se mueve entonces: las pruebas van en
    /// segundo plano. `nil`, lo que diga el sistema.
    public static var isAppActive: Bool? {
        get { root?.simulatedActivity }
        set { root?.simulatedActivity = newValue }
    }
    public enum WindowPiece: Sendable { case page, capsule }
    /// Quita piezas de la ventana, para medir cuánto gasta cada una.
    public static var removedPieces: Set<WindowPiece> {
        get { root?.removedPieces ?? [] }
        set { root?.removedPieces = newValue }
    }
    /// Si la ventana se ve. Con la pantalla bloqueada el sistema dice que no; ponerlo a mano
    /// permite probar lo que solo avanza con la ventana a la vista.
    public static var isWindowVisible: Bool {
        get { root?.isWindowVisible == true }
        set { root?.isWindowVisible = newValue }
    }
}
