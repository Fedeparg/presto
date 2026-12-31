import SwiftUI

/// La ventana de vídeo, aparte de la principal como en Música.
public struct VideoScene: Scene {
    static let windowID = "video"
    static let staysOnTopKey = "video.staysOnTop"

    private let video: VideoPlayerModel

    public init(video: VideoPlayerModel) { self.video = video }

    public var body: some Scene {
        Window(L10n.video.text, id: Self.windowID) { VideoWindow(video: video) }
            .windowStyle(.hiddenTitleBar)
            .windowBackgroundDragBehavior(.enabled)
            .windowResizability(.contentMinSize)
            .defaultSize(width: 960, height: 540)
            // Solo se abre con un vídeo: ni al arrancar, ni al restaurar ventanas, ni desde el menú Ventana.
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
            .commandsRemoved()
    }
}

extension View {
    /// Abre la ventana de vídeo, o la trae delante, cada vez que se pide un vídeo.
    public func opensVideos(of video: VideoPlayerModel) -> some View { modifier(VideoOpener(video: video)) }
}

private struct VideoOpener: ViewModifier {
    let video: VideoPlayerModel
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onChange(of: video.presentation) { openWindow(id: VideoScene.windowID) }
    }
}

struct VideoWindow: View {
    let video: VideoPlayerModel

    @AppStorage(VideoScene.staysOnTopKey) private var staysOnTop = false
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.accessibilitySwitchControlEnabled) private var isSwitchControlOn
    @State private var areControlsVisible = true
    @State private var isScrubbing = false
    @State private var isOverControls = false
    /// Sube con cada movimiento del ratón o tecla; al cambiar, la cuenta para esconderse empieza de nuevo.
    @State private var activity = 0
    @State private var lastActivity = ContinuousClock.now
    @FocusState private var isStageFocused: Bool

    var body: some View {
        ZStack {
            Color.black
            VideoSurface(video: video).accessibilityHidden(true)
            stage
            // Con VoiceOver, un vídeo que no empieza es solo silencio.
            if case .failed(let message) = video.phase { VideoFailure(video: video, message: message).onAppear { Announcer.post(message) } }
        }
        .overlay(alignment: .bottom) {
            if areControlsVisible, video.canControl {
                VideoControls(video: video, isScrubbing: $isScrubbing)
                    .padding(16)
                    .onHover { isOverControls = $0 }
                    // Un fundido corto vale también con «Reducir movimiento»: no se mueve nada.
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .frame(minWidth: 480, minHeight: 270)
        .environment(\.colorScheme, .dark)
        .background { WindowLevelSetter(staysOnTop: staysOnTop) }
        .background { WindowVisibilityReader { [video] in if !UIAutomation.ignoresOcclusion { video.isWindowVisible = $0 } } }
        .navigationTitle(video.item?.title ?? L10n.video.text)
        .pointerVisibility(areControlsVisible ? .automatic : .hidden)
        .onContinuousHover { if case .active = $0 { noteActivity() } }
        .task(id: Countdown(activity: activity, canHide: canHide)) { await hideLater() }
        .background { TextSizeAlternateKey() }
        .modifier(TextSizing())
        .focusedSceneValue(video)
        .onChange(of: video.item == nil) { _, isEmpty in if isEmpty { dismissWindow(id: VideoScene.windowID) } }
        .onDisappear { video.actions.close() }
    }

    /// Zona del vídeo: recibe el teclado, y el doble clic pone la pantalla completa.
    private var stage: some View {
        Color.clear
            .contentShape(Rectangle())
            .focusable()
            .focusEffectDisabled()
            .focused($isStageFocused)
            .onAppear { isStageFocused = true }
            .onKeyPress(.leftArrow) { skip(-VideoPlayerModel.skipSeconds) }
            .onKeyPress(.rightArrow) { skip(VideoPlayerModel.skipSeconds) }
            .onKeyPress(keys: [.tab]) { _ in
                // Al salir hacia los controles tienen que verse.
                noteActivity()
                return .ignored
            }
            .onTapGesture(count: 2) { video.toggleFullScreen() }
            .overlay { if video.phase == .loading { VideoLoading() } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([video.item?.title, video.item?.artist].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityValue(status)
            .accessibilityAction { video.togglePlayPause() }
            .accessibilityHidden(isFailed)
    }

    /// Entonces lo que se lee es el aviso.
    private var isFailed: Bool { if case .failed = video.phase { true } else { false } }

    private var status: String {
        switch video.phase {
        case .loading: L10n.loading.text
        case .playing: L10n.playing.text
        case .paused, .ended: L10n.paused.text
        case .failed(let message): message
        }
    }

    private struct Countdown: Hashable { var activity: Int; var canHide: Bool }

    private var canHide: Bool {
        VideoControlsPolicy.canHide(phase: video.phase, isAssisted: isVoiceOverOn || isSwitchControlOn, isUsingControls: isScrubbing || isOverControls || !isStageFocused)
    }

    private func hideLater() async {
        guard canHide else { return setControlsVisible(true) }
        try? await Task.sleep(for: VideoControlsPolicy.delay)
        if !Task.isCancelled { setControlsVisible(false) }
    }

    private func skip(_ seconds: Double) -> KeyPress.Result {
        noteActivity()
        video.skip(seconds)
        return .handled
    }

    /// El ratón avisa con cada punto que se mueve: basta con apuntarlo de vez en cuando.
    private func noteActivity() {
        setControlsVisible(true)
        let now = ContinuousClock.now
        guard now - lastActivity > .milliseconds(300) else { return }
        lastActivity = now
        activity += 1
    }

    private func setControlsVisible(_ isVisible: Bool) {
        guard isVisible != areControlsVisible else { return }
        withAnimation(.smooth(duration: 0.25)) { areControlsVisible = isVisible }
    }
}

/// Solo si la espera se nota, para que no parpadee.
private struct VideoLoading: View {
    @State private var isSlow = false

    var body: some View {
        ZStack { if isSlow { ProgressView().controlSize(.large) } }
            .task {
                try? await Task.sleep(for: .milliseconds(250))
                if !Task.isCancelled { isSlow = true }
            }
    }
}

private struct VideoFailure: View {
    let video: VideoPlayerModel
    let message: String

    @Environment(\.openURL) private var openURL

    var body: some View {
        ContentUnavailableView {
            Label { Text(verbatim: L10n.videoFailed.text).prestoFont(.unavailable) } icon: { Image(systemName: "music.note.tv") }
        } description: {
            Text(verbatim: message).prestoFont(.unavailable)
        } actions: {
            // La letra va en el texto: a la de un botón del sistema no le llega la de fuera.
            Button { video.actions.retry() } label: { Text(verbatim: L10n.retry.text).prestoFont(.body) }.keyboardShortcut(.defaultAction)
            Button { video.openInMusic(with: openURL) } label: { Text(verbatim: L10n.openInMusic.text).prestoFont(.body) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
    }
}
