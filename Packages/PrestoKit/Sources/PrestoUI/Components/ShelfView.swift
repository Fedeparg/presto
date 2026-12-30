import SwiftUI

/// Fila horizontal de tarjetas con título. Su altura se calcula de antemano.
struct ShelfView: View {
    let shelf: Shelf
    let page: PageModel
    var margin = PageLayout.margin

    @Environment(\.pageLayout) private var layout
    @Environment(\.textScale) private var textScale
    @Environment(RootModel.self) private var root
    @FocusState private var focusedItem: String?

    var body: some View {
        let _ = BodyCount.add("ShelfView")
        let items = uniqueItems(shelf.items)
        VStack(alignment: .leading, spacing: 10) {
            header.padding(.horizontal, margin)
            ShelfScroller(shelf: shelf, page: page, margin: margin, itemWidth: itemSize.width, spacing: spacing, height: rowHeight) { direction in
                // Con el teclado en una tarjeta, las flechas pasan a la de al lado.
                guard let index = items.firstIndex(where: { $0.id == focusedItem }),
                      let target = KeyboardStep.target(from: index, direction, columns: items.count, count: items.count) else { return nil }
                // Un momento después: si estaba fuera de la vista, aún no existe.
                Task { focusedItem = items[target].id }
                return target
            } content: {
                ForEach(items) { item in
                    Group {
                        switch shelf.style {
                        case .cards: MediaCardView(card: item.value, side: layout.cardSide)
                        case .largeCards: LargeCardView(card: item.value, size: itemSize)
                        }
                    }
                    .focused($focusedItem, equals: item.id)
                }
                .padding(.horizontal, margin)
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

/// Scroll horizontal que recuerda su posición y enseña flechas al pasar el ratón.
private struct ShelfScroller<Content: View>: View {
    let shelf: Shelf
    let page: PageModel
    let margin: CGFloat
    let itemWidth: CGFloat
    let spacing: CGFloat
    let height: CGFloat
    /// Mueve el foco y devuelve la tarjeta que lo recibe.
    let move: (MoveCommandDirection) -> Int?
    let content: Content

    @State private var position: ScrollPosition
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var edges = Edges(canGoLeft: false, canGoRight: false)

    private struct Edges: Equatable { var canGoLeft: Bool; var canGoRight: Bool }

    init(shelf: Shelf, page: PageModel, margin: CGFloat, itemWidth: CGFloat, spacing: CGFloat, height: CGFloat, move: @escaping (MoveCommandDirection) -> Int?, @ViewBuilder content: () -> Content) {
        self.shelf = shelf
        self.page = page
        self.margin = margin
        self.itemWidth = itemWidth
        self.spacing = spacing
        self.height = height
        self.move = move
        self.content = content()
        let offset = page.shelfOffsets[shelf.id] ?? 0
        _position = State(initialValue: offset > 0 ? ScrollPosition(x: offset) : ScrollPosition())
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: spacing) { content }
                .padding(.horizontal, margin)
        }
        .scrollIndicators(.never)
        .scrollPosition($position)
        .frame(height: height)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x } action: { _, offset in
            page.shelfOffsets[shelf.id] = offset
            MotionSettings.shared.scrolled()
        }
        .onScrollGeometryChange(for: Edges.self) { geometry in
            Edges(canGoLeft: geometry.contentOffset.x > 1, canGoRight: geometry.contentOffset.x < geometry.contentSize.width - geometry.containerSize.width - 1)
        } action: { _, new in edges = new }
        .overlay(alignment: .leading) { arrow(.scrollLeft, symbol: "chevron.compact.left", direction: -1, isVisible: edges.canGoLeft) }
        .overlay(alignment: .trailing) { arrow(.scrollRight, symbol: "chevron.compact.right", direction: 1, isVisible: edges.canGoRight) }
        .onHover { isHovering = $0 }
        .onMoveCommand { if let index = move($0) { reveal(index) } }
    }

    private func reveal(_ index: Int) {
        let current = page.shelfOffsets[shelf.id] ?? 0
        let target = KeyboardStep.offset(revealing: index, from: current, step: itemWidth + spacing, itemWidth: itemWidth, visibleWidth: page.viewportWidth - 2 * margin)
        guard target != current else { return }
        withAnimation(Motion.scroll(reduceMotion: reduceMotion)) { position.scrollTo(x: target) }
    }

    private func arrow(_ label: L10n, symbol: String, direction: CGFloat, isVisible: Bool) -> some View {
        ZStack {
            if isHovering && isVisible {
                Button { scroll(direction) } label: {
                    Image(systemName: symbol).font(.largeTitle).frame(height: 44)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.roundedRectangle(radius: 10))
                .padding(.horizontal, 6)
                .accessibilityLabel(label.text)
                .transition(.opacity)
            }
        }
        .animation(Motion.appear, value: isHovering && isVisible)
    }

    /// Avanza tantas tarjetas enteras como caben en `PageLayout`.
    private func scroll(_ direction: CGFloat) {
        let step = itemWidth + spacing
        let current = page.shelfOffsets[shelf.id] ?? 0
        let visible = max(1, ((page.viewportWidth - margin - PageLayout.peek + spacing) / step).rounded(.down))
        let target = max(0, ((current / step).rounded() + direction * visible) * step)
        withAnimation(Motion.scroll(reduceMotion: reduceMotion)) { position.scrollTo(x: target) }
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
