import SwiftUI

/// Botones bajo el nombre de un artista: reproducir, grande, y la estrella, como en Música.
struct ArtistActions: View {
    let header: ArtistHeader
    /// El de reproducir queda en el centro aunque lleve la estrella al lado.
    var isCentered = false

    private static let starSide: CGFloat = 36

    var body: some View {
        HStack(spacing: 16) {
            if isCentered, header.id != nil, header.playable != nil { Color.clear.frame(width: Self.starSide, height: 1) }
            if let playable = header.playable { ArtistPlayButton(card: playable) }
            if let id = header.id { ArtistFavoriteStar(id: id, name: header.name).frame(width: Self.starSide, height: Self.starSide) }
        }
    }
}

private struct ArtistFavoriteStar: View {
    let id: String
    let name: String

    @Environment(RootModel.self) private var root

    var body: some View {
        let source = root.source
        let isFavorite = source.favorites?.isFavorite(artist: id) == true
        let canEdit = source.canEditLibrary
        ZStack {
            // Con la edición apagada solo se enseña si lo es.
            if source.favorites != nil, canEdit || isFavorite {
                FavoriteStar(isFavorite: isFavorite, canEdit: canEdit) {
                    source.editLibrary(.setFavorite($0), on: .card(MediaCard(id: id, title: name, shape: .circle, route: .artist(id: id, library: false))))
                }
                .font(.system(size: 14, weight: .semibold))
                .floatingGlass(.circle, isInteractive: canEdit)
                .transition(.opacity)
            }
        }
        .animation(.snappy, value: isFavorite)
        .onAppear { source.loadFavorite(ofArtist: id) }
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
                .symbolReplaceTransition()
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
