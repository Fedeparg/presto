import SwiftUI

/// Ventana principal: barra lateral, página actual y barra del reproductor.
///
/// Para tener los menús y atajos (⌘[, ⌘]) hay que añadir `PrestoCommands` a la escena, y
/// `DebugPanelScene` a la app para el panel de rendimiento.
public struct RootView: View {
    @State private var root: RootModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.sidebarRowSize) private var rowSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(TextSize.key) private var textSize = TextSize.standard
    private let player: PlayerBarModel?

    private var textScale: CGFloat { TextSize.scale(textSize) }

    /// - Parameters:
    ///   - source: de dónde salen los datos.
    ///   - initialRoute: sección con la que se abre la ventana.
    ///   - player: lo que suena. Sin él no hay barra del reproductor; con él está siempre, aunque no suene nada.
    ///   - search: el buscador. Sin él, la página Buscar solo tiene las categorías.
    ///   - showsDebugPanel: abre también la ventana del panel de rendimiento.
    public init(source: any PageSource, initialRoute: Route = .home, player: PlayerBarModel? = nil, search: (any SearchSource)? = nil, showsDebugPanel: Bool = false) {
        _root = State(initialValue: RootModel(source: source, initialRoute: initialRoute, player: player, search: search, isDebugPanelVisible: showsDebugPanel))
        self.player = player
    }

    public var body: some View {
        let _ = BodyCount.add("RootView")
        NavigationSplitView(columnVisibility: Binding { root.sidebarVisibility } set: { [root] in root.sidebarReported($0) }) {
            SidebarView(root: root)
                .toolbar(removing: .sidebarToggle)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { [root] in root.sidebarWidth = $0 }
                .background { SidebarFoldsInPlace() }
                // Lo último: con algo por fuera, el sistema no lo encuentra y la columna encoge.
                .navigationSplitViewColumnWidth(min: rowSize.columnWidth, ideal: rowSize.columnWidth, max: 320)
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
                .toolbarFloatsOverPage(of: root)
        }
        .modifier(Covered(isCovered: root.isLyricsFullScreen))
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
                    .modifier(Covered(isCovered: root.isLyricsFullScreen))
            }
        }
        .background { CoveredFocus(isCovered: root.isLyricsFullScreen) }
        .overlay {
            ZStack {
                if let player, root.isLyricsFullScreen { LyricsFullScreen(player: player, root: root).transition(Motion.fade) }
            }
        }
        .preference(key: CoversToolbar.self, value: root.isLyricsFullScreen)
        .modifier(LibraryDialogs(root: root))
        .background { EscapeKey(model: root) }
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
            let page = root.page(for: entry)
            if !root.removedPieces.contains(.page) {
                PageView(page: page)
                    .id(entry.id)
                    .environment(\.pageLayout, layouts.layout(width: proxy.size.width, textScale: textScale, hasPanel: root.isPanelVisible))
                    .environment(\.pageBreakpoints, PageBreakpoints(width: proxy.size.width, textScale: textScale))
                    // Instantáneo, como hace el sistema al cambiar de sección o de página: la nueva se
                    // ve entera en el primer fotograma y la anterior se suelta en ese momento.
                    .transition(.identity)
                    .onChange(of: proxy.size.width) { PageResizing.shared.changed() }
                    // Un fijado que se saca de la barra lateral deja de estarlo.
                    .modifier(DropTarget(spot: .page, root: root))
            }
        }
        .background { PageFindField(root: root) }
        // Cuando la página ya se ha entregado a la pantalla.
        .onChange(of: entry.id, initial: true) { AfterCommit.run { [root] in root.updateToolbar() } }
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
            .floatsOverPage(of: root)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.leading, sidebar)
            .padding(.trailing, panel)
            .animation(Motion.shift(reduceMotion: reduceMotion), value: root.sidebarVisibility)
            // La misma curva con la que se abre el panel, que es lo que la empuja.
            .animation(PlayerMotion.moving(PlayerMotion.panel, reduceMotion: reduceMotion), value: hasPanel)
        let _ = BodyCount.add("PlayerOverlay")
    }
}

private struct HistoryToolbar: ToolbarContent {
    let root: RootModel

    var body: some ToolbarContent {
        if root.navigation.canGoBack, !root.isLyricsFullScreen {
            ToolbarItem(placement: .navigation) {
                Button { root.goBack() } label: { Label(L10n.back.text, systemImage: "chevron.left") }
                    .help(L10n.back.text)
            }
        }
        ToolbarSpacer(.flexible)
        // Siempre hay un elemento, aunque no se vea, para mantener la altura de la barra: sin ninguno encoge
        // y todo el contenido saltaría 20 puntos al aparecer el botón de volver. El primero, para que su hueco no
        // separe del borde lo de la página.
        // Es una herramienta de desarrollo: solo sale si se ha abierto la app con el panel (`PRESTO_DEBUG_PANEL=1`).
        ToolbarItem(placement: .primaryAction) { DebugPanelButton(isShown: root.isDebugPanelVisible && !root.isLyricsFullScreen) }
            .sharedBackgroundVisibility(.hidden)
        PageToolbar(root: root)
    }
}

/// Menús de Presto: historial, controles del reproductor, letra y cola. Actúan sobre la ventana activa,
/// que puede ser la del minirreproductor.
public struct PrestoCommands: Commands {
    @FocusedValue(RootModel.self) private var root
    @FocusedValue(MiniPlayerModel.self) private var mini
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(VideoPlayerModel.self) private var video

    private var player: PlayerBarModel? { root?.player ?? mini?.player }

    public init() {}

    public var body: some Commands {
        CommandMenu(L10n.navigationMenu.text) {
            HistoryMenu(root: root)
            FindInPageButton(root: root)
            Divider()
            SectionMenu(root: root)
        }
        CommandMenu(L10n.controlsMenu.text) {
            if let video {
                VideoMenu(video: video)
            } else {
                PlayerMenu(player: player, root: root)
                VolumeExtremesMenu(player: player)
                Divider()
                PlaybackMenu(player: player)
            }
        }
        CommandMenu(L10n.songMenu.text) {
            SongMenu(root: root)
            Divider()
            NowPlayingSongMenu(root: root)
        }
        CommandGroup(after: .newItem) { NewPlaylistMenu(root: root) }
        MiniPlayerCommands()
        // Mostrar u ocultar la barra lateral, con el texto y el atajo del sistema.
        SidebarCommands()
        CommandGroup(after: .sidebar) {
            Toggle(L10n.lyrics.text, isOn: Binding { root?.isLyricsVisible ?? (mini?.panel == .lyrics) } set: { _ in root?.toggleLyrics() ?? mini?.toggle(.lyrics) })
                .keyboardShortcut("u", modifiers: [.command, .control])
                .disabled(!(root?.canToggleLyrics ?? mini?.canToggle(.lyrics) ?? false))
            Toggle(L10n.queue.text, isOn: Binding { root?.isQueueVisible ?? (mini?.panel == .queue) } set: { _ in root?.toggleQueue() ?? mini?.toggle(.queue) })
                .keyboardShortcut("u", modifiers: [.command, .option])
                .disabled(!(root?.canToggleQueue ?? mini?.canToggle(.queue) ?? false))
            Button((root?.isLyricsFullScreen == true ? L10n.closeFullScreen : .fullScreenLyrics).text) { root?.toggleLyricsFullScreen() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(root?.canToggleLyricsFullScreen != true)
            LyricsExtrasCommands(player: player)
            Divider()
            PageMenu(root: root)
            Divider()
            TextSizeMenu()
            Divider()
            Button(L10n.debugPanel.text) { openWindow(id: DebugPanelScene.id) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
        }
    }
}
