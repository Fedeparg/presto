import SwiftUI

/// Ventana principal: barra lateral, página actual y barra del reproductor.
///
/// Para tener los menús y atajos (⌘[, ⌘]) hay que añadir `PrestoCommands` a la escena, y
/// `DebugPanelScene` a la app para el panel de rendimiento.
public struct RootView: View {
    @State private var root: RootModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.sidebarRowSize) private var rowSize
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
        NavigationSplitView(columnVisibility: $root.sidebarVisibility) {
            SidebarView(root: root)
                .toolbar(removing: .sidebarToggle)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { [root] in root.sidebarWidth = $0 }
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
        }
        // Mide siempre lo que la ventana: al abrir un panel en una estrecha, las columnas se salen
        // de ella un momento.
        .frame(minWidth: 760, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { [root] in root.windowWidth = $0 }
        // En la ventana y no en la columna de contenido, que cambia de ancho mientras se abre el
        // panel: la barra se movería debajo del ratón.
        .overlay {
            if let player {
                PlayerOverlay(player: player, root: root)
                    .allowsWindowActivationEvents(UIAutomation.acceptsGesturesWhileInactive ? true : nil)
            }
        }
        .overlay {
            ZStack {
                if let player, root.isLyricsFullScreen { LyricsFullScreen(player: player, root: root).transition(Motion.fade) }
            }
        }
        .modifier(LibraryDialogs(root: root))
        .background { EscapeKey(root: root) }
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
    @AppStorage(SwitchSetting.libraryEditingKey) private var allowsEditing = true

    /// Encender o apagar la edición monta la página otra vez: estrellas, botones y menús preguntan si se
    /// puede editar al pintarse, y a la fuente no se la puede observar.
    private struct Identity: Hashable { var entry: Int; var allowsEditing: Bool }

    var body: some View {
        // El ancho hace falta antes de pintar la primera tarjeta, y así se conoce en la primera pasada.
        let entry = root.navigation.current
        GeometryReader { proxy in
            let page = root.page(for: entry)
            PageView(page: page)
                .id(Identity(entry: entry.id, allowsEditing: allowsEditing))
                .environment(\.pageLayout, PageLayout(width: proxy.size.width, textScale: textScale))
                .environment(\.pageBreakpoints, PageBreakpoints(width: proxy.size.width, textScale: textScale))
                // Instantáneo, como hace el sistema al cambiar de sección o de página: la nueva se
                // ve entera en el primer fotograma y la anterior se suelta en ese momento.
                .transition(.identity)
        }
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
    }
}

/// Barra del reproductor: centrada en todo lo que queda a la derecha de la barra lateral, panel
/// incluido. Los paneles dejan abajo `PageLayout.playerClearance` para que no les tape nada.
private struct PlayerOverlay: View {
    let player: PlayerBarModel
    let root: RootModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Ancho cero: no hay que apartarse de ningún panel.
        PlayerBarOverlay(player: player, root: root, width: 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.leading, root.sidebarVisibility == .detailOnly ? 0 : root.sidebarWidth)
            .animation(Motion.shift(reduceMotion: reduceMotion), value: root.sidebarVisibility)
    }
}

private struct HistoryToolbar: ToolbarContent {
    let root: RootModel

    var body: some ToolbarContent {
        if root.isLyricsFullScreen {
            ToolbarItem(placement: .navigation) {
                Button { root.toggleLyricsFullScreen() } label: { Label(L10n.closeFullScreen.text, systemImage: "xmark") }
                    .help(L10n.closeFullScreen.text)
                    .keyboardShortcut(.cancelAction)
            }
        } else if root.navigation.canGoBack {
            ToolbarItem(placement: .navigation) {
                Button { root.goBack() } label: { Label(L10n.back.text, systemImage: "chevron.left") }
                    .help(L10n.back.text)
            }
        }
        ToolbarSpacer(.flexible)
        // Además de abrir el panel, mantiene la altura de la barra: sin ningún elemento encoge
        // y todo el contenido saltaría 20 puntos al aparecer el botón de volver.
        ToolbarItem(placement: .primaryAction) { DebugPanelButton().opacity(root.isLyricsFullScreen ? 0 : 1) }
            .sharedBackgroundVisibility(.hidden)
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
            Button(L10n.back.text) { root?.goBack() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(root?.navigation.canGoBack != true)
            Button(L10n.forward.text) { root?.goForward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(root?.navigation.canGoForward != true)
            Button(L10n.reload.text) { root?.reloadPage() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(root == nil)
            Divider()
            Button(L10n.search.text) { root?.showSearch() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(root == nil)
            Divider()
            SectionMenu(root: root)
        }
        CommandMenu(L10n.controlsMenu.text) {
            if let video {
                VideoMenu(video: video)
            } else {
                PlayerMenu(player: player)
                VolumeExtremesMenu(player: player)
                Divider()
                PlaybackMenu(player: player)
            }
        }
        CommandMenu(L10n.songMenu.text) { SongMenu(root: root) }
        MiniPlayerCommands()
        // Mostrar u ocultar la barra lateral, con el texto y el atajo del sistema.
        SidebarCommands()
        CommandGroup(after: .sidebar) {
            Toggle(L10n.lyrics.text, isOn: Binding { root?.isLyricsVisible ?? (mini?.panel == .lyrics) } set: { _ in root?.toggleLyrics() ?? mini?.toggle(.lyrics) })
                .keyboardShortcut("u", modifiers: [.command, .control])
                .disabled(player?.summary.hasContent != true || root?.isLyricsFullScreen == true)
            Toggle(L10n.queue.text, isOn: Binding { root?.isQueueVisible ?? (mini?.panel == .queue) } set: { _ in root?.toggleQueue() ?? mini?.toggle(.queue) })
                .keyboardShortcut("u", modifiers: [.command, .option])
                .disabled(player?.summary.hasContent != true || root?.isLyricsFullScreen == true)
            Button((root?.isLyricsFullScreen == true ? L10n.closeFullScreen : .fullScreenLyrics).text) { root?.toggleLyricsFullScreen() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(root?.player?.summary.hasContent != true)
            Divider()
            TextSizeMenu()
            Divider()
            Button(L10n.debugPanel.text) { openWindow(id: DebugPanelScene.id) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
        }
    }
}
