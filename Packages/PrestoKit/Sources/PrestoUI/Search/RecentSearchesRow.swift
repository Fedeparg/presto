import SwiftUI

/// Lo último que se ha abierto desde Buscar, encima de las categorías, como en Música. Sin nada, no ocupa sitio.
struct RecentSearchesRow: View {
    let recents: RecentSearches
    let isLibrary: Bool
    /// La que recuerda por dónde iba la fila.
    let page: PageModel

    @Environment(RootModel.self) private var root
    @Environment(\.pageLayout) private var layout
    @Environment(\.textScale) private var textScale
    @FocusState private var focusedItem: String?
    @State private var target: Int?
    @State private var isAskingToClear = false

    private static let titleGap: CGFloat = 10

    /// Lo que ocupa, sin medirlo: la silueta de la página le deja el sitio.
    static func height(textScale: CGFloat) -> CGFloat { (19 * textScale).rounded() + titleGap + RecentSearchCard.size(textScale: textScale).height }

    var body: some View {
        let _ = BodyCount.add("RecentSearchesRow")
        let shown = recents.items(inLibrary: isLibrary)
        if !shown.isEmpty {
            let items = uniqueItems(shown.map(\.card)), size = RecentSearchCard.size(textScale: textScale), spacing = PageLayout.recentSpacing
            VStack(alignment: .leading, spacing: Self.titleGap) {
                HStack(spacing: 12) {
                    SectionTitle(title: L10n.searchRecent.text)
                    Spacer(minLength: 0)
                    Button(L10n.searchRecentClear.text) { isAskingToClear = true }
                        .buttonStyle(.plain)
                        .prestoFont(.title3.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel(L10n.searchRecentClearConfirm.text)
                }
                .lineLimit(1)
                .frame(height: (19 * textScale).rounded())
                .padding(.horizontal, PageLayout.margin)
                HorizontalScroller(id: isLibrary ? "recents.library" : "recents", page: page, step: size.width + spacing, visible: max(1, Int((layout.width - PageLayout.margin + spacing) / (size.width + spacing))), height: size.height, overhang: Self.titleGap, revealed: target) {
                    LazyHStack(spacing: spacing) {
                        ForEach(items) { item in
                            RecentSearchCard(card: item.value, size: size) { root.open(shown[item.index]) }
                                .focused($focusedItem, equals: item.id)
                        }
                    }
                    .padding(.horizontal, PageLayout.margin)
                }
                .modifier(CardArrows(items: items, columns: items.count, focused: $focusedItem, target: $target))
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.searchRecent.text)
            // Con las palabras de Música.
            .confirmationDialog(L10n.searchRecentClearTitle.text, isPresented: $isAskingToClear) {
                Button(L10n.searchRecentClearConfirm.text, role: .destructive) { recents.clear(inLibrary: isLibrary) }
            } message: {
                Text(verbatim: L10n.searchRecentClearMessage.text)
            }
        }
    }
}

extension PageLayout {
    static let recentSpacing: CGFloat = 16
}

/// Una ficha ancha: la imagen, qué es y una flecha. Medidas de Música.
private struct RecentSearchCard: View {
    let card: MediaCard
    let size: CGSize
    let open: () -> Void

    @Environment(RootModel.self) private var root

    private static let inset: CGFloat = 14
    private static let artworkSide: CGFloat = 42

    static func size(textScale: CGFloat) -> CGSize {
        CGSize(width: (218 * (1 + (textScale - 1) / 2)).rounded(), height: max(70, (42 * textScale).rounded() + 2 * inset))
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                ArtworkView(card.artwork, side: Self.artworkSide, cornerRadius: 4, isCircle: card.shape == .circle, placeholder: card.shape.placeholder)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(verbatim: card.title).prestoFont(.title3)
                        if card.isExplicit { ExplicitBadge() }
                    }
                    Text(verbatim: card.subtitle ?? "").prestoFont(.callout).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").prestoFont(.callout.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, Self.inset)
            .frame(width: size.width, height: size.height)
            .background(.quaternary, in: .rect(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .contentShape(.focusEffect, .rect(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(CardButtonStyle(isPressed: nil))
        .accessibilityLabel(card.spoken)
        .modifier(LibraryCardMenu(card: card))
        .help(CardHelp.text(card))
        // `help` también es la pista de VoiceOver, que ya ha leído las dos cosas.
        .accessibilityHint("")
        .onHover { if let route = card.route { root.prefetcher.hover(route, isInside: $0) } }
    }
}

/// La fila, donde la enseña la página de categorías.
struct LandingRecents: View {
    let page: PageModel

    @Environment(RootModel.self) private var root

    var body: some View {
        if let recents = root.search.recents { RecentSearchesRow(recents: recents, isLibrary: root.search.isLibraryOnly, page: page) }
    }
}
