import SwiftUI

/// Scroll vertical de una página. Al volver a crearse aparece donde se dejó.
struct PageScrollView<Content: View>: View {
    let page: PageModel
    let content: Content

    @State private var position: ScrollPosition
    @State private var isTracking: Bool

    init(page: PageModel, @ViewBuilder content: () -> Content) {
        self.page = page
        self.content = content()
        let offset = page.scrollOffset
        _position = State(initialValue: offset > 0 ? ScrollPosition(y: offset) : ScrollPosition())
        _isTracking = State(initialValue: offset <= 0)
    }

    var body: some View {
        ScrollView(.vertical) {
            content
        }
        .contentMargins(.bottom, PageLayout.playerClearance, for: .scrollContent)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
            // Las primeras medidas llegan antes de recuperar la posición y la pisarían.
            if isTracking { page.scrollOffset = max(0, offset) }
        }
        .onAppear {
            if !isTracking { AfterCommit.run { isTracking = true } }
        }
        .onChange(of: page.restartCount) { position.scrollTo(edge: .top) }
    }
}

/// Título grande de la página.
struct PageTitle: View {
    let title: String

    var body: some View {
        Text(verbatim: title)
            .font(.system(size: 34, weight: .bold))
            .lineLimit(1)
            .frame(height: 41)
            .padding(.horizontal, PageLayout.margin)
            .accessibilityAddTraits(.isHeader)
    }
}
