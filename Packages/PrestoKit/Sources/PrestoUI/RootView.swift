import SwiftUI

/// Ventana principal: barra lateral, página actual y barra del reproductor.
///
/// Para tener los menús y atajos (⌘[, ⌘]) hay que añadir `PrestoCommands` a la escena, y
/// `DebugPanelScene` a la app para el panel de rendimiento.
public struct RootView: View {
    @State private var root: RootModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(TextSize.key) private var textSize = TextSize.standard
    private let player: PlayerBarModel?

    private var textScale: CGFloat { TextSize.scale(textSize) }

    /// - Parameters:
    ///   - source: de dónde salen los datos.
    ///   - initialRoute: sección con la que se abre la ventana.
    ///   - player: lo que suena. Sin él no hay barra del reproductor; con él está siempre, aunque no suene nada.
    ///   - search: el buscador. Sin él, la página Buscar solo tiene las categorías.
    ///   - updates: new versions of Presto. Without it there is no notice in the sidebar.
    ///   - showsDebugPanel: abre también la ventana del panel de rendimiento.
    public init(source: any PageSource, initialRoute: Route = .home, player: PlayerBarModel? = nil, search: (any SearchSource)? = nil, updates: UpdateModel? = nil, showsDebugPanel: Bool = false) {
        let root = RootModel(source: source, initialRoute: initialRoute, player: player, search: search, isDebugPanelVisible: showsDebugPanel)
        root.updates = updates
        _root = State(initialValue: root)
        self.player = player
    }

    /// For tests that need the model of the window they look at: `UIAutomation.root` is whoever started last.
    init(root: RootModel) {
        _root = State(initialValue: root)
        player = nil
    }

    public var body: some View {
        let _ = BodyCount.add("RootView")
        NavigationSplitView(columnVisibility: Binding { root.sidebarVisibility } set: { [root] in root.sidebarReported($0) }) {
            SidebarView(root: root)
                .toolbar(removing: .sidebarToggle)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { [root] in root.sidebarWidth = $0 }
                .background { SidebarFoldsInPlace() }
                // Lo último: con algo por fuera, el sistema no lo encuentra y la columna encoge.
                .navigationSplitViewColumnWidth(min: SidebarWidth.standard, ideal: SidebarWidth.standard, max: 320)
        } detail: {
            ContentArea(root: root)
                // Se repite en cada pieza: la página, el panel y la barra se alojan aparte y no lo heredan.
                .allowsWindowActivationEvents(UIAutomation.acceptsGesturesWhileInactive ? true : nil)
                .panelInspector(root: root) {
                    if let player {
                        SidePanel(player: player, root: root)
                            .allowsWindowActivationEvents(UIAutomation.acceptsGesturesWhileInactive ? true : nil)
                            .inspectorColumnWidth(root.panelWidth(textScale: textScale))
                    }
                }
                .toolbar { HistoryToolbar(root: root) }
                .toolbar(removing: .title)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }
        .modifier(Covered(isCovered: root.nowPlaying.covers, isHidden: root.isLyricsFullScreen, isDisabled: false))
        // Mide siempre lo que la ventana: al abrir un panel en una estrecha, las columnas se salen
        // de ella un momento.
        .frame(minWidth: 760, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { [root] in root.windowWidth = $0 }
        .onChange(of: reduceMotion, initial: true) { root.reducesMotion = reduceMotion }
        // En la ventana y no en la columna de contenido: así su sitio sale de lo que se ha pedido, y no del
        // ancho que el sistema le da a la columna en cada paso de la animación.
        .overlay {
            if let player, !root.removedPieces.contains(.capsule) {
                PlayerOverlay(player: player, root: root)
                    .allowsWindowActivationEvents(UIAutomation.acceptsGesturesWhileInactive ? true : nil)
                    .modifier(Covered(isCovered: root.nowPlaying.covers, isHidden: root.isLyricsFullScreen))
            }
        }
        .background { CoveredFocus(isCovered: root.nowPlaying.covers) }
        .overlay {
            ZStack {
                if let player, root.nowPlaying.isMounted { NowPlayingSheet(player: player, root: root) }
            }
        }
        .preference(key: CoversToolbar.self, value: root.nowPlaying.removesPageButtons)
        .modifier(LibraryDialogs(root: root))
        .background { EscapeKey(model: root) }
        .background { OpeningFocus() }
        .background { PanelMotionWindow(motion: root.panelMotion) }
        .background { NowPlayingMotionWindow(motion: root.nowPlaying) }
        .background { PanelTitlebarRoom(root: root) }
        .modifier(TextSizing())
        .environment(root)
        .focusedSceneValue(root)
        .background { TextSizeAlternateKey() }
        .background { WindowVisibilityReader { [root] in UIAutomation.windowVisibilityChanged($0, in: root) } onFullScreen: { [root] in root.isWindowFullScreen = $0 } }
        .onAppear {
            root.start()
            if root.isDebugPanelVisible { openWindow(id: DebugPanelScene.id) }
        }
        .onDisappear { root.stop() }
    }
}

/// La página de la entrada actual del historial.
private struct ContentArea: View {
    let root: RootModel

    @Environment(\.textScale) private var textScale
    @State private var layouts = PageLayoutMemory()

    var body: some View {
        let _ = BodyCount.add("ContentArea")
        // El ancho hace falta antes de pintar la primera tarjeta, y así se conoce en la primera pasada.
        let entry = root.navigation.current
        GeometryReader { proxy in
            let width = width(measured: proxy.size.width)
            if !root.removedPieces.contains(.page) {
                PageStack(root: root, width: width, layout: layouts.layout(width: width, textScale: textScale, hasPanel: root.isPanelVisible), breakpoints: PageBreakpoints(width: width, textScale: textScale))
                    .onChange(of: proxy.size.width) { PageResizing.shared.changed() }
                    .steadyDragRegion()
                    // Un fijado que se saca de la barra lateral deja de estarlo.
                    .modifier(DropTarget(spot: .page, root: root))
            }
        }
        .background { PageFindField(root: root) }
    }

    /// La primera vez que se abre la columna del panel, el sistema coloca antes la página descontándole dos veces la barra
    /// lateral. Hacerle caso era evaluarla entera para una medida que no se llega a ver, y otra vez para la buena.
    private func width(measured width: CGFloat) -> CGFloat {
        guard root.isPanelVisible, root.isSidebarShown else { return width }
        let asked = root.windowWidth - root.sidebarWidth - root.panelWidth(textScale: textScale)
        return abs(asked - width - root.sidebarWidth) < 1 ? asked : width
    }
}

/// La cola o la letra, en la columna lateral del sistema: una a la vez.
private struct SidePanel: View {
    let player: PlayerBarModel
    let root: RootModel

    var body: some View {
        ZStack {
            QueuePanelOverlay(player: player, root: root)
            LyricsPanelOverlay(player: player, root: root)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // La cápsula se queda sobre la página: aquí no hay que dejarle sitio.
        .environment(\.hasPlayerBar, false)
        .overCurrentPage(of: root)
    }
}

/// Barra del reproductor: centrada en la página, entre la barra lateral y el panel, como en Música.
/// Al abrir un panel se aparta con él, y nunca lo tapa.
private struct PlayerOverlay: View {
    let player: PlayerBarModel
    let root: RootModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.textScale) private var textScale

    var body: some View {
        let hasPanel = root.isPanelVisible
        let sidebar = root.sidebarVisibility == .detailOnly ? 0 : root.sidebarWidth
        let panel = hasPanel ? root.panelWidth(textScale: textScale) : 0
        PlayerBarOverlay(player: player, root: root, margin: PlayerBarOverlay.margin(pageWidth: root.windowWidth - sidebar - panel))
            .matchesCurrentPage(of: root)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.leading, sidebar)
            .padding(.trailing, panel)
            .animation(Motion.shift(reduceMotion: reduceMotion), value: root.sidebarVisibility)
        let _ = BodyCount.add("PlayerOverlay")
    }
}

/// Lo lee todo de la página de la barra, que llega después de verse la nueva (`PageStack`): si algo saliera de
/// `navigation`, la barra se colocaría en el mismo fotograma que la página, y cuesta tanto como ella.
private struct HistoryToolbar: ToolbarContent {
    let root: RootModel

    var body: some ToolbarContent {
        if let page = root.toolbarPage, page.hasPageBehind, !root.nowPlaying.removesPageButtons {
            ToolbarItem(placement: .navigation) {
                Button { root.goBack() } label: { Label(L10n.back.text, systemImage: "chevron.left") }
                    .help(L10n.back.text)
            }
        }
        // En Canciones el título va aquí y no en la página, como en Música: la tabla la ocupa entera.
        if root.toolbarPage?.route == .librarySongs, !root.nowPlaying.removesPageButtons {
            ToolbarItem(placement: .navigation) {
                Text(verbatim: L10n.songs.text).prestoFont(.title3.weight(.semibold)).foregroundStyle(.secondary).fixedSize().accessibilityAddTraits(.isHeader)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        ToolbarSpacer(.flexible)
        // Siempre hay un elemento, aunque no se vea, para mantener la altura de la barra: sin ninguno encoge
        // y todo el contenido saltaría 20 puntos al aparecer el botón de volver. El primero, para que su hueco no
        // separe del borde lo de la página.
        // Es una herramienta de desarrollo: solo sale si se ha abierto la app con el panel (`PRESTO_DEBUG_PANEL=1`).
        ToolbarItem(placement: .primaryAction) { DebugPanelButton(isShown: root.isDebugPanelVisible && !root.nowPlaying.removesPageButtons) }
            .sharedBackgroundVisibility(.hidden)
        PageToolbar(root: root)
    }
}

/// Menús de Presto: qué lleva cada uno está en `Support/MenuBar.swift`. Actúan sobre la ventana activa, que puede
/// ser la del minirreproductor.
///
/// SwiftUI pone los menús propios detrás de «Visualización»: «Canción», que en Música va delante, no puede ir ahí.
public struct PrestoCommands: Commands {
    @FocusedValue(RootModel.self) private var root
    @FocusedValue(MiniPlayerModel.self) private var mini
    @FocusedValue(NowPlayingWindowModel.self) private var nowPlaying
    @FocusedValue(VideoPlayerModel.self) private var video
    private let settings: SettingsModel?
    private let updates: UpdateModel?

    private var player: PlayerBarModel? { root?.player ?? mini?.player ?? nowPlaying?.player }

    /// - Parameter settings: el de la ventana de Ajustes, para cerrar la sesión desde «Cuenta».
    /// - Parameter updates: for “Check for Updates…”. Without it the command is not there.
    public init(settings: SettingsModel?, updates: UpdateModel? = nil) { (self.settings, self.updates) = (settings, updates) }

    public var body: some Commands {
        CommandGroup(after: .appInfo) { if let updates { UpdateMenu(model: updates) } }
        CommandGroup(replacing: .newItem) { NewPlaylistMenu(root: root) }
        CommandGroup(after: .saveItem) {
            Divider()
            SidebarItemMenu(root: root)
        }
        // Delante de la barra lateral, que es nuestra: el sistema pone este grupo antes que el suyo.
        CommandGroup(before: .toolbar) { ViewMenu(root: root, mini: mini) }
        // Mostrar u ocultar la barra lateral, con el texto y el atajo del sistema.
        SidebarCommands()
        CommandGroup(after: .sidebar) { ViewExtrasMenu(player: player) }
        CommandMenu(L10n.songMenu.text) {
            SongMenu(root: root)
            Divider()
            NowPlayingSongMenu(root: root)
        }
        CommandMenu(L10n.controlsMenu.text) {
            if let video { VideoMenu(video: video) } else { ControlsMenu(player: player, root: root) }
        }
        CommandMenu(L10n.accountMenu.text) { AccountMenu(root: root, settings: settings) }
        CommandMenu(L10n.navigationMenu.text) {
            HistoryMenu(root: root)
            Divider()
            SectionMenu(root: root)
        }
        CommandGroup(after: .windowSize) { WindowMenu(root: root) }
        // Este grupo del sistema está vacío: sin nada en él quedaban dos separadores seguidos.
        CommandGroup(before: .singleWindowList) { MiniPlayerOnTopToggle() }
        CommandGroup(replacing: .help) { HelpMenu() }
    }
}
