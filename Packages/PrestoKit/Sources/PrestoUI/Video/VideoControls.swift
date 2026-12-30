import SwiftUI

/// Cuándo se esconden los controles.
enum VideoControlsPolicy {
    /// Tiempo sin mover el ratón ni tocar el teclado.
    static let delay = Duration.seconds(3)

    /// Con VoiceOver o Control por botón no se esconden nunca: quien los usa no mueve el ratón.
    static func canHide(phase: VideoPhase, isAssisted: Bool, isUsingControls: Bool) -> Bool {
        phase == .playing && !isAssisted && !isUsingControls
    }
}

/// Controles sobre el vídeo: línea de tiempo arriba, botones debajo.
struct VideoControls: View {
    let video: VideoPlayerModel
    @Binding var isScrubbing: Bool
    @AppStorage(VideoScene.staysOnTopKey) private var staysOnTop = false
    @TextScaled private var playWidth = 32
    @TextScaled private var maximumWidth = 560

    var body: some View {
        VStack(spacing: 6) {
            VideoTimeline(video: video, isScrubbing: $isScrubbing)
            HStack(spacing: 14) {
                VideoVolume(video: video)
                    .frame(maxWidth: .infinity, alignment: .leading)
                button(.videoBack, "10.arrow.trianglehead.counterclockwise") { video.skip(-VideoPlayerModel.skipSeconds) }
                    .disabled(!video.canSeek)
                button(video.phase.isRunning ? .pause : .play, video.phase.isRunning ? "pause.fill" : "play.fill") { video.togglePlayPause() }
                    .prestoFont(.title)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(minWidth: playWidth)
                button(.videoForward, "10.arrow.trianglehead.clockwise") { video.skip(VideoPlayerModel.skipSeconds) }
                    .disabled(!video.canSeek)
                HStack(spacing: 14) {
                    Toggle(isOn: $staysOnTop) {
                        Label(L10n.videoStaysOnTop.text, systemImage: staysOnTop ? "pin.fill" : "pin")
                    }
                    .toggleStyle(.button)
                    .help(L10n.videoStaysOnTop.text)
                    button(video.isFullScreen ? .videoExitFullScreen : .videoFullScreen, video.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") { video.toggleFullScreen() }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .prestoFont(.title3)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: maximumWidth)
        .floatingGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func button(_ label: L10n, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(label.text, systemImage: symbol) }.help(label.text)
    }
}

/// Línea de tiempo. Es lo único que se repinta mientras avanza: una vez por segundo.
private struct VideoTimeline: View {
    let video: VideoPlayerModel
    @Binding var isScrubbing: Bool
    /// Parte del vídeo bajo el ratón mientras se arrastra. El salto se pide al soltar.
    @State private var dragged: Double?

    var body: some View {
        let clock = video.clock
        TimelineView(PlaybackSchedule(clock: clock, step: 1, isVisible: video.isWindowVisible && dragged == nil)) { context in
            let _ = BodyCount.add("VideoTimeline")
            let now = max(context.date, clock.date)
            let labels = clock.labels(at: now, fraction: dragged)
            HStack(spacing: 10) {
                Text(verbatim: labels?.elapsed ?? "0:00").accessibilityHidden(true)
                Slider(value: Binding { dragged ?? clock.progress(at: now) } set: { value in
                    if isScrubbing { dragged = value } else { video.seek(toFraction: value) }
                }, in: 0...1) { editing in
                    isScrubbing = editing
                    if !editing, let target = dragged {
                        dragged = nil
                        video.seek(toFraction: target)
                    }
                }
                .controlSize(.small)
                .labelsHidden()
                .disabled(!video.canSeek)
                .accessibilityLabel(L10n.playbackPosition.text)
                .accessibilityValue(labels?.elapsed ?? "")
                .accessibilityAdjustableAction { video.skip($0 == .increment ? VideoPlayerModel.skipSeconds : -VideoPlayerModel.skipSeconds) }
                Text(verbatim: labels?.remaining ?? "").accessibilityHidden(true)
            }
            .prestoFont(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}

private struct VideoVolume: View {
    let video: VideoPlayerModel
    @TextScaled private var symbolWidth = 22

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: VolumeControl.symbol(for: video.volume))
                .contentTransition(.symbolEffect(.replace))
                .frame(minWidth: symbolWidth, alignment: .leading)
                .accessibilityHidden(true)
            Slider(value: Binding { video.volume } set: { video.setVolume($0) }, in: 0...1)
                .controlSize(.mini)
                .labelsHidden()
                .frame(maxWidth: 80)
                .accessibilityLabel(L10n.volume.text)
        }
    }
}

/// El menú «Controles» cuando la ventana activa es la del vídeo.
struct VideoMenu: View {
    let video: VideoPlayerModel
    @Environment(\.openURL) private var openURL
    @AppStorage(VideoScene.staysOnTopKey) private var staysOnTop = false

    var body: some View {
        Button((video.phase.isRunning ? L10n.pause : .play).text) { video.togglePlayPause() }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(!video.canControl)
        Button(L10n.videoForward.text) { video.skip(VideoPlayerModel.skipSeconds) }
            .keyboardShortcut(.rightArrow, modifiers: .command)
            .disabled(!video.canSeek)
        Button(L10n.videoBack.text) { video.skip(-VideoPlayerModel.skipSeconds) }
            .keyboardShortcut(.leftArrow, modifiers: .command)
            .disabled(!video.canSeek)
        Divider()
        Button(L10n.volumeUp.text) { video.changeVolume(steps: 1) }.keyboardShortcut(.upArrow, modifiers: .command)
        Button(L10n.volumeDown.text) { video.changeVolume(steps: -1) }.keyboardShortcut(.downArrow, modifiers: .command)
        Divider()
        Toggle(L10n.videoStaysOnTop.text, isOn: $staysOnTop)
        Button(L10n.openInMusic.text) { video.openInMusic(with: openURL) }.disabled(video.item == nil)
    }
}
