import SwiftUI

/// Fila horizontal de tarjetas con título. Su altura se calcula de antemano.
struct ShelfView: View {
    let shelf: Shelf
    let page: PageModel
    var margin = PageLayout.margin

    @Environment(\.pageLayout) private var layout
    @Environment(RootModel.self) private var root

    var body: some View {
        let _ = BodyCount.add("ShelfView")
        VStack(alignment: .leading, spacing: 10) {
            header.padding(.horizontal, margin)
            ShelfScroller(shelf: shelf, page: page, margin: margin, itemWidth: itemSize.width, spacing: spacing, height: rowHeight) {
                ForEach(uniqueItems(shelf.items)) { item in
                    switch shelf.style {
                    case .cards: MediaCardView(card: item.value, side: layout.cardSide)
                    case .largeCards: LargeCardView(card: item.value, size: itemSize)
                    }
                }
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

    @ViewBuilder private var header: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let route = shelf.seeAll {
                Button { root.open(route) } label: {
                    HStack(spacing: 5) {
                        title
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { root.prefetcher.hover(route, isInside: $0) }
                // Cabecera y no botón, para poder saltar de sección en sección: en macOS solo se anuncia
                // un papel, y el de botón ganaba. La acción y la pista se conservan.
                .accessibilityRemoveTraits(.isButton)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHint(L10n.searchSeeAll.text)
            } else {
                title
            }
            if let subtitle = shelf.subtitle {
                Text(verbatim: subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private var title: some View {
        Text(verbatim: shelf.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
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
    let content: Content

    @State private var position: ScrollPosition
    @State private var isHovering = false
    @State private var edges = Edges(canGoLeft: false, canGoRight: false)

    private struct Edges: Equatable { var canGoLeft: Bool; var canGoRight: Bool }

    init(shelf: Shelf, page: PageModel, margin: CGFloat, itemWidth: CGFloat, spacing: CGFloat, height: CGFloat, @ViewBuilder content: () -> Content) {
        self.shelf = shelf
        self.page = page
        self.margin = margin
        self.itemWidth = itemWidth
        self.spacing = spacing
        self.height = height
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
        }
        .onScrollGeometryChange(for: Edges.self) { geometry in
            Edges(canGoLeft: geometry.contentOffset.x > 1, canGoRight: geometry.contentOffset.x < geometry.contentSize.width - geometry.containerSize.width - 1)
        } action: { _, new in edges = new }
        .overlay(alignment: .leading) { arrow(.scrollLeft, symbol: "chevron.compact.left", direction: -1, isVisible: edges.canGoLeft) }
        .overlay(alignment: .trailing) { arrow(.scrollRight, symbol: "chevron.compact.right", direction: 1, isVisible: edges.canGoRight) }
        .onHover { isHovering = $0 }
    }

    @ViewBuilder private func arrow(_ label: L10n, symbol: String, direction: CGFloat, isVisible: Bool) -> some View {
        if isHovering && isVisible {
            Button { scroll(direction) } label: {
                Image(systemName: symbol)
                    .font(.system(size: 26))
                    .frame(width: 27, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .floatingGlass(.rect(cornerRadius: 10), isInteractive: true)
            .padding(.horizontal, 6)
            .accessibilityLabel(label.text)
        }
    }

    /// Avanza tantas tarjetas enteras como caben en `PageLayout`.
    private func scroll(_ direction: CGFloat) {
        let step = itemWidth + spacing
        let current = page.shelfOffsets[shelf.id] ?? 0
        let visible = max(1, ((page.viewportWidth - margin - PageLayout.peek + spacing) / step).rounded(.down))
        let target = max(0, ((current / step).rounded() + direction * visible) * step)
        withAnimation(.smooth(duration: 0.35)) { position.scrollTo(x: target) }
    }
}
