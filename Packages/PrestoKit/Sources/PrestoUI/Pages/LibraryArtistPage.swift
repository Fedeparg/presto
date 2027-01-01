import SwiftUI

/// Lo de un artista en la biblioteca: sus álbumes, cada uno con sus canciones. Va a la derecha de la lista de
/// Artistas y, en una ventana donde no caben las dos, en su propia página.
struct LibraryArtistPage: View {
    let artist: SavedArtist
    let page: PageModel

    nonisolated static let coverSide: CGFloat = 118
    /// El texto queda a la altura del número de las canciones.
    private static let rowMargin = PageLayout.margin - TrackColumns.inset

    @Environment(\.pageBreakpoints) private var breakpoints
    @Environment(\.textScale) private var textScale

    /// Un álbum y dónde empiezan sus canciones en la lista entera.
    fileprivate struct AlbumGroup {
        let album: SavedArtist.Album
        let first: Int
    }

    var body: some View {
        let _ = BodyCount.add("LibraryArtistPage")
        let items = uniqueItems(artist.tracks)
        let style = TrackRowStyle(leading: .number, artistBelow: true, impliedArtist: artist.card.title, artistColumn: false, albumColumn: false, margin: Self.rowMargin, textScale: textScale, showsTime: breakpoints.showsTime)
        ScrollViewReader { reader in
            PageScrollView(page: page) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    LibraryArtistHeader(artist: artist, page: page)
                    ForEach(uniqueItems(groups)) { group in
                        let tracks = group.value.album.tracks
                        LibraryAlbumHeader(album: group.value.album).padding(.top, group.index == 0 ? 22 : 36).padding(.bottom, 8)
                        ForEach(items[group.value.first..<group.value.first + tracks.count]) { item in
                            TrackRowView(track: item.value, index: item.index, style: style, page: page, isLast: item.index == group.value.first + tracks.count - 1)
                        }
                    }
                }
            }
            .modifier(TrackKeyboard(page: page) { reader.scrollTo(items[$0].id) })
            .modifier(TrackReveal(page: page) { if items.indices.contains($0) { reader.scrollTo(items[$0].id) } })
        }
    }

    private var groups: [AlbumGroup] {
        var next = 0
        return artist.albums.map { album in
            defer { next += album.tracks.count }
            return AlbumGroup(album: album, first: next)
        }
    }
}

extension LibraryArtistPage.AlbumGroup: Identifiable {
    var id: String { album.card.id }
}

/// El nombre, lo que se puede hacer con todo lo suyo y cuánto hay.
private struct LibraryArtistHeader: View {
    let artist: SavedArtist
    let page: PageModel

    @Environment(RootModel.self) private var root
    @TextScaled private var side = 30.0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { name.fixedSize(); Spacer(minLength: 0); actions }
                VStack(alignment: .leading, spacing: 12) { name; actions }
            }
            Divider()
            if let summary = artist.summary {
                Text(verbatim: summary).prestoFont(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, PageLayout.margin)
        // Como el título de las demás páginas, a la altura del de la lista.
        .padding(.top, 5)
    }

    private var name: some View {
        Text(verbatim: artist.card.title).prestoFont(.largeTitle.bold()).prestoLineLimit(2).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var actions: some View {
        let isPlayable = artist.albums.contains { $0.tracks.contains(where: \.isPlayable) }
        HStack(spacing: 8) {
            button(.play, "play.fill", shuffled: false).disabled(!isPlayable)
            button(.shuffle, "shuffle", shuffled: true).disabled(!isPlayable)
            if case .artist(let id, let isLibrary) = artist.card.route {
                ArtistFavoriteStar(id: id, isLibrary: isLibrary, name: artist.card.title, side: side, isFloating: false)
                ArtistMoreButton(card: artist.card, side: side, isFloating: false)
            }
        }
        .fixedSize()
    }

    private func button(_ title: L10n, _ symbol: String, shuffled: Bool) -> some View {
        Button { root.source.playAll(in: page.route, shuffled: shuffled) } label: {
            Label(title.text, systemImage: symbol).labelStyle(.iconOnly).prestoFont(.body.weight(.semibold)).frame(width: side, height: side).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .background(.quaternary, in: .circle)
        .help(title.text)
        .onHover { if !shuffled { root.source.preparePlayAll(in: page.route, isInside: $0) } }
        .accessibilityLabel(shuffled ? title.text : L10n.playNamed.text(artist.card.title))
        .accessibilityInputLabels([Text(verbatim: title.text)])
    }
}

/// La carátula y, debajo, el título, el género y el año, con el menú del álbum a la derecha.
private struct LibraryAlbumHeader: View {
    let album: SavedArtist.Album

    @Environment(RootModel.self) private var root
    @TextScaled private var side = 28.0

    var body: some View {
        let cover = LibraryArtistPage.coverSide
        VStack(alignment: .leading, spacing: 12) {
            CardLink(card: album.card) { ArtworkView(album.card.artwork, side: cover).contentShape(Rectangle()) }
                // Lo mismo que el título: un solo elemento basta, para VoiceOver y para el tabulador.
                .focusable(false)
                .accessibilityHidden(true)
                .modifier(CardButtons(card: album.card, artworkSize: CGSize(width: cover, height: cover)))
                .modifier(LibraryCardMenu(card: album.card))
            HStack(spacing: 12) {
                CardLink(card: album.card) { text }
                    .accessibilityLabel([album.card.title, album.card.isExplicit ? L10n.explicit.text : nil, album.caption].compactMap(\.self).joined(separator: ", "))
                    .accessibilityInputLabels([Text(verbatim: album.card.title)])
                    // Cabecera y no botón, como los títulos de sección: se salta de álbum en álbum.
                    .accessibilityRemoveTraits(.isButton)
                    .accessibilityAddTraits(.isHeader)
                    .modifier(LibraryCardMenu(card: album.card))
                    .modifier(CardFavoriteLoad(card: album.card))
                if album.card.route != nil { ArtistMoreButton(card: album.card, side: side, isFloating: false) }
            }
        }
        .padding(.horizontal, PageLayout.margin)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: album.card.title).prestoFont(.title2.bold()).prestoLineLimit(2)
                if album.card.isExplicit { ExplicitBadge() }
            }
            if let caption = album.caption { Text(verbatim: caption).prestoFont(.subheadline).foregroundStyle(.secondary) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
