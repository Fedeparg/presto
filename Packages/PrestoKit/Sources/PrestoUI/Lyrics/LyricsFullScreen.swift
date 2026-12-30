import SwiftUI

/// La letra a pantalla completa, por encima de toda la ventana: carátula y controles a la
/// izquierda, letra a la derecha. Cerrada no existe.
struct LyricsFullScreen: View {
    let player: PlayerBarModel
    let root: RootModel

    var body: some View {
        let _ = BodyCount.add("LyricsFullScreen")
        GeometryReader { proxy in
            let side = Self.artworkSide(in: proxy.size)
            HStack(spacing: 0) {
                NowPlayingColumn(player: player, root: root, side: side)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                LyricsContent(player: player, root: root, style: .fullScreen)
                    .frame(width: (proxy.size.width * 0.52).rounded())
                    .padding(.trailing, 24)
            }
        }
        .background { ArtworkBackdrop(artwork: player.nowPlaying?.artwork) }
        .environment(\.colorScheme, .dark)
        // Lo que hay debajo no recibe ni clics ni rueda.
        .contentShape(Rectangle())
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    /// Cabe en su mitad y deja sitio debajo para el título, el progreso y los botones.
    static func artworkSide(in size: CGSize) -> CGFloat {
        let side = min(size.width * 0.48 - 96, size.height - 260, 520)
        // De 20 en 20, para no pedir una imagen nueva por cada paso al cambiar de tamaño.
        return max(160, (side / 20).rounded(.down) * 20)
    }
}

/// Fondo con los colores de la carátula: un degradado entre los de sus cuatro cuartos. No usa
/// ningún filtro de desenfoque, que costaría memoria del tamaño de la ventana.
private struct ArtworkBackdrop: View {
    let artwork: ArtworkSpec?

    @State private var colors: [Color] = []

    /// Cuánto de la carátula se deja ver sobre el negro, para que la letra se lea.
    private static let strength = 0.45

    var body: some View {
        ZStack {
            Color.black
            if colors.count == 4 {
                // En diagonal: arriba a la izquierda, arriba a la derecha, abajo a la derecha y
                // abajo a la izquierda. Un degradado de malla costaba 22 MB más.
                LinearGradient(colors: [colors[0], colors[1], colors[3], colors[2]], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .opacity(Self.strength)
            } else if let color = HexColor(artwork?.backgroundHex) {
                color.color.opacity(Self.strength)
            }
        }
        .ignoresSafeArea()
        .task(id: artwork) { await load() }
    }

    private func load() async {
        guard let request = ArtworkRequest(artwork, size: CGSize(width: 16, height: 16), scale: 2),
              let image = try? await request.load(), !Task.isCancelled else {
            colors = []
            return
        }
        colors = Self.quadrants(of: image)
    }

    /// Color medio de cada cuarto, de izquierda a derecha y de arriba abajo.
    static func quadrants(of image: NSImage) -> [Color] {
        var pixels = [UInt8](repeating: 0, count: 2 * 2 * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let context = CGContext(
                      data: buffer.baseAddress, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.interpolationQuality = .medium
            context.draw(source, in: CGRect(x: 0, y: 0, width: 2, height: 2))
            return true
        }
        guard drawn else { return [] }
        return stride(from: 0, to: pixels.count, by: 4).map {
            Color(.sRGB, red: Double(pixels[$0]) / 255, green: Double(pixels[$0 + 1]) / 255, blue: Double(pixels[$0 + 2]) / 255)
        }
    }
}

private struct NowPlayingColumn: View {
    let player: PlayerBarModel
    let root: RootModel
    let side: CGFloat

    var body: some View {
        let _ = BodyCount.add("NowPlayingColumn")
        if let now = player.nowPlaying {
            VStack(spacing: 14) {
                ArtworkView(now.artwork, side: side, cornerRadius: 10)
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: now.title).font(.system(size: 15, weight: .semibold))
                    Text(verbatim: [now.artist, now.album].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " — "))
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                if !now.isLive { FullScreenProgress(player: player, root: root, clock: now.clock) }
                TransportControls(player: player, isPlaying: now.isPlaying, isLive: now.isLive, isShuffled: now.isShuffled, repeatMode: now.repeatMode, spread: true)
                    .scaleEffect(1.15)
            }
            .frame(width: side)
        }
    }
}

/// Línea de progreso con los tiempos debajo. El salto se envía al soltar.
private struct FullScreenProgress: View {
    let player: PlayerBarModel
    let root: RootModel
    let clock: PlaybackClock

    @State private var scrub = PlaybackScrub()

    var body: some View {
        let canSeek = player.actions.seek != nil && clock.duration != nil
        let dragged = scrub.dragged(in: player.nowPlaying?.id)
        VStack(spacing: 2) {
            PlaybackLine(clock: clock, dragged: dragged, isThick: true, isVisible: root.isWindowVisible)
                .overlay {
                    if canSeek {
                        GeometryReader { proxy in
                            Color.clear
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { drag in
                                            let song = player.nowPlaying?.id
                                            if !scrub.isEditing { _ = scrub.editingChanged(true, in: song) }
                                            _ = scrub.change(to: min(max(drag.location.x / max(proxy.size.width, 1), 0), 1), in: song)
                                        }
                                        .onEnded { _ in
                                            if let target = scrub.editingChanged(false, in: player.nowPlaying?.id) { player.seek(to: target) }
                                        }
                                )
                        }
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(L10n.playbackPosition.text)
                .accessibilityValue(clock.labels(at: .now)?.elapsed ?? "")
            PlaybackTimes(clock: clock, dragged: dragged, isVisible: root.isWindowVisible)
        }
    }
}
