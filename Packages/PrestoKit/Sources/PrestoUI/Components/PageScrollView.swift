import SwiftUI

/// Scroll vertical de una página. Al volver a crearse aparece donde se dejó.
struct PageScrollView<Content: View>: View {
    let page: PageModel
    let content: Content

    @State private var position: ScrollPosition
    @State private var isTracking: Bool
    @PlayerClearance private var playerClearance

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
        .contentMargins(.bottom, playerClearance, for: .scrollContent)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
            // Las primeras medidas llegan antes de recuperar la posición y la pisarían.
            if isTracking { page.scrollOffset = max(0, offset) }
            MotionSettings.shared.scrolled()
        }
        .onAppear {
            if !isTracking { AfterCommit.run { isTracking = true } }
        }
    }
}

/// Título grande de la página.
struct PageTitle: View {
    let title: String

    @Environment(\.hidesPageTitle) private var isHidden

    var body: some View {
        if !isHidden {
            Text(verbatim: title)
                // Como el de Música: más grande que `.largeTitle`, que en macOS se queda en 26 puntos.
                .prestoFont(.system(size: 34, weight: .bold))
                .prestoLineLimit(1)
                .frame(minHeight: 41)
                .padding(.horizontal, PageLayout.margin)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

extension EnvironmentValues {
    /// La página va dentro de otra que ya enseña su título: las categorías, en Buscar.
    @Entry var hidesPageTitle = false
}
