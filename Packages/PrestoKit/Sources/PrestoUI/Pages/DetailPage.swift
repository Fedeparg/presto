import SwiftUI

/// Álbum o playlist: cabecera, canciones y filas relacionadas.
struct DetailPage: View {
    let header: DetailHeader
    let tracks: [TrackRow]
    let more: [Shelf]
    let page: PageModel

    @Environment(\.pageLayout) private var layout
    @ScaledMetric(relativeTo: .body) private var textScale = 1.0

    var body: some View {
        let _ = BodyCount.add("DetailPage")
        let style = TrackRowStyle.detail(header, tracks: tracks, isWide: layout.isWide, textScale: textScale)
        let items = uniqueItems(tracks)
        ScrollViewReader { reader in
            PageScrollView(page: page) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    DetailHeaderView(header: header, tracks: tracks, page: page)
                    ForEach(items) { item in
                        TrackRowView(track: item.value, index: item.index, style: style, page: page, isLast: item.index == items.count - 1)
                    }
                    if let footnote = header.footnote {
                        Text(verbatim: footnote)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, TrackRowStyle.detailMargin + TrackColumns.inset)
                            .padding(.top, 14)
                    }
                    ForEach(uniqueItems(more)) { shelf in
                        ShelfView(shelf: shelf.value, page: page, margin: PageLayout.detailMargin).padding(.top, 34)
                    }
                }
            }
            .modifier(TrackKeyboard(page: page) { reader.scrollTo(items[$0].id) })
        }
        .background { DetailTint(hex: header.artwork?.backgroundHex) }
    }
}

/// Fondo de la página teñido con el color de la carátula. Se mezcla con el fondo de
/// la ventana para que el texto se siga leyendo en claro y en oscuro.
private struct DetailTint: View {
    let hex: String?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        // Con «Aumentar contraste», el fondo de siempre: el texto secundario se lee peor sobre un color.
        if contrast != .increased, let color = HexColor(hex)?.color {
            Color(nsColor: .windowBackgroundColor)
                .mix(with: color, by: colorScheme == .dark ? 0.42 : 0.16)
                .ignoresSafeArea()
        }
    }
}

/// Quién firma el álbum o la playlist. Con varios artistas, un enlace para cada uno.
private struct HeaderSubtitle: View {
    let parts: [DetailHeader.SubtitlePart]

    var body: some View {
        if parts.count == 1, let part = parts.first {
            if let artist = part.artist {
                HeaderLink(title: part.text, name: artist.name.isEmpty ? part.text : artist.name, route: artist.route)
            } else {
                Text(verbatim: part.text)
            }
        } else if !parts.isEmpty {
            let words = SubtitleWord.split(parts)
            WordFlow {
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
private struct HeaderLink: View {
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

struct DetailHeaderView: View {
    let header: DetailHeader
    let tracks: [TrackRow]
    let page: PageModel

    @Environment(\.pageLayout) private var layout
    @Environment(RootModel.self) private var root

    @ScaledMetric(relativeTo: .title) private var subtitleSize = 24.0
    @ScaledMetric(relativeTo: .body) private var buttonSide = 36.0

    static func artworkSide(isWide: Bool) -> CGFloat { isWide ? 270 : 190 }

    var body: some View {
        let side = Self.artworkSide(isWide: layout.isWide)
        HStack(alignment: .center, spacing: 32) {
            ArtworkView(header.artwork, side: side, cornerRadius: 6)
                .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 0)
                Text(verbatim: header.title)
                    .font(.largeTitle.bold())
                    .lineLimit(3)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                HeaderSubtitle(parts: header.subtitleParts)
                    .font(.system(size: subtitleSize))
                    .lineLimit(2)
                if let caption = header.caption {
                    Text(verbatim: caption).font(.callout.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 5)
                }
                if let description = header.description {
                    Text(verbatim: description)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .padding(.top, 10)
                        .help(description)
                }
                Spacer(minLength: 12)
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Al menos lo que la carátula: con el texto grande, la cabecera crece en vez de cortarlo.
            .frame(minHeight: side)
        }
        .padding(.horizontal, PageLayout.detailMargin)
        .padding(.bottom, 26)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button { root.source.playAll(in: page.route, shuffled: true) } label: {
                Image(systemName: "shuffle").font(.body.weight(.semibold)).frame(width: buttonSide, height: buttonSide).contentShape(.circle)
            }
            .buttonStyle(.plain)
            .background(.quaternary, in: .circle)
            .help(L10n.shuffle.text)
            .accessibilityLabel(L10n.shuffle.text)
            Button { root.source.playAll(in: page.route, shuffled: false) } label: {
                Label { Text(verbatim: L10n.play.text) } icon: { Image(systemName: "play.fill") }
                    .labelStyle(.titleAndIcon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.background)
                    .padding(.horizontal, 14)
                    .frame(minWidth: 130, minHeight: buttonSide)
                    .background(.primary, in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
        }
        .disabled(!tracks.contains(where: \.isPlayable))
    }
}
