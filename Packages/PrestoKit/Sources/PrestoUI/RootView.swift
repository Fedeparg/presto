import SwiftUI

/// Ventana principal: barra lateral, página actual, barra del reproductor y panel de rendimiento.
///
/// Para tener los menús y atajos (⌘[, ⌘]) hay que añadir `PrestoCommands` a la escena.
public struct RootView: View {
    @State private var root: RootModel
    private let player: PlayerBarModel?

    /// - Parameters:
    ///   - source: de dónde salen los datos.
    ///   - initialRoute: sección con la que se abre la ventana.
    ///   - player: lo que suena. Sin él, o mientras no tenga nada, la barra del reproductor no se muestra.
    ///   - showsDebugPanel: abre la ventana con el panel de rendimiento visible.
    public init(source: any PageSource, initialRoute: Route = .home, player: PlayerBarModel? = nil, showsDebugPanel: Bool = false) {
        _root = State(initialValue: RootModel(source: source, initialRoute: initialRoute, player: player, isDebugPanelVisible: showsDebugPanel))
        self.player = player
    }

    public var body: some View {
        NavigationSplitView {
            SidebarView(root: root)
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: 180, ideal: 208, max: 320)
        } detail: {
            ContentArea(root: root)
                .overlay { if let player { PlayerOverlay(player: player, root: root) } }
                .overlay(alignment: .topTrailing) {
                    if root.isDebugPanelVisible { DebugPanel(root: root).padding(12) }
                }
                .allowsWindowActivationEvents(UIAutomation.acceptsGesturesWhileInactive ? true : nil)
                .toolbar { HistoryToolbar(root: root) }
                .toolbar(removing: .title)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }
        .frame(minWidth: 760, minHeight: 480)
        .environment(root)
        .focusedSceneValue(root)
        .background { WindowVisibilityReader { [root] in root.isWindowVisible = $0 } }
        .onAppear { root.start() }
        .onDisappear { root.stop() }
    }
}

/// La página de la entrada actual del historial y, ocultas debajo, las últimas visitadas.
///
/// Construir una página cuesta entre 40 y 100 ms aunque sus datos estén en memoria; enseñar una
/// que ya está construida, un fotograma. Las ocultas no reciben clics ni teclado, ni se anuncian.
private struct ContentArea: View {
    let root: RootModel

    var body: some View {
        // El ancho hace falta antes de pintar la primera tarjeta, y así se conoce en la primera pasada.
        GeometryReader { proxy in
            let current = root.page(for: root.navigation.current)
            let _ = current.viewportWidth = proxy.size.width
            ZStack {
                ForEach(root.livePages) { page in
                    let isCurrent = page === current
                    PageView(page: page)
                        .environment(\.isCurrentPage, isCurrent)
                        .opacity(isCurrent ? 1 : 0)
                        .allowsHitTesting(isCurrent)
                        .accessibilityHidden(!isCurrent)
                        .zIndex(isCurrent ? 1 : 0)
                }
            }
            .environment(\.pageLayout, PageLayout(width: proxy.size.width))
            // Cambiar el ancho recoloca todas las páginas creadas: las ocultas se sueltan.
            .onChange(of: proxy.size.width) { root.dropHiddenPages() }
        }
    }
}

extension EnvironmentValues {
    /// Si la página es la que se ve. Las demás siguen creadas, pero ocultas.
    @Entry var isCurrentPage = true
}

/// Panel de la cola y barra del reproductor, por encima de la página.
private struct PlayerOverlay: View {
    let player: PlayerBarModel
    let root: RootModel

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottom) {
                QueuePanelOverlay(player: player, root: root).frame(maxWidth: .infinity, alignment: .trailing)
                PlayerBarOverlay(player: player, root: root, width: proxy.size.width)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}

private struct HistoryToolbar: ToolbarContent {
    let root: RootModel

    var body: some ToolbarContent {
        if root.navigation.canGoBack {
            ToolbarItem(placement: .navigation) {
                Button { root.goBack() } label: { Label(L10n.back.text, systemImage: "chevron.left") }
                    .help(L10n.back.text)
            }
        }
        ToolbarSpacer(.flexible)
        // Además de abrir el panel, mantiene la altura de la barra: sin ningún elemento encoge
        // y todo el contenido saltaría 20 puntos al aparecer el botón de volver.
        ToolbarItem(placement: .primaryAction) { DebugPanelButton(root: root) }
            .sharedBackgroundVisibility(.hidden)
    }
}

/// Menús de Presto: historial, controles del reproductor y panel de rendimiento. Actúan sobre la ventana activa.
public struct PrestoCommands: Commands {
    @FocusedValue(RootModel.self) private var root

    public init() {}

    public var body: some Commands {
        CommandMenu(L10n.navigationMenu.text) {
            Button(L10n.back.text) { root?.goBack() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(root?.navigation.canGoBack != true)
            Button(L10n.forward.text) { root?.goForward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(root?.navigation.canGoForward != true)
        }
        CommandMenu(L10n.controlsMenu.text) { PlayerMenu(player: root?.player) }
        CommandGroup(after: .sidebar) {
            Button(L10n.debugPanel.text) { root?.isDebugPanelVisible.toggle() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(root == nil)
        }
    }
}
