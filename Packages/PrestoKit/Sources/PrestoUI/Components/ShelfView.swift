import SwiftUI

/// Fila horizontal de tarjetas con título. Su altura se calcula de antemano.
struct ShelfView: View {
    let shelf: Shelf
    let page: PageModel
    var margin = PageLayout.margin

    @Environment(\.pageLayout) private var layout

    var body: some View {
        let _ = BodyCount.add("ShelfView")
        VStack(alignment: .leading, spacing: 10) {
            header.padding(.horizontal, margin)
            HorizontalScroller(id: shelf.id, page: page, step: itemSize.width + spacing, visible: visibleItems, height: rowHeight) {
                LazyHStack(alignment: .top, spacing: spacing) {
                    ForEach(uniqueItems(shelf.items)) { item in
                        switch shelf.style {
                        case .cards: MediaCardView(card: item.value, side: layout.cardSide)
                        case .largeCards: LargeCardView(card: item.value, size: itemSize)
                        }
                    }
                }
                .padding(.horizontal, margin)
            }
        }
    }

    private var itemSize: CGSize {
        switch shelf.style {
        case .cards: CGSize(width: layout.cardSide, height: layout.cardSide)
        case .largeCards: CGSize(width: layout.largeCardWidth, height: layout.largeCardHeight)
        }
    }

    private var spacing: CGFloat { shelf.style == .cards ? layout.cardSpacing : layout.largeCardSpacing }
    private var rowHeight: CGFloat { shelf.style == .cards ? MediaCardView.height(side: layout.cardSide) : layout.largeCardHeight }

    /// Tarjetas enteras que caben en `PageLayout`.
    private var visibleItems: Int { max(1, Int((layout.width - margin - PageLayout.peek + spacing) / (itemSize.width + spacing))) }

    private var header: some View {
        VStack(alignment: .leading, spacing: 1) {
            SectionTitle(title: shelf.title, seeAll: shelf.seeAll)
            if let subtitle = shelf.subtitle {
                Text(verbatim: subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

/// Título de una fila. Si hay más de lo que se ve, pulsarlo lleva a la lista entera.
struct SectionTitle: View {
    let title: String
    var seeAll: Route?

    @Environment(RootModel.self) private var root

    var body: some View {
        if let seeAll {
            Button { root.open(seeAll) } label: {
                HStack(spacing: 5) {
                    label
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { root.prefetcher.hover(seeAll, isInside: $0) }
            // Cabecera y no botón, para poder saltar de sección en sección: en macOS solo se anuncia
            // un papel, y el de botón ganaba. La acción y la pista se conservan.
            .accessibilityRemoveTraits(.isButton)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint(L10n.searchSeeAll.text)
        } else {
            label
        }
    }

    private var label: some View {
        Text(verbatim: title).font(.title3.weight(.semibold)).minimumScaleFactor(0.7).lineLimit(1).accessibilityAddTraits(.isHeader)
    }
}
