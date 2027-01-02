import SwiftUI

/// Scroll vertical de una página. Al volver a crearse aparece donde se dejó.
struct PageScrollView<Content: View>: View {
    /// Dónde se guarda por dónde va. No se observa: solo se lee al volver a crear la vista.
    let offset: Binding<CGFloat>
    /// When it changes, the page goes back to the top.
    let rewinds: Int
    let content: Content

    @State private var position: ScrollPosition
    @State private var isTracking: Bool
    @PlayerClearance private var playerClearance

    init(page: PageModel, @ViewBuilder content: () -> Content) {
        self.init(offset: Binding { page.scrollOffset } set: { page.scrollOffset = $0 }, rewinds: page.rewinds, content: content)
    }

    init(offset: Binding<CGFloat>, rewinds: Int = 0, @ViewBuilder content: () -> Content) {
        self.offset = offset
        self.rewinds = rewinds
        self.content = content()
        let start = offset.wrappedValue
        _position = State(initialValue: start > 0 ? ScrollPosition(y: start) : ScrollPosition())
        _isTracking = State(initialValue: start <= 0)
    }

    var body: some View {
        ScrollView(.vertical) {
            content.coordinateSpace(.named(PageSpace.name))
        }
        .contentMargins(.bottom, playerClearance, for: .scrollContent)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .scrollPosition($position)
        .onChange(of: rewinds) { position.scrollTo(edge: .top) }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, new in
            // Las primeras medidas llegan antes de recuperar la posición y la pisarían.
            if isTracking { offset.wrappedValue = max(0, new) }
            MotionSettings.shared.scrolled()
        }
        .onAppear {
            if !isTracking { AfterCommit.run { isTracking = true } }
        }
    }
}

/// El contenido de la página, sin contar lo que se ha desplazado.
enum PageSpace {
    static let name = "page"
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
