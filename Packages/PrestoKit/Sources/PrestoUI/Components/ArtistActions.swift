import SwiftUI

/// Botones bajo el nombre de un artista: reproducir, grande, la estrella y «…», como en Música.
struct ArtistActions: View {
    let header: ArtistHeader
    /// El de reproducir queda en el centro aunque lleve los otros al lado.
    var isCentered = false

    @TextScaled private var starSide = 36.0

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if isCentered, header.id != nil, !header.playables.isEmpty {
                HStack(spacing: 16) {
                    Color.clear.frame(width: starSide * 2 + 16, height: 1)
                    buttons
                }
            }
            HStack(spacing: 16) { buttons }
        }
    }

    @ViewBuilder private var buttons: some View {
        if !header.playables.isEmpty { ArtistPlayButton(cards: header.playables, name: header.name) }
        if let id = header.id {
            ArtistFavoriteStar(id: id, name: header.name).frame(width: starSide, height: starSide)
            ArtistMoreButton(card: MediaCard(id: id, title: header.name, artwork: header.artwork, shape: .circle, route: .artist(id: id, library: false)), side: starSide)
        }
    }
}

/// «…»: lo mismo que el clic derecho en su tarjeta.
private struct ArtistMoreButton: View {
    let card: MediaCard
    let side: CGFloat

    @Environment(RootModel.self) private var root

    var body: some View {
        Menu { LibraryMenuItems(target: .card(card), root: root) } label: {
            Label(L10n.more.text, systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .prestoFont(.title3.weight(.semibold))
                .frame(width: side, height: side)
                .contentShape(.circle)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .floatingGlass(.circle, isInteractive: true)
        .help(L10n.more.text)
        .accessibilityLabel(L10n.more.text)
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
                .prestoFont(.title3.weight(.semibold))
                .floatingGlass(.circle, isInteractive: canEdit)
                .transition(.opacity)
            }
        }
        .animation(.snappy, value: isFavorite)
        .onAppear { source.loadFavorite(ofArtist: id) }
    }
}

/// Reproduce lo que Apple dice que suena al pulsarlo: una emisora con canciones del artista o un
/// álbum suyo. Con ello ya puesto, pausa y reanuda.
private struct ArtistPlayButton: View {
    /// Lo que se prueba, por orden.
    let cards: [MediaCard]
    let name: String

    @Environment(RootModel.self) private var root
    @TextScaled private var side = 52.0
    @TextScaled private var symbol = 24.0

    var body: some View {
        // La marca es la misma con la que se señala en una lista la canción que suena. Una emisora
        // puesta desde otro sitio lleva su propio identificador.
        let marks = root.player?.marks
        let mark = cards.lazy.compactMap { marks?.mark(for: $0.markID) ?? marks?.mark(for: $0.id) }.first
        let isPlaying = mark != nil && mark != .paused
        Button {
            if mark != nil, let player = root.player, player.canTogglePlayPause { player.togglePlayPause() } else { root.source.play(cards[0], orElse: Array(cards.dropFirst())) }
        } label: {
            Label((isPlaying ? L10n.pause : .play).text, systemImage: isPlaying ? "pause.fill" : "play.fill")
                .labelStyle(.iconOnly)
                .font(.system(size: symbol))
                .foregroundStyle(.background)
                .symbolReplaceTransition()
                .frame(width: side, height: side)
                .contentShape(.circle)
        }
        // Relleno sólido, como «Reproducir» en un álbum: el cristal teñido (`.glassProminent` o
        // `glassEffect(.tint)`) pierde el color si la ventana no está activa y el icono no se ve.
        .buttonStyle(.plain)
        .background(.primary, in: .circle)
        .animation(.snappy, value: isPlaying)
        .help((isPlaying ? L10n.pause : .play).text)
        .accessibilityLabel(isPlaying ? L10n.pause.text : L10n.playNamed.text(name))
        // Control por voz: también con lo que dice la ayuda.
        .accessibilityInputLabels([Text(verbatim: (isPlaying ? L10n.pause : .play).text), Text(verbatim: L10n.playNamed.text(name))])
    }
}
