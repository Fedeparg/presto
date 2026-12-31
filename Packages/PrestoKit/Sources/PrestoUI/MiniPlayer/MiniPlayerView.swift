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
            switch MiniPlayerLayout(hidesArtwork: hidesArtwork) {
            case .artwork: MiniPlayerArtwork(model: model, side: metrics.width)
            case .compact: MiniPlayerCompact(model: model, metrics: metrics)
            }
            if let panel = model.panel {
                MiniPlayerPanelView(model: model, panel: panel)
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

extension View {
    /// Los botones de cerrar y minimizar, que salen con los controles, como en Música. Escondidos,
    /// ⌘W y ⌘M siguen funcionando.
    fileprivate func windowButtons(isVisible: Bool) -> some View {
        toolbarVisibility(isVisible ? .automatic : .hidden, for: .windowToolbar)
    }
}

// MARK: Con la ilustración

/// La ilustración ocupa toda la ventana y los controles aparecen encima, en cristal.
private struct MiniPlayerArtwork: View {
    let model: MiniPlayerModel
    let side: CGFloat

    @State private var isHovering = false
    @FocusState private var focus: MiniPlayerControl?
    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var usesSwitchControl

    var body: some View {
        let _ = BodyCount.add("MiniPlayerArtwork")
        let now = model.player.nowPlaying
        let isRevealed = MiniPlayerReveal(
            isHovering: isHovering || UIAutomation.simulatesHover, hasFocus: focus != nil,
            usesAssistiveControl: usesVoiceOver || usesSwitchControl, hasContent: now != nil
        ).showsControls
        ArtworkView(now?.artwork, side: side, cornerRadius: 0, hasBorder: false)
            .gesture(WindowDragGesture())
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
        return GlassEffectContainer {
            VStack(alignment: .trailing, spacing: 0) {
                HStack(spacing: 2) {
                    if controls.contains(.volume) { MiniPlayerVolume(model: model, focus: $focus) }
                    if controls.contains(.lyrics) { MiniPlayerPanelButton(model: model, panel: .lyrics, focus: $focus) }
                    if controls.contains(.queue) { MiniPlayerPanelButton(model: model, panel: .queue, focus: $focus) }
                    MiniPlayerMore(model: model, layout: .artwork, focus: $focus)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .floatingGlass(.capsule)
                Spacer(minLength: 8)
                VStack(spacing: 4) {
                    MiniPlayerText(now: now, alignment: .center)
                    if let now, controls.contains(.progress) { MiniPlayerPosition(model: model, clock: now.clock, showsTimes: true, focus: $focus) }
                    MiniPlayerTransport(player: model.player, isPlaying: now?.isPlaying == true, focus: $focus)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .floatingGlass(.rect(cornerRadius: 16, style: .continuous))
            }
        }
        .padding(8)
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

private struct MiniPlayerPanelView: View {
    let model: MiniPlayerModel
    let panel: MiniPlayerPanel

    var body: some View {
        ZStack {
            switch panel {
            case .queue:
                QueuePanel(player: model.player, isVisible: true)
                    // La línea que lo separa de la página, a su izquierda: aquí no hay página.
                    .mask { Rectangle().padding(.leading, 1) }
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
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(panel.title.text)
    }
}

extension LyricsStyle {
    static let mini = LyricsStyle(fontSize: 18, spacing: 16, margin: 16, anchor: 0.2, blur: LyricsTuning.panelBlur)
}
