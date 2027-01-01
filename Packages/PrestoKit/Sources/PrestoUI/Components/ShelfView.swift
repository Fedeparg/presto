import SwiftUI

/// Tarjetas con título, en una fila horizontal o en rejilla. Su altura se calcula de antemano.
struct ShelfView: View {
    let shelf: Shelf
    let page: PageModel
    var margin = PageLayout.margin

    @Environment(\.pageLayout) private var layout
    @Environment(\.textScale) private var textScale
    @FocusState private var focusedItem: String?
    /// Tarjeta a la que se va con las flechas, hasta que recibe el foco.
    @State private var target: Int?

    /// Entre el título y las tarjetas. La fila sube justo hasta él, sin taparlo.
    private static let gap: CGFloat = 10

    var body: some View {
        let _ = BodyCount.add("ShelfView")
        let items = uniqueItems(shelf.items)
        VStack(alignment: .leading, spacing: Self.gap) {
            header.padding(.horizontal, margin)
            if shelf.isLoading { SkeletonRow(size: itemSize, spacing: spacing, count: visibleItems + 1).padding(.leading, margin) } else if shelf.style.isGrid { grid(items) } else { row(items) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(shelf.title)
    }

    private func row(_ items: [UniqueItem<MediaCard>]) -> some View {
        HorizontalScroller(id: shelf.id, page: page, step: itemSize.width + spacing, visible: visibleItems, height: itemSize.height, overhang: Self.gap, revealed: target) {
            LazyHStack(alignment: .top, spacing: spacing) {
                ForEach(items) { cell($0) }
            }
            .padding(.horizontal, margin)
        }
        // Con el teclado en una tarjeta, las flechas pasan a la de al lado.
        .modifier(CardArrows(items: items, columns: items.count, focused: $focusedItem, target: $target))
    }

    private func grid(_ items: [UniqueItem<MediaCard>]) -> some View {
        let columns = gridLayout.columns
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(itemSize.width), spacing: spacing, alignment: .topLeading), count: columns), alignment: .leading, spacing: PageLayout.minimumSpacing) {
            ForEach(items) { cell($0) }
        }
        .padding(.horizontal, margin)
        .modifier(CardArrows(items: items, columns: columns, focused: $focusedItem, target: $target))
    }

    private func cell(_ item: UniqueItem<MediaCard>) -> some View {
        Group {
            switch shelf.style {
            case .cards: MediaCardView(card: shelf.isOfVideos ? item.value : item.value.inMixedRow, side: itemSize.width)
            case .largeCards: LargeCardView(card: item.value, size: itemSize)
            case .tiles: TileCardView(card: item.value, size: itemSize)
            case .compact: CompactCardView(card: item.value, size: itemSize)
            case .concerts: ConcertCardView(card: item.value, concert: item.value.concert ?? ConcertSummary(), side: layout.cardSide)
            }
        }
        .focused($focusedItem, equals: item.id)
        .modifier(CardFavoriteLoad(card: item.value, index: item.index, cards: shelf.items))
    }

    /// Se sabe sin medir ninguna tarjeta: la carátula más el texto, que es lo que crece al ampliarlo.
    private var itemSize: CGSize {
        switch shelf.style {
        case .cards where shelf.isOfVideos:
            CGSize(width: layout.videoWidth, height: MediaCardView.height(side: MediaCard.Shape.wide.size(width: layout.videoWidth).height, textScale: textScale))
        case .cards: CGSize(width: layout.cardSide, height: MediaCardView.height(side: layout.cardSide, textScale: textScale))
        case .concerts: CGSize(width: layout.cardSide, height: ConcertCardView.height(side: layout.cardSide, textScale: textScale))
        case .largeCards: CGSize(width: layout.largeCardWidth, height: layout.largeCardHeight)
        case .tiles: CGSize(width: gridLayout.side, height: TileCardView.height(width: gridLayout.side))
        case .compact: CGSize(width: gridLayout.side, height: (CompactCardView.height * (1 + (textScale - 1) / 2)).rounded())
        }
    }

    private var gridLayout: PageLayout.Grid {
        shelf.style == .compact ? layout.grid(minimum: 220, most: 3, margin: margin, textScale: textScale) : layout.categoryGrid(margin: margin, textScale: textScale)
    }

    private var spacing: CGFloat {
        switch shelf.style {
        case .cards where shelf.isOfVideos: layout.videoSpacing
        case .cards, .concerts: layout.cardSpacing
        case .largeCards: layout.largeCardSpacing
        case .tiles, .compact: gridLayout.spacing
        }
    }

    /// Tarjetas enteras que caben en `PageLayout`.
    private var visibleItems: Int { max(1, Int((layout.width - margin - PageLayout.peek + spacing) / (itemSize.width + spacing))) }

    private var header: some View {
        VStack(alignment: .leading, spacing: 1) {
            SectionTitle(title: shelf.title, seeAll: shelf.seeAll)
            if let subtitle = shelf.subtitle {
                Text(verbatim: subtitle).prestoFont(.callout).foregroundStyle(PageInk.secondary).prestoLineLimit(1)
            }
        }
    }
}

/// Las flechas entre las tarjetas de una fila o de una rejilla. Con el teclado en una, pasan a la de al lado; si
/// allí no hay ninguna, no hacen nada y la página se desplaza.
struct CardArrows: ViewModifier {
    let items: [UniqueItem<MediaCard>]
    let columns: Int
    let focused: FocusState<String?>.Binding
    /// A cuál se va, hasta que recibe el foco.
    @Binding var target: Int?

    func body(content: Content) -> some View {
        content
            .onMoveCommand { direction in
                guard let index = target ?? items.firstIndex(where: { $0.id == focused.wrappedValue }) else { return }
                target = KeyboardStep.target(from: index, direction, columns: columns, count: items.count)
            }
            .onChange(of: target) { _, index in
                guard let index, items.indices.contains(index) else { return }
                // Un momento después: si estaba fuera de la vista, aún no existe.
                Task {
                    focused.wrappedValue = items[index].id
                    target = nil
                }
            }
    }
}

/// Título de una fila. Si hay más de lo que se ve, pulsarlo lleva a la lista entera.
struct SectionTitle: View {
    let title: String
    var seeAll: Route?
    var font = Font.title3.weight(.semibold)
    /// Cómo se abre. `nil`: como cualquier página.
    var open: ((Route) -> Void)?

    @Environment(RootModel.self) private var root

    var body: some View {
        if let seeAll {
            Button { if let open { open(seeAll) } else { root.open(seeAll) } } label: {
                HStack(spacing: 5) {
                    label
                    Image(systemName: "chevron.right").prestoFont(.subheadline.bold()).foregroundStyle(PageInk.secondary)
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
        Text(verbatim: title).foregroundStyle(PageInk.primary).prestoFont(font).minimumScaleFactor(0.7).prestoLineLimit(1).accessibilityAddTraits(.isHeader)
    }
}
