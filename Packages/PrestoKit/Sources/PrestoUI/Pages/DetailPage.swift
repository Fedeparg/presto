import SwiftUI

/// Álbum o playlist: cabecera, canciones y filas relacionadas.
struct DetailPage: View {
    let header: DetailHeader
    let tracks: [TrackRow]
    let more: [Shelf]
    let page: PageModel

    @Environment(\.pageBreakpoints) private var breakpoints
    @Environment(\.textScale) private var textScale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(RootModel.self) private var root

    var body: some View {
        let _ = BodyCount.add("DetailPage")
        // El estilo sale de la lista entera: buscando en ella, las columnas no van y vienen con cada letra.
        let all = page.state.content?.tracks ?? tracks
        let style = TrackRowStyle.detail(header, tracks: all, isWide: breakpoints.isWide, showsTime: breakpoints.showsTime, textScale: textScale)
        let items = uniqueItems(tracks), discs = DiscHeadings(tracks, of: all, in: page)
        // Con «Aumentar contraste», el fondo de siempre: el texto secundario se lee peor sobre un color.
        let palette = contrast == .increased ? nil : page.coverPalette(in: colorScheme)
        ScrollViewReader { reader in
            PageScrollView(page: page) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    DetailHeaderView(header: header, tracks: tracks, page: page).id(ListTop.id)
                    // En una columna estrecha solo hay una, y no hace falta decir cuál.
                    if style.artistColumn, !tracks.isEmpty { TrackColumnHeader(style: style, page: page) }
                    if tracks.isEmpty {
                        EmptyListNotice(page: page)
                    } else if discs.isEmpty {
                        ForEach(items) { item in
                            let row = TrackRowView(track: item.value, index: item.index, style: style, page: page, isLast: item.index == items.count - 1)
                            if page.canReorderTracks { row.modifier(TrackDropTarget(row: item.index, track: item.value, page: page, root: root)) } else { row }
                        }
                    } else {
                        // Aparte: así en los demás álbumes y en las playlists, cada canción es una sola vista.
                        ForEach(items) { item in
                            VStack(alignment: .leading, spacing: 0) {
                                if let disc = discs.starts[item.index] { DiscHeading(disc: disc, style: style, isFirst: item.index == 0) }
                                TrackRowView(track: item.value, index: item.index, style: style, page: page, isLast: item.index == items.count - 1 || discs.starts[item.index + 1] != nil)
                            }
                        }
                    }
                    if let footnote = header.footnote {
                        Text(verbatim: footnote)
                            .prestoFont(.subheadline)
                            .foregroundStyle(PageInk.secondary)
                            .padding(.horizontal, TrackRowStyle.detailMargin + TrackColumns.inset)
                            .padding(.top, 14)
                    }
                    ForEach(uniqueItems(more)) { shelf in
                        ShelfView(shelf: shelf.value, page: page, margin: PageLayout.detailMargin).padding(.top, 34)
                    }
                }
            }
            .modifier(TrackKeyboard(page: page) { reader.scrollTo(items[$0].id) })
            .onChange(of: root.source.canEditLibrary) { page.checkReordering() }
            .modifier(TrackReveal(page: page) { if items.indices.contains($0) { reader.scrollTo(items[$0].id) } })
            .modifier(ArrangementReveal(page: page, reader: reader) { items.indices.contains($0) ? items[$0].id : nil })
        }
        .environment(\.coverPalette, palette)
        .environment(\.colorScheme, palette?.scheme ?? colorScheme)
        .environment(\.windowColorScheme, colorScheme)
        .background {
            if let palette {
                // Como en Música, también por debajo de la barra lateral y del panel, que son de cristal; pero solo
                // oscuro sobre oscuro. Los dos siguen en el modo de la ventana, y sobre un color claro o uno del
                // modo contrario sus iconos, en el color de énfasis, no llegan al 3:1.
                let reachesColumns = palette.scheme == .dark && colorScheme == .dark
                palette.background.color.ignoresSafeArea(edges: reachesColumns ? .all : .vertical)
            }
        }
    }
}

/// Dónde empieza cada disco de un álbum de varios.
struct DiscHeadings: Equatable {
    /// El número del disco que empieza en cada una de esas filas.
    private(set) var starts: [Int: Int] = [:]

    var isEmpty: Bool { starts.isEmpty }

    /// - Parameter all: la lista entera: buscando, lo que queda puede ser de un solo disco y hay que decir cuál.
    init(_ tracks: [TrackRow], of all: [TrackRow]) {
        guard Set(all.compactMap { $0.place?.disc }).count > 1 else { return }
        var last: Int?
        for (row, track) in tracks.enumerated() {
            guard let disc = track.place?.disc, disc != last else { continue }
            starts[row] = disc
            last = disc
        }
    }

    /// Solo en un álbum: en una playlist cada canción es de uno distinto.
    @MainActor
    init(_ tracks: [TrackRow], of all: [TrackRow], in page: PageModel) {
        if page.route.isAlbum { self.init(tracks, of: all) } else { self.init([], of: []) }
    }
}

private struct DiscHeading: View {
    let disc: Int
    let style: TrackRowStyle
    let isFirst: Bool

    var body: some View {
        Text(verbatim: L10n.discNumber.text(String(disc)))
            .prestoFont(.subheadline.weight(.semibold))
            .foregroundStyle(PageInk.secondary)
            .padding(.horizontal, style.margin + TrackColumns.inset)
            .padding(.top, isFirst ? 0 : 22)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Quién firma el álbum o la playlist. Con varios artistas, un enlace para cada uno.
private struct HeaderSubtitle: View {
    let parts: [DetailHeader.SubtitlePart]
    var isCentered = false

    var body: some View {
        if parts.count == 1, let part = parts.first {
            if let artist = part.artist {
                HeaderLink(title: part.text, name: artist.name.isEmpty ? part.text : artist.name, route: artist.route)
            } else {
                Text(verbatim: part.text)
            }
        } else if !parts.isEmpty {
            let words = SubtitleWord.split(parts)
            WordFlow(isCentered: isCentered) {
                ForEach(words) { word in
                    Group {
                        if let artist = word.artist {
                            HeaderWordLink(word: word, artist: artist, hovered: $hovered)
                        } else {
                            Text(verbatim: word.text)
                        }
                    }
                    .layoutValue(key: WordFlow.IsGlued.self, value: word.isGlued)
                }
            }
        }
    }

    /// El artista con el ratón encima: se subrayan todas las palabras de su nombre.
    @State private var hovered: Int?
}

/// Una palabra del nombre de un artista. Todas llevan a él, pero para el teclado y VoiceOver solo
/// cuenta la primera: si no, un nombre de tres palabras serían tres enlaces.
private struct HeaderWordLink: View {
    let word: SubtitleWord
    let artist: ArtistLink
    @Binding var hovered: Int?

    @Environment(RootModel.self) private var root

    var body: some View {
        Button { root.open(artist.route) } label: {
            Text(verbatim: word.text).underline(hovered == word.part).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(word.isFirst)
        .pointerStyle(.link)
        .onHover { inside in
            if inside { hovered = word.part } else if hovered == word.part { hovered = nil }
            root.prefetcher.hover(artist.route, isInside: inside)
        }
        .accessibilityLabel(L10n.goToArtist.text(artist.name))
        .accessibilityInputLabels([Text(verbatim: artist.name), Text(verbatim: L10n.goToArtist.text(artist.name))])
        .accessibilityAddTraits(.isLink)
        .accessibilityHidden(!word.isFirst)
    }
}

/// El artista de un álbum: parece texto, como en Música, y se subraya con el ratón encima.
struct HeaderLink: View {
    let title: String
    /// El artista al que lleva, que es lo que se anuncia: `title` puede ser la firma entera.
    let name: String
    let route: Route

    @Environment(RootModel.self) private var root
    @State private var isHovering = false

    var body: some View {
        Button { root.open(route) } label: {
            Text(verbatim: title).underline(isHovering).multilineTextAlignment(.leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { inside in
            isHovering = inside
            root.prefetcher.hover(route, isInside: inside)
        }
        .accessibilityLabel(L10n.goToArtist.text(name))
        .accessibilityInputLabels([Text(verbatim: title), Text(verbatim: name), Text(verbatim: L10n.goToArtist.text(name))])
        .accessibilityAddTraits(.isLink)
    }
}

/// Medidas de la cabecera según el ancho de la página, que con un panel abierto es mucho menor que el
/// de la ventana.
struct DetailHeaderLayout: Hashable, Sendable {
    static let spacing: CGFloat = 32
    /// Lo mínimo para el texto y los botones al lado de la carátula.
    private static let minimumTextWidth: CGFloat = 240

    let artworkSide: CGFloat
    /// No cabe el texto al lado: la carátula va encima y todo va centrado, como en Música.
    let isStacked: Bool

    /// - Parameter textScale: cuánto crece el texto. El mismo criterio que `PageLayout`: lo que cabe se
    ///   mide en letras, no en puntos.
    init(width: CGFloat, textScale: CGFloat = 1) {
        let available = max(0, width - 2 * PageLayout.detailMargin)
        let side: CGFloat = width >= 700 * textScale ? 270 : 190
        isStacked = available - side - Self.spacing < Self.minimumTextWidth * textScale
        // De 40 en 40: al abrir un panel, el ancho pasa por todos los valores y la página no se rehace en cada uno.
        artworkSide = isStacked ? min(200, max(40, (available / 40).rounded(.down) * 40)) : side
    }
}

struct DetailHeaderView: View {
    let header: DetailHeader
    let tracks: [TrackRow]
    let page: PageModel

    @Environment(\.pageBreakpoints) private var breakpoints
    @Environment(RootModel.self) private var root

    @TextScaled private var subtitleSize = 24.0
    @TextScaled private var buttonSide = 36.0
    @TextScaled private var badgeSize = 15.0

    var body: some View {
        let measures = breakpoints.detailHeader
        let side = measures.artworkSide
        let isStacked = measures.isStacked, alignment: HorizontalAlignment = isStacked ? .center : .leading
        let stack = isStacked ? AnyLayout(VStackLayout(alignment: .center, spacing: 18)) : AnyLayout(HStackLayout(alignment: .center, spacing: DetailHeaderLayout.spacing))
        stack {
            ArtworkView(header.artwork, side: side, cornerRadius: 6)
                .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
                .animatedArtwork(header.motion, size: CGSize(width: side, height: side), cornerRadius: 6, hasBorder: true)
                .artworkAccessibility(of: header.title)
            VStack(alignment: alignment, spacing: 0) {
                Spacer(minLength: 0)
                title
                    .prestoFont((isStacked ? Font.title : .largeTitle).bold())
                    .prestoLineLimit(3)
                    .minimumScaleFactor(0.7)
                    .accessibilityLabel([header.title, card?.isExplicit == true ? L10n.explicit.text : nil].compactMap(\.self).joined(separator: ", "))
                    .accessibilityAddTraits(.isHeader)
                HeaderSubtitle(parts: header.subtitleParts, isCentered: isStacked)
                    .font(.system(size: isStacked ? (subtitleSize * 0.7).rounded() : subtitleSize))
                    .prestoLineLimit(2)
                if let caption = header.caption {
                    Text(verbatim: caption).prestoFont(.callout.weight(.semibold)).foregroundStyle(PageInk.secondary).padding(.top, 5)
                }
                if let description = header.description {
                    DetailDescription(title: header.title, text: description, alignment: isStacked ? .center : .leading).padding(.top, 10)
                }
                Spacer(minLength: isStacked ? 16 : 12)
                actions
            }
            .multilineTextAlignment(isStacked ? .center : .leading)
            .frame(maxWidth: .infinity, alignment: isStacked ? .center : .leading)
            // Al menos lo que la carátula: con el texto grande, la cabecera crece en vez de cortarlo.
            .frame(minHeight: isStacked ? nil : side)
        }
        .padding(.horizontal, PageLayout.detailMargin)
        .contentShape(.rect)
        .modifier(HeaderMenu(card: card))
        .padding(.bottom, 26)
        .onAppear { if let card { root.source.loadFavorite(of: card) } }
    }

    /// Con la marca de explícito detrás de la última palabra, también si el título ocupa varias líneas.
    private var title: Text {
        guard card?.isExplicit == true else { return Text(verbatim: header.title) }
        let badge = Text(Image(systemName: "e.square.fill")).font(.system(size: badgeSize)).foregroundStyle(PageInk.secondary)
        return Text("\(Text(verbatim: header.title)) \(badge)")
    }

    /// Buscando en el álbum, sigue siendo explícito aunque no lo sea nada de lo que queda.
    private var card: MediaCard? { header.card(for: page.route, tracks: page.state.content?.tracks ?? tracks) }

    /// Siempre en una línea: si no caben, «Reproducir» se ciñe a su texto, y si ni así, se queda en su símbolo.
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { shuffle; play(minWidth: 130); library }
            HStack(spacing: 10) { shuffle; play(minWidth: 0); library }
            HStack(spacing: 10) { shuffle; play(minWidth: nil); library }
        }
    }

    private var isPlayable: Bool { tracks.contains(where: \.isPlayable) }

    /// Lo que se puede hacer con el álbum o la playlist aunque no suene ninguna de sus canciones.
    @ViewBuilder private var library: some View {
        if let card {
            HeaderFavoriteStar(card: card, side: buttonSide)
            HeaderMoreButton(card: card, side: buttonSide)
        }
    }

    private var shuffle: some View {
        Button { root.playAll(in: page.route, shuffled: true) } label: {
            Image(systemName: "shuffle").prestoFont(.body.weight(.semibold)).frame(width: buttonSide, height: buttonSide).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .background(.quaternary, in: .circle)
        .disabled(!isPlayable)
        .help(L10n.shuffle.text)
        .accessibilityLabel(L10n.shuffle.text)
    }

    /// - Parameter minWidth: `nil`, solo el símbolo.
    private func play(minWidth: CGFloat?) -> some View {
        Button { root.playAll(in: page.route, shuffled: false) } label: {
            Group {
                if let minWidth {
                    Label { Text(verbatim: L10n.play.text).prestoLineLimit(1) } icon: { Image(systemName: "play.fill") }
                        .labelStyle(.titleAndIcon)
                        .padding(.horizontal, 14)
                        .frame(minWidth: minWidth, minHeight: buttonSide)
                } else {
                    Image(systemName: "play.fill").frame(width: buttonSide, height: buttonSide)
                }
            }
            .prestoFont(.body.weight(.semibold))
            .foregroundStyle(.background)
            .background(.primary, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .disabled(!isPlayable)
        .onHover { root.preparePlayAll(in: page.route, isInside: $0) }
        .help(minWidth == nil ? L10n.play.text : "")
        .accessibilityLabel(L10n.play.text)
    }
}

extension DetailHeader {
    /// El álbum o la playlist de la página, como en una tarjeta suya: lo mismo que se le puede hacer a ella
    /// se le puede hacer aquí. `nil` si la página es otra cosa.
    func card(for route: Route, tracks: [TrackRow]) -> MediaCard? {
        switch route {
        // Apple marca un álbum como explícito si lo es alguna de sus canciones.
        case .album(let id, _): MediaCard(id: id, title: title, subtitle: subtitle, artwork: artwork, isExplicit: tracks.contains(where: \.isExplicit), route: route, motion: motion)
        case .playlist(let id, _): MediaCard(id: id, title: title, subtitle: subtitle, artwork: artwork, route: route, motion: motion)
        default: nil
        }
    }
}

/// La estrella de un álbum o de una playlist. Es una vista aparte para que un cambio no repinte la cabecera.
private struct HeaderFavoriteStar: View {
    let card: MediaCard
    let side: CGFloat

    @Environment(RootModel.self) private var root

    var body: some View {
        let source = root.source
        let isFavorite = source.favorites?.isFavorite(card) == true
        // Con la edición apagada solo se enseña si lo es.
        if source.favorites != nil, source.canEditLibrary || isFavorite {
            FavoriteStar(isFavorite: isFavorite, canEdit: source.canEditLibrary) { source.editLibrary(.setFavorite($0), on: .card(card)) }
                .prestoFont(.body.weight(.semibold))
                .frame(width: side, height: side)
                .contentShape(.circle)
                .background(.quaternary, in: .circle)
        }
    }
}

/// «…»: el menú de la tarjeta del álbum o de la playlist, con un clic normal.
private struct HeaderMoreButton: View {
    let card: MediaCard
    let side: CGFloat

    @Environment(RootModel.self) private var root

    var body: some View {
        Menu { LibraryMenuItems(target: .card(card), root: root) } label: {
            Label(L10n.more.text, systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .prestoFont(.body.weight(.semibold))
                .frame(width: side, height: side)
                .contentShape(.circle)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .background(.quaternary, in: .circle)
        .help(L10n.more.text)
        .accessibilityLabel(L10n.more.text)
    }
}

/// El mismo menú con el clic derecho en cualquier punto de la cabecera.
private struct HeaderMenu: ViewModifier {
    let card: MediaCard?

    @Environment(RootModel.self) private var root

    func body(content: Content) -> some View {
        if let card { content.contextMenu { LibraryMenuItems(target: .card(card), root: root) } } else { content }
    }
}
