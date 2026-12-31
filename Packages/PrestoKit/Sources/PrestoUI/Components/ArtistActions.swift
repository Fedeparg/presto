import SwiftUI

/// Botones bajo el nombre de un artista: «…», reproducir, grande, y la estrella, como el trío de Música.
struct ArtistActions: View {
    let header: ArtistHeader
    /// El de reproducir queda en el centro, con uno a cada lado. Si no, va el primero.
    var isCentered = false

    static let playSide: CGFloat = 72
    static let side: CGFloat = 44
    private static let spacing: CGFloat = 24, tightSpacing: CGFloat = 10

    @Environment(\.textScale) private var textScale

    var body: some View {
        // Con el texto ampliado crecen; si así no caben, se juntan, y si ni así, se quedan a su tamaño.
        ViewThatFits(in: .horizontal) {
            row(spacing: Self.spacing, scale: textScale)
            row(spacing: Self.tightSpacing, scale: textScale)
            row(spacing: Self.tightSpacing, scale: 1)
        }
    }

    @ViewBuilder private func row(spacing: CGFloat, scale: CGFloat) -> some View {
        let side = Self.side * scale, hasPlay = !header.playables.isEmpty
        HStack(spacing: spacing) {
            if isCentered, hasPlay {
                // Cada lado ocupa lo mismo aunque no haya nada que poner: el de reproducir no se mueve del centro.
                ZStack { more(side) }.frame(width: side, height: side)
                play(scale)
                ZStack { star(side) }.frame(width: side, height: side)
            } else {
                if hasPlay { play(scale) }
                star(side)
                more(side)
            }
        }
    }

    private func play(_ scale: CGFloat) -> some View { ArtistPlayButton(cards: header.playables, name: header.name, scale: scale) }
    @ViewBuilder private func star(_ side: CGFloat) -> some View { if let id = header.id { ArtistFavoriteStar(id: id, name: header.name, side: side) } }
    @ViewBuilder private func more(_ side: CGFloat) -> some View { if let card = header.card { ArtistMoreButton(card: card, station: header.station, side: side) } }
}

extension ArtistHeader {
    /// El artista como en una tarjeta suya: lo mismo que se le puede hacer a ella se le puede hacer aquí.
    var card: MediaCard? { id.map { MediaCard(id: $0, title: name, artwork: artwork, shape: .circle, route: .artist(id: $0, library: false)) } }

    /// Su emisora, si es una de las cosas que suenan con el botón.
    var station: MediaCard? { playables.first { if case .station = $0.route { true } else { false } } }
}

/// «…»: el menú de la tarjeta del artista y su emisora, con un clic normal.
struct ArtistMoreButton: View {
    let card: MediaCard
    var station: MediaCard?
    let side: CGFloat
    /// Sobre una foto. Si no, el fondo de los botones de un álbum.
    var isFloating = true

    @Environment(RootModel.self) private var root

    var body: some View {
        Menu {
            if let station {
                Button(L10n.playArtistStation.text, systemImage: "dot.radiowaves.left.and.right") { root.source.play(station) }.labelStyle(.titleAndIcon)
                Divider()
            }
            LibraryMenuItems(target: .card(card), root: root)
        } label: {
            Label(L10n.more.text, systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .prestoFont((isFloating ? Font.title3 : .body).weight(.semibold))
                .frame(width: side, height: side)
                .contentShape(.circle)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .modifier(ArtistButtonBackground(isFloating: isFloating, isInteractive: true))
        .help(L10n.more.text)
        .accessibilityLabel(L10n.more.text)
    }
}

/// La estrella del artista. Es una vista aparte para que un cambio no repinte la cabecera.
struct ArtistFavoriteStar: View {
    let id: String
    /// El identificador es el de la biblioteca, porque no se sabe cuál es en el catálogo.
    var isLibrary = false
    let name: String
    let side: CGFloat
    var isFloating = true

    @Environment(RootModel.self) private var root

    var body: some View {
        let source = root.source
        let isFavorite = source.favorites?.isFavorite(artist: id) == true
        let canEdit = source.canEditLibrary
        ZStack {
            // Con la edición apagada solo se enseña si lo es.
            if source.favorites != nil, canEdit || isFavorite {
                FavoriteStar(isFavorite: isFavorite, canEdit: canEdit) {
                    source.editLibrary(.setFavorite($0), on: .card(MediaCard(id: id, title: name, shape: .circle, route: .artist(id: id, library: isLibrary))))
                }
                .prestoFont((isFloating ? Font.title3 : .body).weight(.semibold))
                .frame(width: side, height: side)
                .modifier(ArtistButtonBackground(isFloating: isFloating, isInteractive: canEdit))
                .transition(.opacity)
            }
        }
        .animation(.snappy, value: isFavorite)
        .onAppear { source.loadFavorite(ofArtist: id) }
    }
}

/// Cristal sobre una foto; en una página, el mismo gris que los botones de un álbum.
struct ArtistButtonBackground: ViewModifier {
    let isFloating: Bool
    let isInteractive: Bool

    func body(content: Content) -> some View {
        if isFloating { content.floatingGlass(.circle, isInteractive: isInteractive) } else { content.background(.quaternary, in: .circle) }
    }
}

/// Reproduce lo que Apple dice que suena al pulsarlo: una emisora con canciones del artista o un
/// álbum suyo. Con ello ya puesto, pausa y reanuda.
private struct ArtistPlayButton: View {
    /// Lo que se prueba, por orden.
    let cards: [MediaCard]
    let name: String

    /// Lo que crece con el texto.
    let scale: CGFloat

    private static let symbol: CGFloat = 32

    @Environment(RootModel.self) private var root

    var body: some View {
        let side = ArtistActions.playSide * scale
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
                .font(.system(size: Self.symbol * scale))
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
