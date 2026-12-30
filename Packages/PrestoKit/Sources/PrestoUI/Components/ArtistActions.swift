import SwiftUI

/// Botones bajo el nombre de un artista: reproducir, grande y en el centro, como en Música.
struct ArtistActions: View {
    let header: ArtistHeader

    var body: some View {
        HStack(spacing: 16) {
            if let playable = header.playable { ArtistPlayButton(card: playable) }
        }
    }
}

/// Reproduce lo que Apple dice que suena al pulsarlo: la emisora con canciones del artista. Con ella
/// ya puesta, pausa y reanuda.
private struct ArtistPlayButton: View {
    let card: MediaCard

    @Environment(RootModel.self) private var root

    var body: some View {
        // La marca es la misma con la que se señala en una lista la canción que suena.
        let mark = root.player?.marks.mark(for: card.id)
        let isPlaying = mark != nil && mark != .paused
        Button {
            if mark != nil, let player = root.player, player.canTogglePlayPause { player.togglePlayPause() } else { root.source.play(card) }
        } label: {
            Label((isPlaying ? L10n.pause : .play).text, systemImage: isPlaying ? "pause.fill" : "play.fill")
                .labelStyle(.iconOnly)
                .font(.system(size: 24))
                .foregroundStyle(.background)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 52, height: 52)
                .contentShape(.circle)
        }
        // Relleno sólido, como «Reproducir» en un álbum: el cristal teñido (`.glassProminent` o
        // `glassEffect(.tint)`) pierde el color si la ventana no está activa y el icono no se ve.
        .buttonStyle(.plain)
        .background(.primary, in: .circle)
        .animation(.snappy, value: isPlaying)
        .help((isPlaying ? L10n.pause : .play).text)
    }
}
