import SwiftUI

/// Coloca la cápsula flotante sobre la página. Está siempre, suene algo o no, como en Música.
struct PlayerBarOverlay: View {
    let player: PlayerBarModel
    let root: RootModel
    /// Ancho de la zona de contenido, incluido lo que tape el panel de la cola.
    let width: CGFloat

    static let maximumWidth: CGFloat = 700
    /// Por debajo de este ancho la cápsula no cabe junto al panel y pasa por encima de él.
    static let minimumWidth: CGFloat = 480
    static let bottomMargin: CGFloat = 20

    var body: some View {
        PlayerBarView(player: player, root: root)
            .frame(maxWidth: Self.maximumWidth)
            .padding(.horizontal, 24)
            .padding(.bottom, Self.bottomMargin)
            .padding(.trailing, Self.trailingInset(width: width, isQueueVisible: root.isQueueVisible || root.isLyricsVisible))
    }

    /// Con el panel abierto la cápsula se centra en lo que queda de página.
    static func trailingInset(width: CGFloat, isQueueVisible: Bool) -> CGFloat {
        isQueueVisible && width - QueuePanel.width >= minimumWidth ? QueuePanel.width : 0
    }
}

/// Cápsula del reproductor: transporte a la izquierda, canción en el centro, paneles a la derecha.
///
/// Cada parte recibe solo los valores que pinta: al pausar o saltar, las demás no se tocan.
///
/// Sin nada cargado son las mismas vistas con los valores vacíos, no otra disposición: así la
/// primera canción solo rellena los huecos y no mueve nada.
struct PlayerBarView: View {
    let player: PlayerBarModel
    let root: RootModel

    static let height: CGFloat = 52

    var body: some View {
        let _ = BodyCount.add("PlayerBarView")
        let now = player.nowPlaying
        HStack(spacing: 12) {
            TransportControls(player: player, isPlaying: now?.isPlaying == true, isLive: now?.isLive == true, isShuffled: now?.isShuffled == true, repeatMode: now?.repeatMode ?? .off)
            PlayingSong(player: player, root: root, song: now.map(PlayingSong.Song.init))
            PanelControls(player: player, root: root, canOpenLyrics: now != nil && player.actions.showLyrics != nil, canOpenQueue: now != nil || player.summary.hasQueue)
        }
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .floatingGlass(.capsule)
        .accessibilityElement(children: .contain)
    }
}

/// Botón de la cápsula. Sin acción sale desactivado.
struct PlayerButton: View {
    let label: L10n
    let symbol: String
    let size: CGFloat
    var isOn = false
    var isDimmed = false
    let action: PlayerBarActions.Action?

    var body: some View {
        Button { action?() } label: {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(isOn ? AnyShapeStyle(Color.accentColor) : isDimmed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .frame(width: 30, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .help(label.text)
        .accessibilityLabel(label.text)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct TransportControls: View {
    let player: PlayerBarModel
    let isPlaying: Bool
    let isLive: Bool
    let isShuffled: Bool
    let repeatMode: NowPlaying.RepeatMode
    /// Repartidos a lo ancho, como en la pantalla completa.
    var spread = false

    var body: some View {
        let _ = BodyCount.add("TransportControls")
        HStack(spacing: spread ? 36 : 4) {
            PlayerButton(label: .shuffle, symbol: "shuffle", size: 12, isOn: isShuffled, isDimmed: true, action: player.canToggleShuffle ? player.toggleShuffle : nil)
            PlayerButton(label: .previous, symbol: "backward.fill", size: 16, action: player.canGoPrevious ? player.previous : nil)
            PlayerButton(label: isPlaying ? .pause : .play, symbol: isPlaying ? "pause.fill" : "play.fill", size: 20, action: player.canTogglePlayPause ? player.togglePlayPause : nil)
            PlayerButton(label: .next, symbol: "forward.fill", size: 16, action: player.canGoNext ? player.next : nil)
            PlayerButton(label: .repeatMode, symbol: repeatMode == .one ? "repeat.1" : "repeat", size: 12, isOn: repeatMode != .off, isDimmed: true, action: player.canCycleRepeat ? player.cycleRepeat : nil)
        }
    }
}

private struct PanelControls: View {
    let player: PlayerBarModel
    let root: RootModel
    let canOpenLyrics: Bool
    let canOpenQueue: Bool

    var body: some View {
        let _ = BodyCount.add("PanelControls")
        // Lo que ya está abierto siempre se puede cerrar, aunque la música se haya acabado.
        HStack(spacing: 6) {
            PlayerButton(label: .lyrics, symbol: "quote.bubble", size: 15, isOn: root.isLyricsVisible, action: canOpenLyrics || root.isLyricsVisible ? root.toggleLyrics : nil)
            PlayerButton(label: .queue, symbol: "list.bullet", size: 15, isOn: root.isQueueVisible, action: canOpenQueue || root.isQueueVisible ? root.toggleQueue : nil)
            PlayerButton(label: .output, symbol: "airplay.audio", size: 15, action: player.actions.showOutput)
            VolumeControl(player: player, root: root)
        }
    }
}

/// Carátula, títulos y línea de progreso. Con el ratón sobre la línea, o al arrastrarla,
/// los tiempos ocupan el sitio del artista.
private struct PlayingSong: View {
    let player: PlayerBarModel
    let root: RootModel
    /// `nil` si no hay nada cargado: hueco de la carátula y nada más.
    let song: Song?

    /// Lo que se pinta de la canción.
    struct Song: Equatable {
        let title: String
        let subtitle: String
        let artwork: ArtworkSpec?
        let isLoading: Bool
        let isLive: Bool
        let clock: PlaybackClock

        init(_ now: NowPlaying) {
            title = now.title
            subtitle = [now.artist, now.album].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " — ")
            artwork = now.artwork
            isLoading = now.isLoading && now.isPlaying
            isLive = now.isLive
            clock = now.clock
        }
    }

    /// Parte de la canción bajo el ratón mientras se arrastra.
    @State private var dragged: Double?
    @State private var isHoveringLine = false

    var body: some View {
        let _ = BodyCount.add("PlayingSong")
        HStack(spacing: 8) {
            ArtworkView(song?.artwork, side: 34, cornerRadius: 4)
                .overlay { if song?.isLoading == true { LoadingVeil() } }
                .onTapGesture { if song != nil, player.actions.showLyrics != nil { root.toggleLyricsFullScreen() } }
            VStack(alignment: .leading, spacing: 1) {
                if let song {
                    Text(verbatim: song.title).font(.system(size: 12, weight: .semibold))
                    if song.clock.duration != nil, dragged != nil || isHoveringLine {
                        PlaybackTimes(clock: song.clock, dragged: dragged, isVisible: root.isWindowVisible)
                    } else {
                        Text(verbatim: song.subtitle).font(.system(size: 12))
                    }
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if song?.isLive == true { LiveBadge() }
            PlayerButton(label: .more, symbol: "ellipsis", size: 14, action: song == nil ? nil : player.actions.showMore)
        }
        .padding(.bottom, 2)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if let song, !song.isLive {
                let clock = song.clock
                let canSeek = player.actions.seek != nil && clock.duration != nil
                PlaybackLine(clock: clock, dragged: dragged, isThick: canSeek && (isHoveringLine || dragged != nil), isVisible: root.isWindowVisible && !root.isLyricsFullScreen)
                    .overlay { if canSeek { scrubber } }
                    .onHover { isHoveringLine = $0 }
                    .accessibilityElement()
                    .accessibilityLabel(L10n.playbackPosition.text)
                    .accessibilityValue(clock.labels(at: .now)?.elapsed ?? "")
                    .accessibilityAdjustableAction { direction in
                        guard canSeek else { return }
                        player.seek(to: clock.progress(at: .now) + (direction == .increment ? 0.05 : -0.05))
                    }
            }
        }
    }

    /// Zona que se pulsa o se arrastra. El salto se envía al soltar.
    private var scrubber: some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { dragged = min(max($0.location.x / max(proxy.size.width, 1), 0), 1) }
                        .onEnded { _ in
                            if let dragged { player.seek(to: dragged) }
                            dragged = nil
                        }
                )
        }
    }
}

/// Se ha pedido reproducir y aún no suena. El velo oscuro sale en el mismo fotograma; el
/// indicador que gira, solo si la espera se nota, para que no parpadee en cada canción.
private struct LoadingVeil: View {
    @State private var isSlow = false

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(.black.opacity(0.45))
            .overlay {
                if isSlow { ProgressView().controlSize(.small).environment(\.colorScheme, .dark) }
            }
            .task {
                try? await Task.sleep(for: .milliseconds(250))
                if !Task.isCancelled { isSlow = true }
            }
            .accessibilityLabel(L10n.loading.text)
    }
}

private struct LiveBadge: View {
    var body: some View {
        Text(verbatim: L10n.live.text)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .overlay { Capsule().strokeBorder(.secondary, lineWidth: 1) }
            .fixedSize()
    }
}

/// Tiempo transcurrido y restante. Se repinta una vez por segundo.
struct PlaybackTimes: View {
    let clock: PlaybackClock
    let dragged: Double?
    let isVisible: Bool

    var body: some View {
        TimelineView(PlaybackSchedule(clock: clock, step: 1, isVisible: isVisible && dragged == nil)) { context in
            // Al parar el reloj la última fecha puede ser antigua: con él parado da igual cuál sea.
            if let labels = clock.labels(at: max(context.date, clock.date), fraction: dragged) {
                HStack {
                    Text(verbatim: labels.elapsed)
                    Spacer()
                    Text(verbatim: labels.remaining)
                }
            }
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}

/// Línea de progreso. Es lo único de la barra que se repinta mientras suena, dos veces por
/// segundo: en cada una avanza menos de dos píxeles.
struct PlaybackLine: View {
    let clock: PlaybackClock
    let dragged: Double?
    let isThick: Bool
    let isVisible: Bool

    var body: some View {
        TimelineView(PlaybackSchedule(clock: clock, step: 0.5, isVisible: isVisible && dragged == nil)) { context in
            let _ = BodyCount.add("PlaybackLine")
            // Escalar en vez de cambiar el ancho evita recalcular la disposición.
            Rectangle().fill(.primary.opacity(0.85))
                .scaleEffect(x: dragged ?? clock.progress(at: max(context.date, clock.date)), anchor: .leading)
        }
        .background(.primary.opacity(0.2))
        .clipShape(.capsule)
        .frame(height: isThick ? 5 : 2.5)
        .frame(height: 12, alignment: .bottom)
        .padding(.bottom, 4)
        .contentShape(Rectangle())
    }
}
