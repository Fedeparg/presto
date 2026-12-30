import SwiftUI

/// Coloca la cápsula flotante sobre la página cuando hay algo cargado.
struct PlayerBarOverlay: View {
    let player: PlayerBarModel

    var body: some View {
        if let nowPlaying = player.nowPlaying {
            PlayerBarView(nowPlaying: nowPlaying, actions: player.actions)
                .frame(maxWidth: 700)
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
        }
    }
}

/// Cápsula del reproductor: transporte a la izquierda, canción en el centro, paneles a la derecha.
struct PlayerBarView: View {
    let nowPlaying: NowPlaying
    let actions: PlayerBarActions

    static let height: CGFloat = 52

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                button(.shuffle, "shuffle", size: 12, isOn: nowPlaying.isShuffled, isDimmed: true, action: actions.toggleShuffle)
                button(.previous, "backward.fill", size: 16, action: actions.previous)
                button(nowPlaying.isPlaying ? .pause : .play, nowPlaying.isPlaying ? "pause.fill" : "play.fill", size: 20, action: actions.togglePlayPause)
                button(.next, "forward.fill", size: 16, action: actions.next)
                button(.repeatMode, nowPlaying.repeatMode == .one ? "repeat.1" : "repeat", size: 12, isOn: nowPlaying.repeatMode != .off, isDimmed: true, action: actions.cycleRepeat)
            }
            song.padding(.leading, 12)
            HStack(spacing: 6) {
                button(.lyrics, "quote.bubble", size: 15, action: actions.showLyrics)
                button(.queue, "list.bullet", size: 15, action: actions.showQueue)
                button(.output, "airplay.audio", size: 15, action: actions.showOutput)
                button(.volume, "speaker.wave.2.fill", size: 14, action: actions.showVolume)
            }
            .padding(.leading, 12)
        }
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .floatingGlass(.capsule)
        .accessibilityElement(children: .contain)
    }

    private var song: some View {
        HStack(spacing: 8) {
            ArtworkView(nowPlaying.artwork, side: 34, cornerRadius: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: nowPlaying.title).font(.system(size: 12, weight: .semibold))
                Text(verbatim: [nowPlaying.artist, nowPlaying.album].compactMap(\.self).joined(separator: " — ")).font(.system(size: 12))
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            button(.more, "ellipsis", size: 14, action: actions.showMore)
        }
        .padding(.bottom, 2)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottom) { PlaybackLine(nowPlaying: nowPlaying, seek: actions.seek) }
    }

    private func button(_ label: L10n, _ symbol: String, size: CGFloat, isOn: Bool = false, isDimmed: Bool = false, action: PlayerBarActions.Action?) -> some View {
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
    }
}

/// Línea de progreso bajo el título. Se puede pulsar o arrastrar para saltar.
private struct PlaybackLine: View {
    let nowPlaying: NowPlaying
    let seek: (@MainActor (Double) -> Void)?

    @State private var dragged: Double?
    @State private var isHovering = false

    var body: some View {
        // Dos refrescos por segundo bastan: la línea avanza menos de un píxel en cada uno.
        TimelineView(.animation(minimumInterval: 0.5, paused: !nowPlaying.isPlaying || nowPlaying.duration == nil)) { context in
            let progress = dragged ?? nowPlaying.progress(at: nowPlaying.isPlaying ? context.date : nowPlaying.positionDate)
            GeometryReader { proxy in
                let thickness: CGFloat = isHovering && seek != nil ? 5 : 2.5
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.2))
                    Capsule().fill(.primary.opacity(0.85)).frame(width: proxy.size.width * progress)
                }
                .frame(height: thickness)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .contentShape(Rectangle())
                .gesture(drag(width: proxy.size.width), isEnabled: seek != nil && nowPlaying.duration != nil)
            }
            .accessibilityElement()
            .accessibilityLabel(L10n.playbackPosition.text)
            .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
        }
        .frame(height: 10)
        .padding(.bottom, 4)
        .onHover { isHovering = $0 }
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { dragged = min(max($0.location.x / max(width, 1), 0), 1) }
            .onEnded { _ in
                if let dragged { seek?(dragged) }
                dragged = nil
            }
    }
}
