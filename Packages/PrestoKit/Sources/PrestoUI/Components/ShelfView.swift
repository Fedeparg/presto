import SwiftUI

/// Fila horizontal de tarjetas con título. Su altura se calcula de antemano.
struct ShelfView: View {
    let shelf: Shelf
    let page: PageModel
    var margin = PageLayout.margin

    @Environment(\.pageLayout) private var layout
    @Environment(\.textScale) private var textScale
    @FocusState private var focusedItem: String?
    /// Tarjeta a la que se va con las flechas, hasta que recibe el foco.
    @State private var target: Int?

    var body: some View {
        let _ = BodyCount.add("ShelfView")
        let items = uniqueItems(shelf.items)
        VStack(alignment: .leading, spacing: 10) {
            header.padding(.horizontal, margin)
            HorizontalScroller(id: shelf.id, page: page, step: itemSize.width + spacing, visible: visibleItems, height: rowHeight, revealed: target) {
                LazyHStack(alignment: .top, spacing: spacing) {
                    ForEach(items) { item in
                        Group {
                            switch shelf.style {
                            case .cards: MediaCardView(card: item.value, side: layout.cardSide)
                            case .largeCards: LargeCardView(card: item.value, size: itemSize)
                            }
                        }
                        .focused($focusedItem, equals: item.id)
                        .modifier(CardFavoriteLoad(card: item.value, index: item.index, cards: shelf.items))
                    }
                }
                .padding(.horizontal, margin)
            }
            // Con el teclado en una tarjeta, las flechas pasan a la de al lado.
            .onMoveCommand { direction in
                guard let index = target ?? items.firstIndex(where: { $0.id == focusedItem }) else { return }
                target = KeyboardStep.target(from: index, direction, columns: items.count, count: items.count)
            }
            .onChange(of: target) { _, index in
                guard let index, items.indices.contains(index) else { return }
                // Un momento después: si estaba fuera de la vista, aún no existe.
                Task {
                    focusedItem = items[index].id
                    target = nil
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(shelf.title)
    }

    private var itemSize: CGSize {
        switch shelf.style {
        case .cards: CGSize(width: layout.cardSide, height: layout.cardSide)
        case .largeCards: CGSize(width: layout.largeCardWidth, height: layout.largeCardHeight)
        }
    }

    private var spacing: CGFloat { shelf.style == .cards ? layout.cardSpacing : layout.largeCardSpacing }
    /// Se sabe sin medir ninguna tarjeta: la carátula más el texto, que es lo que crece al ampliarlo.
    private var rowHeight: CGFloat {
        switch shelf.style {
        case .cards: layout.cardSide + (MediaCardView.height(side: 0) * textScale).rounded()
        case .largeCards: layout.largeCardHeight
        }
    }

    /// Tarjetas enteras que caben en `PageLayout`.
    private var visibleItems: Int { max(1, Int((layout.width - margin - PageLayout.peek + spacing) / (itemSize.width + spacing))) }

    private var header: some View {
        VStack(alignment: .leading, spacing: 1) {
            SectionTitle(title: shelf.title, seeAll: shelf.seeAll)
            if let subtitle = shelf.subtitle {
                Text(verbatim: subtitle).prestoFont(.callout).foregroundStyle(.secondary).prestoLineLimit(1)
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
                    Image(systemName: "chevron.right").prestoFont(.subheadline.bold()).foregroundStyle(.secondary)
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
        Text(verbatim: title).prestoFont(.title3.weight(.semibold)).minimumScaleFactor(0.7).prestoLineLimit(1).accessibilityAddTraits(.isHeader)
    }
}
