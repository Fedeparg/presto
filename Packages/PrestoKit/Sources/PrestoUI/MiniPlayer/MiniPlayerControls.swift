import SwiftUI

typealias MiniPlayerFocus = FocusState<MiniPlayerControl?>.Binding

/// Título y artista de lo que suena, o que no suena nada.
struct MiniPlayerText: View {
    let now: NowPlaying?
    let alignment: HorizontalAlignment
    /// Ampliado, guarda siempre el hueco de un título de dos líneas: la ventana no cambia con cada canción.
    var reservesHeight = false

    @Environment(\.textScale) private var textScale
    @TextScaled private var fullHeight = 48
    @State private var isWaitLong = false

    private var isLoading: Bool { now?.isLoading == true && now?.isPlaying == true }
    private var isWaiting: Bool { isLoading && isWaitLong }

    var body: some View {
        let _ = BodyCount.add("MiniPlayerText")
        VStack(alignment: alignment, spacing: 0) {
            HStack(spacing: 6) {
                Text(verbatim: now?.title ?? L10n.notPlaying.text)
                    .prestoFont(.headline)
                    .foregroundStyle(now == nil ? .secondary : .primary)
                    .lineLimit(textScale > 1 ? 2 : 1)
                    .multilineTextAlignment(alignment == .center ? .center : .leading)
                if isWaiting, alignment != .center { LoadingSign() }
            }
            .overlay(alignment: .trailing) {
                // Centrado, el título se apartaría para hacerle sitio: la señal va por fuera. Cabe en el margen aunque el
                // título ocupe todo el ancho.
                if isWaiting, alignment == .center { LoadingSign().alignmentGuide(.trailing) { $0[.leading] - 3 } }
            }
            Text(verbatim: now.map { $0.isLive ? Self.joined([$0.artist, L10n.live.text]) : $0.artist } ?? " ")
                .prestoFont(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: reservesHeight && textScale > 1 ? fullHeight : nil, alignment: Alignment(horizontal: alignment, vertical: .center))
        .help(now.map { Self.joined([$0.title, $0.artist]) } ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(Self.spoken(now))
        // Que es en directo ya va en el nombre.
        .accessibilityValue(now.map { PlayerSpeech.status(isPlaying: $0.isPlaying, isLoading: $0.isLoading, isLive: false) } ?? "")
        .noticesLongWait(isLoading, isLong: $isWaitLong)
    }

    private static func joined(_ parts: [String?]) -> String {
        parts.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " — ")
    }

    /// Lo que dice VoiceOver: también el álbum, que no cabe en pantalla.
    static func spoken(_ now: NowPlaying?) -> String {
        guard let now else { return L10n.notPlaying.text }
        return [now.title, now.artist, now.album, now.isLive ? L10n.live.text : nil].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Botón con un símbolo. Encendido lleva un fondo además del color.
struct MiniPlayerButton: View {
    let label: L10n
    let symbol: String
    var font: Font = .body
    var isOn = false
    /// Lo que VoiceOver dice de cómo está.
    var value = ""
    let control: MiniPlayerControl
    let focus: MiniPlayerFocus
    let action: PlayerBarActions.Action?

    var body: some View {
        Button { action?() } label: { MiniPlayerSymbol(name: symbol, font: font, isOn: isOn) }
            .buttonStyle(.plain)
            .disabled(action == nil)
            .focused(focus, equals: control)
            .help(label.text)
            .accessibilityLabel(label.text)
            .accessibilityValue(value)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct MiniPlayerSymbol: View {
    let name: String
    let font: Font
    var isOn = false

    @TextScaled private var side = 26
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Image(systemName: name)
            .prestoFont(font)
            .symbolReplaceTransition()
            .foregroundStyle(isOn ? AnyShapeStyle(.tint) : isEnabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            .frame(width: side, height: side)
            .background { if isOn { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.18)) } }
            .contentShape(.rect)
    }
}

/// Anterior, reproducir y siguiente. Con `order`, a los lados van aleatorio y repetir, como en la cápsula.
struct MiniPlayerTransport: View {
    /// El orden de la cola de lo que suena.
    struct Order: Equatable {
        var isShuffled = false
        var repeatMode = NowPlaying.RepeatDisplay.off
    }

    let player: PlayerBarModel
    let isPlaying: Bool
    var order: Order?
    let focus: MiniPlayerFocus

    @TextScaled private var spacing = 12

    var body: some View {
        let _ = BodyCount.add("MiniPlayerTransport")
        HStack(spacing: spacing) {
            if let order {
                MiniPlayerButton(
                    label: .shuffle, symbol: "shuffle", font: .callout, isOn: order.isShuffled, value: PlayerSpeech.toggle(order.isShuffled),
                    control: .shuffle, focus: focus, action: player.canToggleShuffle ? player.toggleShuffle : nil
                )
                Spacer(minLength: 0)
            }
            MiniPlayerButton(label: .previous, symbol: "backward.fill", font: .title3, control: .previous, focus: focus, action: player.canGoPrevious ? player.previous : nil)
            MiniPlayerButton(label: isPlaying ? .pause : .play, symbol: isPlaying ? "pause.fill" : "play.fill", font: .title, control: .playPause, focus: focus, action: player.canTogglePlayPause ? player.togglePlayPause : nil)
            MiniPlayerButton(label: .next, symbol: "forward.fill", font: .title3, control: .next, focus: focus, action: player.canGoNext ? player.next : nil)
            if let order {
                Spacer(minLength: 0)
                MiniPlayerButton(
                    label: .repeatMode, symbol: order.repeatMode == .one ? "repeat.1" : "repeat", font: .callout, isOn: order.repeatMode != .off,
                    value: PlayerSpeech.repeatMode(order.repeatMode), control: .repeatMode, focus: focus, action: player.canCycleRepeat ? player.cycleRepeat : nil
                )
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Por dónde va la canción. Es lo único que se repinta mientras suena, una vez por segundo.
/// El salto se envía al soltar.
///
/// No recibe el modelo de la ventana: SwiftUI retiene los cierres del deslizador después de cerrarla.
struct MiniPlayerProgress: View {
    let player: PlayerBarModel
    let isVisible: Bool
    let clock: PlaybackClock
    let showsTimes: Bool
    let focus: MiniPlayerFocus

    @State private var scrub = PlaybackScrub()
    @State private var isHovering = false

    var body: some View {
        let canSeek = player.actions.seek != nil && clock.duration != nil
        let dragged = scrub.dragged(in: player.nowPlaying?.id)
        // Como en la cápsula: el tirador solo sale cuando se va a usar.
        let isInUse = canSeek && (isHovering || focus.wrappedValue == .progress || dragged != nil)
        TimelineView(PlaybackSchedule(clock: clock, step: 1, isVisible: isVisible && dragged == nil)) { context in
            let _ = BodyCount.add("MiniPlayerProgress")
            // Con el reloj parado la última fecha puede ser antigua.
            let date = max(context.date, clock.date)
            let labels = clock.labels(at: date, fraction: dragged)
            VStack(spacing: 0) {
                Slider(value: Binding { dragged ?? clock.progress(at: date) } set: { seek(to: scrub.change(to: $0, in: player.nowPlaying?.id)) }) {
                    seek(to: scrub.editingChanged($0, in: player.nowPlaying?.id))
                }
                .controlSize(.mini)
                .labelsHidden()
                .thinLineWhenIdle(progress: dragged ?? clock.progress(at: date), isInUse: isInUse)
                .modifier(HoverReader(isHovering: $isHovering))
                .focused(focus, equals: .progress)
                .accessibilityLabel(L10n.playbackPosition.text)
                .playbackPositionAccessibility(clock: clock, at: date, dragged: dragged, step: player.step)
                if showsTimes {
                    HStack {
                        Text(verbatim: labels?.elapsed ?? " ")
                        Spacer()
                        Text(verbatim: labels?.remaining ?? " ")
                    }
                    .prestoFont(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                }
            }
        }
        .disabled(!canSeek)
    }

    private func seek(to fraction: Double?) {
        if let fraction { player.seek(to: fraction) }
    }
}

/// El altavoz abre a su lado el deslizador, como en la ventana principal.
struct MiniPlayerVolume: View {
    let model: MiniPlayerModel
    let focus: MiniPlayerFocus

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let player = model.player
        if let volume = player.volume {
            let _ = BodyCount.add("MiniPlayerVolume")
            HStack(spacing: 2) {
                if model.isVolumeExpanded {
                    Slider(value: Binding { player.volume ?? volume } set: { player.setVolume($0) }, in: 0...1)
                        .controlSize(.mini)
                        .labelsHidden()
                        .frame(width: 64)
                        .accessibilityLabel(L10n.volume.text)
                }
                MiniPlayerButton(label: .volume, symbol: VolumeControl.symbol(for: volume), isOn: model.isVolumeExpanded, control: .volume, focus: focus) {
                    withAnimation(reduceMotion ? nil : Motion.appear) { model.isVolumeExpanded.toggle() }
                }
                .accessibilityValue(PlayerSpeech.volume(volume))
            }
        }
    }
}

struct MiniPlayerPanelButton: View {
    let model: MiniPlayerModel
    let panel: MiniPlayerPanel
    let focus: MiniPlayerFocus

    private var toggle: PlayerBarActions.Action? {
        guard model.canToggle(panel) else { return nil }
        return { model.toggle(panel) }
    }

    var body: some View {
        let isOn = model.panel == panel
        MiniPlayerButton(
            label: panel.title, symbol: panel == .queue ? "list.bullet" : isOn ? "quote.bubble.fill" : "quote.bubble", isOn: isOn,
            control: panel == .queue ? .queue : .lyrics, focus: focus, action: toggle
        )
    }
}

/// El botón Más: lo que no cabe en el tamaño pequeño y la propia ventana.
struct MiniPlayerMore: View {
    let model: MiniPlayerModel
    let layout: MiniPlayerLayout
    let focus: MiniPlayerFocus

    @AppStorage(MiniPlayerSettings.hidesArtworkKey) private var hidesArtwork = false
    @AppStorage(MiniPlayerSettings.staysOnTopKey) private var staysOnTop = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        let _ = BodyCount.add("MiniPlayerMore")
        let player = model.player
        let extra = MiniPlayerContents(layout: layout, player: player).menuControls
        Menu {
            if let root = model.songs(), let now = player.nowPlaying, let row = SongMenuItems.row(now, isExplicit: player.queue.current?.isExplicit == true) {
                LibraryMenuItems(target: .track(row, route: .home), root: root, isInPlace: true)
                Divider()
            }
            Button((hidesArtwork ? L10n.showLargeArtwork : .hideLargeArtwork).text) { hidesArtwork.toggle() }
            Divider()
            if !extra.isEmpty {
                ForEach([MiniPlayerPanel.lyrics, .queue], id: \.self) { panel in
                    Toggle(panel.title.text, isOn: Binding { model.panel == panel } set: { _ in model.toggle(panel) })
                        .disabled(!model.canToggle(panel))
                }
                if extra.contains(.volume) {
                    Button(L10n.volumeUp.text) { player.changeVolume(steps: 1) }
                    Button(L10n.volumeDown.text) { player.changeVolume(steps: -1) }
                }
                Divider()
            }
            // Con la ilustración grande son botones.
            if extra.contains(.shuffle) {
                PlaybackOrderMenu(player: player)
                Divider()
            }
            Toggle(L10n.miniPlayerOnTop.text, isOn: $staysOnTop)
            Button(L10n.switchFromMiniPlayer.text) { MiniPlayerCommand.swap.perform(isOpen: true, open: openWindow, dismiss: dismissWindow) }
        } label: {
            MiniPlayerSymbol(name: "ellipsis", font: .body)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .focused(focus, equals: .more)
        .help(L10n.more.text)
        .accessibilityLabel(L10n.more.text)
    }
}

/// Las órdenes de los controles como acciones de la ilustración, para VoiceOver, Control por voz y
/// Acceso total por teclado mientras no se ven.
struct MiniPlayerActions: View {
    let model: MiniPlayerModel

    var body: some View {
        let player = model.player
        if player.canTogglePlayPause { Button((player.summary.isPlaying ? L10n.pause : .play).text) { player.togglePlayPause() } }
        if player.canGoNext { Button(L10n.next.text) { player.next() } }
        if player.canGoPrevious { Button(L10n.previous.text) { player.previous() } }
        ForEach(MiniPlayerPanel.allCases, id: \.self) { panel in
            if model.canToggle(panel) { Button(panel.title.text) { model.toggle(panel) } }
        }
    }
}
