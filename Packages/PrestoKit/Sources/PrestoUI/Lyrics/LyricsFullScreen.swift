import SwiftUI

/// La letra a pantalla completa, por encima de toda la ventana: carátula y controles a la izquierda; letra o
/// cola a la derecha; y en las esquinas, como en Música, cerrar y minirreproductor, volumen, y el cambio entre
/// letra y cola. Cerrada no existe.
struct LyricsFullScreen: View {
    let player: PlayerBarModel
    let root: RootModel
    /// La que sabe qué se puede hacer con la canción. Solo es otra en la ventana propia de «Ahora suena».
    var songs: RootModel?
    /// En su ventana no tapa a ninguna: la cierran sus botones, y el volumen lo pone ella.
    var isInWindow = false

    @Environment(\.textScale) private var textScale
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    /// Al abrirla, VoiceOver empieza por la canción.
    @AccessibilityFocusState private var isSongSpoken: Bool

    var body: some View {
        let _ = BodyCount.add("LyricsFullScreen")
        GeometryReader { proxy in
            let side = Self.artworkSide(in: proxy.size, textScale: textScale)
            HStack(spacing: 0) {
                NowPlayingColumn(player: player, root: root, songs: isInWindow ? songs : root, isInWindow: isInWindow, side: side, isSongSpoken: $isSongSpoken)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                ZStack {
                    switch root.fullScreenPanel {
                    case .lyrics:
                        AfterFirstFrame { LyricsContent(player: player, root: root, style: .fullScreen) }.transition(Motion.fade)
                    case .queue:
                        // Con el ancho entero, la hora de cada canción quedaría lejos de su título.
                        QueuePanel(player: player, isVisible: true)
                            .frame(maxWidth: 460 * textScale)
                            .transition(Motion.fade)
                    }
                }
                .frame(width: (proxy.size.width * 0.52).rounded())
                .padding(.trailing, 24)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 8) {
                if root.fullScreenPanel == .lyrics { LyricsExtrasButton(player: player, isFullScreen: true) }
                PanelSwitch(root: root)
            }
            .padding(12)
        }
        // Arriba, en la propia barra de título: lo que hay debajo de ella no recibe los clics.
        .background {
            if !isInWindow, !root.nowPlaying.isMoving { TitlebarControls { windowControls } trailing: { FullScreenVolume(player: player) } }
        }
        // Mientras sube o baja van en ella, en el mismo sitio: en la barra de título, que no se mueve, saldrían sueltos.
        .overlay {
            if root.nowPlaying.isMoving {
                HStack(spacing: 0) {
                    windowControls.padding(.leading, root.isWindowFullScreen ? 0 : TitlebarHolder.leadingInset)
                    Spacer(minLength: 0)
                    FullScreenVolume(player: player)
                }
                .frame(height: TitlebarHolder.height)
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
        }
        .background { ArtworkBackdrop(artwork: player.nowPlaying?.artwork) }
        .environment(\.colorScheme, .dark)
        // La barra queda debajo, y los controles van a la izquierda: nada tapa el final de la letra.
        .environment(\.hasPlayerBar, false)
        // Lo que hay debajo no recibe ni clics ni rueda.
        .contentShape(Rectangle())
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .modifier(OverTheWindow(root: isInWindow ? nil : root))
        .focusSection()
        .onAppear { AfterCommit.run { isSongSpoken = true } }
    }

    private var windowControls: WindowControls {
        WindowControls(root: root) { root.toggleLyricsFullScreen() } swap: {
            // Esta ventana está abierta, así que la otra no la sustituye: aunque ya se vea, se pasa a ella.
            MiniPlayerCommand.swap.perform(isOpen: false, open: openWindow, dismiss: dismissWindow)
        }
    }

    /// Tamaño y separación de los botones para que no se salgan del ancho de la carátula. Primero se juntan;
    /// si ni así caben ampliados, se quedan en su tamaño normal.
    static func transport(width: CGFloat) -> (scale: CGFloat, spacing: CGFloat) {
        let buttons = TransportControls.buttonsWidth
        let scale: CGFloat = width >= 1.15 * (buttons + 4 * 4) ? 1.15 : 1
        return (scale, min(36, max(0, (width / scale - buttons) / 4)))
    }

    /// Algo menos de un tercio del ancho, como en Música: quien manda aquí es la letra. Y deja sitio debajo para
    /// el título, el progreso y los botones.
    static func artworkSide(in size: CGSize, textScale: CGFloat = 1) -> CGFloat {
        let side = min(size.width * 0.29, size.height - 260 - 110 * (textScale - 1), 420)
        // De 20 en 20, para no pedir una imagen nueva por cada paso al cambiar de tamaño.
        return max(160, (side / 20).rounded(.down) * 20)
    }
}

/// Por encima de una ventana: para VoiceOver no hay nada más, y se sale con Escape.
private struct OverTheWindow: ViewModifier {
    let root: RootModel?

    func body(content: Content) -> some View {
        if let root {
            content.accessibilityAddTraits(.isModal).accessibilityAction(.escape) { root.toggleLyricsFullScreen() }
        } else { content }
    }
}

private struct NowPlayingColumn: View {
    let player: PlayerBarModel
    let root: RootModel
    let songs: RootModel?
    let isInWindow: Bool
    let side: CGFloat
    let isSongSpoken: AccessibilityFocusState<Bool>.Binding

    var body: some View {
        let _ = BodyCount.add("NowPlayingColumn")
        let transport = LyricsFullScreen.transport(width: side)
        if let now = player.nowPlaying {
            VStack(spacing: 14) {
                ArtworkView(now.artwork, side: side, cornerRadius: 10)
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                HStack(spacing: 8) {
                    let subtitle = [now.artist, now.album].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " — ")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: now.title).prestoFont(.title3.weight(.semibold))
                        Text(verbatim: subtitle).prestoFont(.title3).foregroundStyle(.secondary)
                    }
                    // Una línea también con el texto ampliado: aquí el alto es para la carátula y los controles.
                    // Lo que no cabe sale al dejar el ratón encima.
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help([now.title, subtitle].filter { !$0.isEmpty }.joined(separator: "\n"))
                    // De una vez y con las mismas palabras que la barra.
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isStaticText)
                    .accessibilityLabel(PlayerSpeech.song(title: now.title, artist: now.artist, album: now.album))
                    .accessibilityValue(PlayerSpeech.status(isPlaying: now.isPlaying, isLoading: now.isLoading, isLive: now.isLive))
                    .accessibilityFocused(isSongSpoken)
                    if let songs, let row = SongMenuItems.row(now, isExplicit: false) {
                        FullScreenStar(row: row, root: songs)
                        SongMenuButton(player: player, root: songs, song: now.id, isInPlace: isInWindow).background { SmallCircle() }
                    }
                }
                if !now.isLive { FullScreenProgress(player: player, isWindowVisible: root.isWindowVisible, clock: now.clock) }
                TransportControls(player: player, isPlaying: now.isPlaying, isLive: now.isLive, isShuffled: now.isShuffled, repeatMode: now.repeatMode, spacing: transport.spacing)
                    .scaleEffect(transport.scale)
            }
            .frame(width: side)
        }
    }
}

/// Línea de progreso con los tiempos debajo. El salto se envía al soltar.
private struct FullScreenProgress: View {
    let player: PlayerBarModel
    /// Y no el estado de la ventana: el deslizador del sistema se queda con sus cierres después de cerrarla, y con él dentro
    /// no se soltaría.
    let isWindowVisible: Bool
    let clock: PlaybackClock

    @State private var scrub = PlaybackScrub()
    @State private var isHovering = false
    /// Con el teclado también hace falta ver dónde está el tirador.
    @FocusState private var isFocused: Bool

    var body: some View {
        // El tamaño lo pone una copia quieta. Con un `TimelineView` dentro, mientras se anima cualquier
        // cosa SwiftUI vuelve a medir la columna en cada fotograma: triplicaba el gasto de la pantalla
        // completa (medido).
        VStack(spacing: Self.spacing) {
            Slider(value: .constant(0)).controlSize(.mini).labelsHidden()
            Text(verbatim: "0:00").prestoFont(PlaybackTimes.font)
        }
        .hidden()
        .overlay { progress }
    }

    private static let spacing: CGFloat = 2

    private var progress: some View {
        let canSeek = player.actions.seek != nil && clock.duration != nil
        let dragged = scrub.dragged(in: player.nowPlaying?.id)
        return VStack(spacing: Self.spacing) {
            TimelineView(PlaybackSchedule(clock: clock, step: 1, isVisible: isWindowVisible && dragged == nil)) { context in
                let date = max(context.date, clock.date)
                Slider(value: Binding { dragged ?? clock.progress(at: date) } set: { seek(to: scrub.change(to: $0, in: player.nowPlaying?.id)) }) {
                    seek(to: scrub.editingChanged($0, in: player.nowPlaying?.id))
                }
                .accessibilityLabel(L10n.playbackPosition.text)
                .playbackPositionAccessibility(clock: clock, at: date, dragged: dragged, step: player.step)
            }
            .controlSize(.mini)
            .tint(.white)
            .labelsHidden()
            .disabled(!canSeek)
            .focused($isFocused)
            // Una barra sin tirador, como en Música y como la de la cápsula, hasta que se va a usar.
            .sliderThumbVisibility(canSeek && (isHovering || isFocused || dragged != nil) ? .visible : .hidden)
            .modifier(HoverReader(isHovering: $isHovering))
            PlaybackTimes(clock: clock, dragged: dragged, isVisible: isWindowVisible)
        }
    }

    private func seek(to fraction: Double?) {
        if let fraction { player.seek(to: fraction) }
    }
}

/// Qué se ve a la derecha a pantalla completa.
enum FullScreenPanel: CaseIterable, Identifiable {
    case lyrics, queue

    var id: Self { self }
    var title: L10n { self == .lyrics ? .lyrics : .queue }
    var symbol: String { self == .lyrics ? "quote.bubble" : "list.bullet" }
    var selectedSymbol: String { self == .lyrics ? "quote.bubble.fill" : "list.bullet" }
}

/// El círculo tenue de los dos botones que van junto al título.
private struct SmallCircle: View {
    static let side: CGFloat = 28

    var body: some View { Circle().fill(.quaternary).frame(width: Self.side, height: Self.side) }
}

/// Marca como favorita la canción que suena.
private struct FullScreenStar: View {
    let row: TrackRow
    let root: RootModel

    var body: some View {
        let source = root.source
        let isFavorite = source.favorites?.isFavorite(track: row.id) == true, canEdit = source.canEditLibrary
        ZStack {
            if source.favorites != nil, canEdit || isFavorite {
                FavoriteStar(isFavorite: isFavorite, canEdit: canEdit) {
                    source.editLibrary(.setFavorite($0), on: SongMenuItems.target(row, in: root))
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isFavorite ? AnyShapeStyle(.yellow) : AnyShapeStyle(.primary))
                .frame(width: SmallCircle.side, height: SmallCircle.side)
                .background { SmallCircle() }
            }
        }
        .onChange(of: row.id, initial: true) { source.loadFavorite(of: row, at: 0, in: .home) }
    }
}

// MARK: - Esquinas

/// Un grupo de controles sobre el mismo cristal que la barra del reproductor.
struct FullScreenGroup<Content: View>: View {
    var margin: CGFloat = 5
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 2) { content }
            .padding(.horizontal, margin)
            .frame(height: 36)
            .floatingGlass(.capsule)
    }
}

/// Cerrar y pasar al minirreproductor.
private struct WindowControls: View {
    let root: RootModel
    let close: @MainActor @Sendable () -> Void
    let swap: @MainActor @Sendable () -> Void

    var body: some View {
        FullScreenGroup {
            button(.closeFullScreen, "xmark", size: 13, action: close)
            button(.switchToMiniPlayer, "pip.enter", size: 14, action: swap)
        }
        // A la derecha de los semáforos. En la pantalla completa del sistema no están.
        .padding(.leading, root.isWindowFullScreen ? 12 : 20)
    }

    private func button(_ label: L10n, _ symbol: String, size: CGFloat, action: @escaping @MainActor @Sendable () -> Void) -> some View {
        PlayerButton(label: label, symbol: symbol, size: size, action: action)
            .background { if root.nowPlaying.stage == .rising { RisingButton(motion: root.nowPlaying, action: action) } }
    }
}

/// El volumen, siempre desplegado: aquí sobra sitio.
struct FullScreenVolume: View {
    let player: PlayerBarModel

    var body: some View {
        let volume = player.canChangeVolume ? player.volume : nil
        if volume != nil || player.actions.showOutput != nil {
            FullScreenGroup {
                if let showOutput = player.actions.showOutput { PlayerButton(label: .output, symbol: "airplay.audio", size: 14, action: showOutput) }
                if let volume {
                    Slider(value: Binding { player.volume ?? volume } set: { player.setVolume($0) }, in: 0...1)
                        .controlSize(.mini)
                        .tint(.white)
                        .labelsHidden()
                        .frame(width: 110)
                        .padding(.leading, 8)
                        .help(L10n.volume.text)
                        .accessibilityLabel(L10n.volume.text)
                        .accessibilityValue(PlayerSpeech.volume(volume))
                    Image(systemName: VolumeControl.symbol(for: volume))
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 26)
                        .accessibilityHidden(true)
                }
            }
            .padding(.trailing, 8)
        }
    }
}

/// Letra o cola.
private struct PanelSwitch: View {
    let root: RootModel

    var body: some View {
        // El selector segmentado del sistema, sobre este fondo, apenas distinguía cuál está puesto.
        FullScreenGroup(margin: 3) {
            ForEach(FullScreenPanel.allCases) { panel in
                let isOn = root.fullScreenPanel == panel
                Button { root.fullScreenPanel = panel } label: {
                    Image(systemName: isOn ? panel.selectedSymbol : panel.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isOn ? .black : .white)
                        .frame(width: 34, height: 30)
                        .background { if isOn { Capsule().fill(.white) } }
                        .contentShape(.capsule)
                        .contentShape(.focusEffect, .capsule)
                }
                .buttonStyle(.plain)
                .help(panel.title.text)
                .accessibilityLabel(panel.title.text)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .animation(Motion.replace, value: root.fullScreenPanel)
    }
}
