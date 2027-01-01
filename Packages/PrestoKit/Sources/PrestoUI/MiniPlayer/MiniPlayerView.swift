import SwiftUI

/// El contenido de la ventana: arriba, la ilustración o la fila pequeña; debajo, la cola o la letra.
struct MiniPlayerView: View {
    let model: MiniPlayerModel

    @AppStorage(MiniPlayerSettings.hidesArtworkKey) private var hidesArtwork = false
    @AppStorage(MiniPlayerSettings.staysOnTopKey) private var staysOnTop = false
    @Environment(\.textScale) private var textScale

    var body: some View {
        let _ = BodyCount.add("MiniPlayerView")
        let metrics = MiniPlayerMetrics(textScale: textScale)
        VStack(spacing: 0) {
            let layout = MiniPlayerLayout(hidesArtwork: hidesArtwork)
            switch layout {
            case .artwork: MiniPlayerArtwork(model: model, metrics: metrics)
            case .compact: MiniPlayerCompact(model: model, metrics: metrics)
            }
            if let panel = model.shownPanel {
                MiniPlayerPanelView(model: model, panel: panel, layout: layout)
                    .frame(minHeight: metrics.panelMinHeight, idealHeight: metrics.panelIdealHeight, maxHeight: MiniPlayerMetrics.panelMaxHeight)
            }
            // Debajo y no encima: en el tamaño pequeño taparía los controles, y no cabría.
            LibraryNoticeView(editing: model.notices).fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: metrics.width)
        // Con la ilustración grande toda la ventana es oscura, sea cual sea la apariencia, como en Música: sobre la
        // carátula los controles son siempre claros. Es la ventana, y no solo lo de dentro, para que lo sean también el
        // cristal de la barra de herramientas y los menús.
        .preferredColorScheme(MiniPlayerLayout(hidesArtwork: hidesArtwork) == .artwork ? .dark : nil)
        .task { await model.followNotices() }
        .modifier(UnderTitleBar())
        // La ventana crece hacia abajo: la ilustración no se mueve de donde está.
        .windowResizeAnchor(.top)
        .windowFullScreenBehavior(.disabled)
        .background { WindowLevelSetter(staysOnTop: staysOnTop) }
        .background { FullScreenOpener(player: model.player) }
        .background { EscapeKey(model: model) }
        .background { WindowVisibilityReader { [host = model.host] in if !UIAutomation.ignoresOcclusion { host.isWindowVisible = $0 } } }
        .allowsWindowActivationEvents(UIAutomation.acceptsGesturesWhileInactive ? true : nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.miniPlayer.text)
    }
}

/// El contenido llega hasta arriba, por debajo de los botones de la ventana. Con `ignoresSafeArea` a
/// secas la ventana seguiría midiendo lo que mide la barra de título de más, y sobraría por abajo.
private struct UnderTitleBar: ViewModifier {
    @State private var titleBar: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .padding(.bottom, -titleBar)
            .ignoresSafeArea(edges: .top)
            .background { TitleBarReader { [$titleBar] in $titleBar.wrappedValue = $0 } }
    }
}

/// SwiftUI se queda con el último cierre de `onHover` después de cerrar la ventana. Aquí solo lleva
/// consigo este booleano; escrito en la vista, retendría el modelo entero.
struct HoverReader: ViewModifier {
    @Binding var isHovering: Bool

    func body(content: Content) -> some View { content.onHover { [$isHovering] in $isHovering.wrappedValue = $0 } }
}

/// La ilustración recibe el foco del teclado y dice si ha sido con el tabulador. Solo se llega con «Navegación con
/// teclado», como a cualquier botón. Aparte, por lo mismo que `HoverReader`.
private struct TabReader: ViewModifier {
    let isFocused: FocusState<Bool>.Binding
    @Binding var isTabbing: Bool

    func body(content: Content) -> some View {
        content
            .focusable(interactions: .activate)
            .focused(isFocused)
            .onChange(of: isFocused.wrappedValue) { [$isTabbing] _, isFocused in
                $isTabbing.wrappedValue = isFocused && MiniPlayerReveal.isTab(NSApp.currentEvent)
            }
            // Si ya tenía el foco, el tabulador no se lo cambia: no hay otro sitio adonde ir hasta que salen.
            .onKeyPress(keys: [.tab, MiniPlayerReveal.backTab]) { [$isTabbing] _ in
                $isTabbing.wrappedValue = true
                return .ignored
            }
    }
}

extension View {
    /// Los botones de cerrar y minimizar, que salen con los controles, como en Música. Escondidos,
    /// ⌘W y ⌘M siguen funcionando.
    fileprivate func windowButtons(isVisible: Bool) -> some View {
        toolbarVisibility(isVisible ? .automatic : .hidden, for: .windowToolbar)
    }
}

/// El botón verde. Aparte y sin el modelo de la ventana: su cierre puede sobrevivirla.
private struct FullScreenOpener: View {
    let player: PlayerBarModel

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View { FullScreenButton(action: player.summary.hasContent ? open : nil) }

    private var open: @MainActor () -> Void {
        { [openWindow, dismissWindow] in MiniPlayerCommand.fullScreen.perform(isOpen: true, open: openWindow, dismiss: dismissWindow) }
    }
}

// MARK: Con la ilustración

/// La ilustración ocupa toda la ventana y los controles aparecen encima, fundidos con ella.
private struct MiniPlayerArtwork: View {
    let model: MiniPlayerModel
    let metrics: MiniPlayerMetrics

    /// Lo que tarda en fundirse el fondo de los controles con la carátula. Ellos empiezan debajo.
    private static let fade: CGFloat = 40

    @State private var isHovering = false
    /// Se prepara con la carátula y no al pasar el ratón: los controles salen con su fondo puesto.
    @State private var veil: ArtworkVeil?
    @FocusState private var focus: MiniPlayerControl?
    /// Los controles no existen hasta que se ven: el tabulador llega antes a la ilustración, y ella los saca.
    @FocusState private var isArtworkFocused: Bool
    /// Se ha llegado con el tabulador, y no porque el sistema le dé el foco al abrir la ventana.
    @State private var isTabbing = false
    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var usesSwitchControl
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let _ = BodyCount.add("MiniPlayerArtwork")
        let now = model.player.nowPlaying
        let isRevealed = MiniPlayerReveal(
            isHovering: isHovering || UIAutomation.simulatesHover, hasFocus: focus != nil || (isArtworkFocused && isTabbing),
            usesAssistiveControl: usesVoiceOver || usesSwitchControl, hasContent: now != nil
        ).showsControls
        ArtworkView(now?.artwork, side: metrics.width, cornerRadius: 0, hasBorder: false)
            .gesture(WindowDragGesture())
            .modifier(TabReader(isFocused: $isArtworkFocused, isTabbing: $isTabbing))
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel(MiniPlayerText.spoken(now))
            // Con los controles escondidos, siguen a mano desde aquí para quien no usa el ratón.
            .accessibilityActions { MiniPlayerActions(model: model) }
            .accessibilityHidden(isRevealed)
            .overlay(alignment: .bottom) {
                ZStack {
                    if isRevealed { controls(now).transition(Motion.fade) }
                }
            }
            .overlay(alignment: .top) {
                ZStack {
                    if isRevealed { MiniPlayerTopShade().transition(Motion.fade) }
                }
            }
            .modifier(HoverReader(isHovering: $isHovering))
            .modifier(VeilLoader(artwork: now?.artwork, side: metrics.width, veil: $veil))
            // En la barra de herramientas del sistema, como en Música: es la que mete los botones de la ventana hacia
            // dentro, y se esconde con ellos.
            .toolbar { MiniPlayerCorner(model: model, focus: $focus) }
            .toolbar(removing: .title)
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .windowButtons(isVisible: isRevealed)
    }

    private func controls(_ now: NowPlaying?) -> some View {
        let controls = MiniPlayerContents(layout: .artwork, player: model.player).controls
        let ink = MiniPlayerInk(contrast)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                MiniPlayerText(now: now, isLarge: true)
                HStack(spacing: 8) {
                    if let now, controls.contains(.favorite) { MiniPlayerStar(model: model, now: now, focus: $focus) }
                    MiniPlayerMore(model: model, layout: .artwork, focus: $focus)
                }
            }
            .frame(minHeight: metrics.grown(40))
            Group {
                if let now, controls.contains(.progress) {
                    MiniPlayerPosition(model: model, clock: now.clock, isLarge: true, focus: $focus)
                } else {
                    // En directo o sin nada sonando, lo demás no se mueve de su sitio.
                    Color.clear.frame(height: metrics.grown(38))
                }
            }
            .padding(.top, metrics.grown(20))
            MiniPlayerTransport(
                player: model.player, isPlaying: now?.isPlaying == true,
                order: controls.contains(.shuffle) ? .init(isShuffled: now?.isShuffled == true, repeatMode: now?.repeatMode ?? .off) : nil, isLarge: true, focus: $focus
            )
            .padding(.top, metrics.grown(14))
        }
        .padding(.horizontal, 16)
        .padding(.top, Self.fade)
        .padding(.bottom, metrics.grown(16))
        .frame(maxWidth: .infinity)
        // Blancos con distinta opacidad: `.primary` y `.secondary` se mezclarían con lo de detrás.
        .foregroundStyle(.white, .white.opacity(ink.artist), .white.opacity(ink.disabled))
        .background(alignment: .bottom) {
            GeometryReader { proxy in
                MiniPlayerBackdrop(veil: veil, artwork: now?.artwork, side: metrics.width, height: proxy.size.height - Self.fade, fade: Self.fade)
                    .offset(y: proxy.size.height - metrics.width)
            }
        }
        // Lo encendido también en blanco, sobre un fondo: el color de énfasis no se leería encima de cualquier cosa.
        .tint(.white)
    }
}

/// Prepara el fondo de los controles con cada carátula. Aparte, por lo mismo que `HoverReader`.
private struct VeilLoader: ViewModifier {
    let artwork: ArtworkSpec?
    let side: CGFloat
    @Binding var veil: ArtworkVeil?

    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorSchemeContrast) private var contrast

    private struct Key: Hashable {
        var request: ArtworkRequest?
        var brightest: Double
    }

    func body(content: Content) -> some View {
        // La misma petición que hace la carátula: sale de la memoria.
        let key = Key(request: ArtworkRequest(artwork, size: CGSize(width: side, height: side), scale: displayScale), brightest: ArtworkVeil.brightest(contrast))
        content.task(id: key) { [$veil] in
            let new = await ArtworkVeil.load(key.request, brightest: key.brightest)
            if !Task.isCancelled { $veil.wrappedValue = new }
        }
    }
}

/// Mira si la ventana se ve, para que al taparla o destaparla solo se repinte el progreso.
private struct MiniPlayerPosition: View {
    let model: MiniPlayerModel
    let clock: PlaybackClock
    var isLarge = false
    let focus: MiniPlayerFocus

    var body: some View {
        MiniPlayerProgress(player: model.player, isVisible: model.host.isWindowVisible, clock: clock, isLarge: isLarge, focus: focus)
    }
}

// MARK: Pequeño

/// Sin la ilustración grande: una miniatura, el título, el transporte y el progreso, siempre a la vista.
private struct MiniPlayerCompact: View {
    let model: MiniPlayerModel
    let metrics: MiniPlayerMetrics

    @State private var isHovering = false
    @FocusState private var focus: MiniPlayerControl?
    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var usesSwitchControl

    var body: some View {
        let _ = BodyCount.add("MiniPlayerCompact")
        let now = model.player.nowPlaying
        let hasProgress = MiniPlayerContents(layout: .compact, player: model.player).controls.contains(.progress)
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                ArtworkView(now?.artwork, side: metrics.thumbnailSide, cornerRadius: 6)
                VStack(alignment: .leading, spacing: 4) {
                    MiniPlayerText(now: now, reservesHeight: true)
                    if !metrics.stacksControls { controls(now) }
                }
            }
            if metrics.stacksControls { controls(now) }
            if let now, hasProgress { MiniPlayerPosition(model: model, clock: now.clock, focus: $focus) }
        }
        .padding(10)
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
        .modifier(HoverReader(isHovering: $isHovering))
        .windowButtons(isVisible: MiniPlayerReveal(
            isHovering: isHovering || UIAutomation.simulatesHover, hasFocus: focus != nil,
            usesAssistiveControl: usesVoiceOver || usesSwitchControl, hasContent: now != nil
        ).showsControls)
    }

    private func controls(_ now: NowPlaying?) -> some View {
        HStack(spacing: 0) {
            MiniPlayerTransport(player: model.player, isPlaying: now?.isPlaying == true, focus: $focus)
            MiniPlayerMore(model: model, layout: .compact, focus: $focus)
        }
    }
}

// MARK: La cola o la letra

/// Continúa lo que tiene encima: con la ilustración grande, sus colores, y con la fila pequeña, el fondo de la
/// ventana. Con otro fondo parecían dos ventanas apiladas.
private struct MiniPlayerPanelView: View {
    let model: MiniPlayerModel
    let panel: MiniPlayerPanel
    let layout: MiniPlayerLayout

    @Environment(\.colorScheme) private var colorScheme

    /// Lo que cambia con el tamaño va detrás y delante. En dos ramas, al cambiarlo se desmontaría la lista de la cola
    /// con todas sus filas, que es lo que evita `QueueMount`, y se perderían la posición y lo elegido.
    var body: some View {
        contents
            .background { if layout == .artwork { ArtworkBackdrop(artwork: model.player.nowPlaying?.artwork) } }
            .overlay(alignment: .top) { if layout == .compact { Divider() } }
            .environment(\.colorScheme, layout == .artwork ? .dark : colorScheme)
    }

    private var contents: some View {
        ZStack {
            switch panel {
            case .queue:
                QueuePanel(player: model.player, isVisible: true, mount: model.queueMount)
            case .lyrics:
                if model.player.summary.hasContent {
                    LyricsContent(player: model.player, root: model.host, style: .mini)
                        .modifier(LyricsCorner(player: model.player))
                } else {
                    Text(verbatim: L10n.lyricsUnavailable.text).prestoFont(.body).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.hasPlayerBar, false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(panel.title.text)
    }
}

extension LyricsStyle {
    static let mini = LyricsStyle(fontSize: 18, spacing: 16, margin: 16, anchor: 0.2, blur: LyricsTuning.panelBlur)
}
