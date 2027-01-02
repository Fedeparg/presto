import SwiftUI

/// El contenido de la ventana: arriba, la ilustración o la fila pequeña; debajo, la cola o la letra.
struct MiniPlayerView: View {
    let model: MiniPlayerModel
    var system = SystemAppearance.shared
    /// Está en su ventana, que tiene barra de título: se cuenta con ella desde el principio.
    var hasTitleBar = false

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
        // cristal de la barra de herramientas y los menús. La pequeña dice la del sistema, y no `nil`: de `.dark` a `nil`, con
        // el sistema en claro, el fondo se aclara y el texto se queda en blanco (comprobado en macOS 27.3).
        .preferredColorScheme(MiniPlayerLayout(hidesArtwork: hidesArtwork) == .artwork ? .dark : system.scheme)
        .task { await model.followNotices() }
        .modifier(UnderTitleBar(hasToolbar: MiniPlayerLayout(hidesArtwork: hidesArtwork) == .artwork, startsKnown: hasTitleBar))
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
///
/// La medida llega cuando la ventana ya se ve. Se empieza con la de la última vez, para que no nazca más alta y encoja a la vista.
struct UnderTitleBar: ViewModifier {
    /// Without a toolbar, which is how the window always opens: the toolbar comes later, and the reader tells. This is the one of
    /// macOS 27.3; if it is another, it is corrected on reading it.
    @MainActor private static var known: CGFloat = 32

    private let hasToolbar: Bool
    @State private var titleBar: CGFloat

    init(hasToolbar: Bool, startsKnown: Bool) {
        self.hasToolbar = hasToolbar
        _titleBar = State(initialValue: startsKnown ? Self.known : 0)
    }

    func body(content: Content) -> some View {
        TitleBarOverlap(titleBar: titleBar) { content }
            .ignoresSafeArea(edges: .top)
            .background {
                TitleBarReader { [$titleBar, hasToolbar] in
                    if !hasToolbar { Self.known = $0 }
                    $titleBar.wrappedValue = $0
                }
            }
    }
}

/// Descuenta la barra de título al medir, y no al colocar.
///
/// La ventana mide contando con el hueco de debajo de la barra, y coloca en el alto entero. Un margen negativo sumaba la
/// barra las dos veces: con un panel abierto, que crece hasta donde le dejen, la cola y la letra acababan esa altura por
/// debajo de la ventana, midiera lo que midiera.
struct TitleBarOverlap: Layout {
    let titleBar: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let whole = ProposedViewSize(width: proposal.width, height: proposal.height.map { $0 + titleBar })
        guard let size = subviews.first?.sizeThatFits(whole) else { return .zero }
        return CGSize(width: size.width, height: max(0, size.height - titleBar))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: proposal)
    }
}

/// SwiftUI se queda con el último cierre de `onHover` después de cerrar la ventana. Aquí solo lleva
/// consigo este booleano; escrito en la vista, retendría el modelo entero.
struct HoverReader: ViewModifier {
    @Binding var isHovering: Bool

    func body(content: Content) -> some View { content.onHover { [$isHovering] in $isHovering.wrappedValue = $0 } }
}

/// Con los controles escondidos, la ilustración recibe el foco del teclado en su lugar y dice si ha sido con el
/// tabulador. Solo se llega con «Navegación con teclado», como a cualquier botón. Aparte, por lo mismo que `HoverReader`.
private struct TabReader: ViewModifier {
    let isFocused: FocusState<Bool>.Binding
    let isRevealed: Bool
    @Binding var isTabbing: Bool

    func body(content: Content) -> some View {
        content
            .focusable(!isRevealed, interactions: .activate)
            .focused(isFocused)
            .onChange(of: isFocused.wrappedValue) { [$isTabbing] _, isFocused in
                // Perderlo no cuenta: es lo que pasa al ir de aquí a los controles.
                if isFocused, MiniPlayerReveal.isTab(NSApp.currentEvent) { $isTabbing.wrappedValue = true }
            }
            // Ya lo tenía, del sistema al abrir la ventana. De aquí a los controles va el foco solo, en cuanto salen: si
            // se dejara seguir a la tecla, no habría aún ninguno al que ir.
            .onKeyPress(keys: [.tab, MiniPlayerReveal.backTab]) { [$isTabbing] _ in
                $isTabbing.wrappedValue = true
                return .handled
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
    @FocusState private var focus: MiniPlayerControl?
    /// Los controles no existen hasta que se ven: el tabulador llega antes a la ilustración, y ella los saca.
    @FocusState private var isArtworkFocused: Bool
    /// Se está usando el tabulador. No basta con mirar `focus`: entre la ilustración y la cápsula de arriba hay paradas que
    /// no son de ningún control, y ahí se esconderían. Se apaga cuando el ratón pasa por la ventana y se va; los controles,
    /// entonces, solo se esconden si el foco no está en uno de ellos.
    @State private var isTabbing = false
    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var usesSwitchControl
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let _ = BodyCount.add("MiniPlayerArtwork")
        let now = model.player.nowPlaying
        let isRevealed = MiniPlayerReveal(
            isHovering: isHovering || UIAutomation.simulatesHover, hasFocus: focus != nil || isTabbing,
            usesAssistiveControl: usesVoiceOver || usesSwitchControl, hasContent: now != nil
        ).showsControls
        // El fondo se prepara con la carátula y no al pasar el ratón: los controles salen con él puesto.
        let cover = model.cover.shown ?? .init(requested: now?.artwork, artwork: now?.artwork)
        ArtworkView(cover.artwork, side: metrics.width, cornerRadius: 0, hasBorder: false)
            .gesture(WindowDragGesture())
            .modifier(TabReader(isFocused: $isArtworkFocused, isRevealed: isRevealed, isTabbing: $isTabbing))
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel(MiniPlayerText.spoken(now))
            // Con los controles escondidos, siguen a mano desde aquí para quien no usa el ratón.
            .accessibilityActions { MiniPlayerActions(model: model) }
            .accessibilityHidden(isRevealed)
            .overlay(alignment: .bottom) {
                ZStack {
                    if isRevealed {
                        controls(now, over: cover)
                            .onAppear { if isTabbing { focus = MiniPlayerStar.isShown(model, now) ? .favorite : .more } }
                            .transition(Motion.fade)
                    }
                }
            }
            .overlay(alignment: .top) {
                ZStack {
                    if isRevealed { MiniPlayerTopShade(model: model).transition(Motion.fade) }
                }
            }
            .modifier(HoverReader(isHovering: $isHovering))
            .onChange(of: isHovering) { [$isTabbing] _, isHovering in if !isHovering { $isTabbing.wrappedValue = false } }
            .modifier(MiniPlayerCoverLoader(artwork: now?.artwork, side: metrics.width, cover: model.cover))
            // En la barra de herramientas del sistema, como en Música: es la que mete los botones de la ventana hacia
            // dentro, y se esconde con ellos.
            .toolbar { MiniPlayerCorner(model: model, focus: $focus) }
            .toolbar(removing: .title)
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .windowButtons(isVisible: isRevealed)
    }

    private func controls(_ now: NowPlaying?, over cover: MiniPlayerCover.Shown) -> some View {
        let controls = MiniPlayerContents(layout: .artwork, player: model.player).controls
        let ink = MiniPlayerInk(contrast)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                MiniPlayerSong(model: model, now: now, isLarge: true)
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
                MiniPlayerBackdrop(veil: cover.veil, artwork: cover.artwork, side: metrics.width, height: proxy.size.height - Self.fade, fade: Self.fade)
                    .offset(y: proxy.size.height - metrics.width)
            }
        }
        // Lo encendido también en blanco, sobre un fondo: el color de énfasis no se leería encima de cualquier cosa.
        .tint(.white)
    }
}

/// Lo mismo que `MiniPlayerPosition` para el título y el artista, que solo se mueven si se ven.
private struct MiniPlayerSong: View {
    let model: MiniPlayerModel
    let now: NowPlaying?
    var isLarge = false
    var reservesHeight = false

    var body: some View {
        MiniPlayerText(now: now, isLarge: isLarge, reservesHeight: reservesHeight).environment(\.isWindowShown, model.host.isWindowVisible)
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
                    MiniPlayerSong(model: model, now: now, reservesHeight: true)
                    if !metrics.stacksControls { controls(now) }
                }
            }
            if metrics.stacksControls { controls(now) }
            if let now, hasProgress { MiniPlayerPosition(model: model, clock: now.clock, focus: $focus) }
        }
        .padding(10)
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
        .modifier(HoverReader(isHovering: $isHovering))
        .onChange(of: now?.artwork, initial: true) { [cover = model.cover] _, artwork in cover.forget(unless: artwork) }
        .windowButtons(isVisible: MiniPlayerReveal(
            isHovering: isHovering || UIAutomation.simulatesHover, hasFocus: focus != nil,
            usesAssistiveControl: usesVoiceOver || usesSwitchControl, hasContent: now != nil
        ).showsControls)
    }

    private func controls(_ now: NowPlaying?) -> some View {
        HStack(spacing: 0) {
            MiniPlayerTransport(player: model.player, isPlaying: now?.isPlaying == true, focus: $focus)
            MiniPlayerReturnButton(focus: $focus)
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
    @Environment(\.textScale) private var textScale

    /// Lo que cambia con el tamaño va detrás y delante. En dos ramas, al cambiarlo se desmontaría la lista de la cola
    /// con todas sus filas, que es lo que evita `QueueMount`, y se perderían la posición y lo elegido.
    var body: some View {
        contents
            .background {
                if layout == .artwork {
                    ArtworkBackdrop(artwork: model.player.nowPlaying?.artwork)
                        .overlay(alignment: .top) { MiniPlayerSeam(veil: model.cover.shown?.veil, side: MiniPlayerMetrics(textScale: textScale).width) }
                }
            }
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
    static let mini = LyricsStyle(fontSize: 18, spacing: 16, margin: 16, anchor: 0.2, blur: LyricsTuning.miniBlur, crossfades: true)
}
