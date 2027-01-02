import SwiftUI

/// Scroll horizontal que recuerda su posición y enseña flechas al pasar el ratón. Es el único de la app: las
/// estanterías de tarjetas y lo destacado de un artista.
struct HorizontalScroller<Content: View>: View {
    /// Con qué nombre se guarda su posición en la página.
    let id: String
    let page: PageModel
    /// De una tarjeta o columna a la siguiente.
    let step: CGFloat
    /// Cuántas enteras se ven a la vez: lo que avanzan las flechas.
    let visible: Int
    let height: CGFloat
    /// Lo que puede sobresalir por arriba y por abajo lo que lleva dentro sin que la fila lo corte: el aro del foco y la
    /// sombra de una tarjeta. No cambia lo que ocupa.
    var overhang: CGFloat = 0
    /// Al soltar se queda siempre al principio de una columna.
    var snaps = false
    /// Columna que tiene que verse; al cambiar, se desplaza lo justo.
    var revealed: Int?
    let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position: ScrollPosition
    @State private var isHovering = false
    @State private var edges = Edges(canGoLeft: false, canGoRight: false)

    /// Adónde se ha pedido ir y aún no se ha llegado.
    @State private var pending: CGFloat?

    private struct Edges: Equatable { var canGoLeft: Bool; var canGoRight: Bool }

    init(id: String, page: PageModel, step: CGFloat, visible: Int, height: CGFloat, overhang: CGFloat = 0, snaps: Bool = false, revealed: Int? = nil, @ViewBuilder content: () -> Content) {
        self.id = id
        self.page = page
        self.step = step
        self.visible = visible
        self.height = height
        self.overhang = overhang
        self.snaps = snaps
        self.revealed = revealed
        self.content = content()
        let offset = page.shelfOffsets[id] ?? 0
        _position = State(initialValue: offset > 0 ? ScrollPosition(x: offset) : ScrollPosition())
    }

    var body: some View {
        ScrollView(.horizontal) { content.padding(.vertical, overhang) }
            .scrollIndicators(.never)
            .scrollPosition($position)
            .onChange(of: page.rewinds) {
                pending = nil
                position.scrollTo(edge: .leading)
            }
            .scrollTargetBehavior(StepSnapping(step: snaps ? step : nil))
            .frame(height: height + 2 * overhang)
            .onScrollGeometryChange(for: CGFloat.self) { $0.scrolledX } action: { _, offset in
                page.shelfOffsets[id] = offset
                MotionSettings.shared.scrolled()
            }
            .onScrollGeometryChange(for: Edges.self) { geometry in
                Edges(canGoLeft: geometry.scrolledX > 1, canGoRight: geometry.contentOffset.x < geometry.contentSize.width - geometry.containerSize.width - 1)
            } action: { _, new in edges = new }
            .onScrollPhaseChange { _, phase in
                switch phase {
                case .idle:
                    // Una orden que llega cuando el desplazamiento anterior está acabando se pierde, y
                    // con las flechas del teclado pasa a menudo: se repite, una vez.
                    guard let target = pending else { return }
                    pending = nil
                    if abs((page.shelfOffsets[id] ?? 0) - target) > 1 { scroll(to: target) }
                case .tracking, .interacting: pending = nil
                default: break
                }
            }
            .overlay(alignment: .leading) { arrow(.scrollLeft, symbol: "chevron.compact.left", direction: -1, isVisible: edges.canGoLeft) }
            .overlay(alignment: .trailing) { arrow(.scrollRight, symbol: "chevron.compact.right", direction: 1, isVisible: edges.canGoRight) }
            .onRestingHover { isHovering = $0 }
            .onChange(of: revealed) { _, column in
                guard let column, let first = ScrollSteps.first(toReveal: column, first: first, visible: visible) else { return }
                scroll(to: first)
            }
            .padding(.vertical, -overhang)
    }

    private func arrow(_ label: L10n, symbol: String, direction: Int, isVisible: Bool) -> some View {
        ZStack {
            if isHovering && isVisible {
                Button { scroll(to: first + direction * visible) } label: {
                    Image(systemName: symbol).font(.largeTitle).frame(height: 44)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.roundedRectangle(radius: 10))
                .padding(.horizontal, 6)
                .accessibilityLabel(label.text)
            }
        }
    }

    /// La primera columna a la vista.
    private var first: Int { Int(((page.shelfOffsets[id] ?? 0) / step).rounded()) }

    private func scroll(to column: Int) {
        let target = max(0, CGFloat(column) * step)
        scroll(to: target)
        pending = target
    }

    private func scroll(to target: CGFloat) {
        withAnimation(Motion.scroll(reduceMotion: reduceMotion)) { position.scrollTo(x: target) }
    }
}

extension ScrollGeometry {
    /// Cuánto se ha desplazado. El contenido pasa por debajo de la barra lateral, así que al principio
    /// `contentOffset` no es cero, sino menos el ancho de la barra; `ScrollPosition` cuenta desde ahí.
    var scrolledX: CGFloat { contentOffset.x + contentInsets.leading }
}

/// Cuentas del desplazamiento por columnas.
enum ScrollSteps {
    /// Qué columna tiene que quedar la primera para que se vea esta. `nil` si ya se ve.
    static func first(toReveal column: Int, first: Int, visible: Int) -> Int? {
        if column < first { return column }
        return column >= first + visible ? column - visible + 1 : nil
    }

    static func snapped(_ offset: CGFloat, step: CGFloat) -> CGFloat { (offset / step).rounded() * step }
}

/// El desplazamiento termina al principio de una columna. `nil`: donde acabe.
private struct StepSnapping: ScrollTargetBehavior {
    let step: CGFloat?

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        guard let step, step > 0 else { return }
        // Al final del todo se queda ahí, aunque no caiga al principio de una columna.
        let end = context.contentSize.width - context.containerSize.width
        if target.rect.minX < end - 1 { target.rect.origin.x = min(ScrollSteps.snapped(target.rect.minX, step: step), end) }
    }
}
