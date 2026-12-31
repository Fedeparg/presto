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
            case .artwork: MiniPlayerArtwork(model: model, side: metrics.width)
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
        .task { await model.followNotices() }
        .modifier(UnderTitleBar())
        // La ventana crece hacia abajo: la ilustración no se mueve de donde está.
        .windowResizeAnchor(.top)
        .windowFullScreenBehavior(.disabled)
        .background { WindowLevelSetter(staysOnTop: staysOnTop) }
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
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { titleBar = $0 }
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

// MARK: Con la ilustración

/// La ilustración ocupa toda la ventana y los controles aparecen encima, fundidos con ella.
private struct MiniPlayerArtwork: View {
    let model: MiniPlayerModel
    let side: CGFloat

    /// Lo que tarda en fundirse el fondo de los controles con la carátula. Ellos empiezan debajo.
    private static let fade: CGFloat = 44

    @State private var isHovering = false
    @FocusState private var focus: MiniPlayerControl?
    /// Los controles no existen hasta que se ven: el tabulador llega antes a la ilustración, y ella los saca.
    @FocusState private var isArtworkFocused: Bool
    /// Se ha llegado con el tabulador, y no porque el sistema le dé el foco al abrir la ventana.
    @State private var isTabbing = false
    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var usesSwitchControl

    var body: some View {
        let _ = BodyCount.add("MiniPlayerArtwork")
        let now = model.player.nowPlaying
        let isRevealed = MiniPlayerReveal(
            isHovering: isHovering || UIAutomation.simulatesHover, hasFocus: focus != nil || (isArtworkFocused && isTabbing),
            usesAssistiveControl: usesVoiceOver || usesSwitchControl, hasContent: now != nil
        ).showsControls
        ArtworkView(now?.artwork, side: side, cornerRadius: 0, hasBorder: false)
            .gesture(WindowDragGesture())
            .modifier(TabReader(isFocused: $isArtworkFocused, isTabbing: $isTabbing))
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel(MiniPlayerText.spoken(now))
            // Con los controles escondidos, siguen a mano desde aquí para quien no usa el ratón.
            .accessibilityActions { MiniPlayerActions(model: model) }
            .accessibilityHidden(isRevealed)
            .overlay {
                ZStack {
                    if isRevealed { controls(now).transition(Motion.fade) }
                }
            }
            .modifier(HoverReader(isHovering: $isHovering))
            .windowButtons(isVisible: isRevealed)
    }

    private func controls(_ now: NowPlaying?) -> some View {
        let controls = MiniPlayerContents(layout: .artwork, player: model.player).controls
        return VStack(alignment: .trailing, spacing: 0) {
            HStack(spacing: 2) {
                if controls.contains(.volume) { MiniPlayerVolume(model: model, focus: $focus) }
                if controls.contains(.lyrics) { MiniPlayerPanelButton(model: model, panel: .lyrics, focus: $focus) }
                if controls.contains(.queue) { MiniPlayerPanelButton(model: model, panel: .queue, focus: $focus) }
                MiniPlayerMore(model: model, layout: .artwork, focus: $focus)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            // No es cristal: con una carátula clara detrás, sus botones blancos no se leían, ni teñido, porque con la
            // ventana en segundo plano pierde el tinte.
            .foregroundStyle(.white, .white.opacity(0.8), .white.opacity(0.4))
            .background { MiniPlayerVeil(fade: 0).clipShape(.capsule) }
            .padding(8)
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                MiniPlayerText(now: now, alignment: .center)
                if let now, controls.contains(.progress) { MiniPlayerPosition(model: model, clock: now.clock, showsTimes: true, focus: $focus) }
                MiniPlayerTransport(
                    player: model.player, isPlaying: now?.isPlaying == true,
                    order: controls.contains(.shuffle) ? .init(isShuffled: now?.isShuffled == true, repeatMode: now?.repeatMode ?? .off) : nil, focus: $focus
                )
            }
            .padding(.horizontal, 14)
            .padding(.top, Self.fade)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity)
            // Sobre un material, `.primary` y `.secondary` se mezclan con lo de detrás: con una carátula clara, el
            // artista bajaba de 3:1. Así, con una blanca del todo, pasa de 4,5:1.
            .foregroundStyle(.white, .white.opacity(0.8), .white.opacity(0.4))
            .background { MiniPlayerVeil(fade: Self.fade) }
        }
        // Sobre la carátula, siempre claros, sea cual sea la apariencia: como en Música. Lo encendido también, sobre un
        // fondo: el color de énfasis no se leería encima de cualquier cosa.
        .environment(\.colorScheme, .dark)
        .tint(.white)
    }
}

/// Lo que hay detrás de los controles: la carátula desenfocada y oscurecida, de borde a borde, que se va fundiendo
/// con ella hacia arriba. Con «Reducir transparencia» el material del sistema es opaco.
private struct MiniPlayerVeil: View {
    let fade: CGFloat

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            // El material solo no basta con una carátula blanca.
            Color.black.opacity(0.5)
        }
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: fade)
                Color.black
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Mira si la ventana se ve, para que al taparla o destaparla solo se repinte el progreso.
private struct MiniPlayerPosition: View {
    let model: MiniPlayerModel
    let clock: PlaybackClock
    let showsTimes: Bool
    let focus: MiniPlayerFocus

    var body: some View {
        MiniPlayerProgress(player: model.player, isVisible: model.host.isWindowVisible, clock: clock, showsTimes: showsTimes, focus: focus)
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
                    MiniPlayerText(now: now, alignment: .leading, reservesHeight: true)
                    if !metrics.stacksControls { controls(now) }
                }
            }
            if metrics.stacksControls { controls(now) }
            if let now, hasProgress { MiniPlayerPosition(model: model, clock: now.clock, showsTimes: false, focus: $focus) }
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
