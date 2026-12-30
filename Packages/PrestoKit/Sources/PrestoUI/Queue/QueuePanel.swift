import SwiftUI

/// Muestra u oculta el panel sobre la parte derecha de la página, sin cambiar su tamaño:
/// así abrirlo no obliga a recolocar ni repintar lo que hay debajo.
struct QueuePanelOverlay: View {
    let player: PlayerBarModel
    let root: RootModel

    var body: some View {
        if root.isQueueLoaded {
            let isVisible = root.isQueueVisible
            QueuePanel(player: player, isVisible: isVisible)
                .opacity(isVisible ? 1 : 0)
                .allowsHitTesting(isVisible)
                .accessibilityHidden(!isVisible)
                .onChange(of: isVisible, initial: true) { if isVisible { root.queueAppeared() } }
        }
    }
}

/// Cola de reproducción: «a continuación» y, subiendo, el historial.
struct QueuePanel: View {
    let player: PlayerBarModel
    let isVisible: Bool
    @State private var panel: QueuePanelModel

    static let width: CGFloat = 270
    private static let viewport = "queue.viewport"

    init(player: PlayerBarModel, isVisible: Bool) {
        self.player = player
        self.isVisible = isVisible
        _panel = State(initialValue: QueuePanelModel(player: player))
    }

    var body: some View {
        VStack(spacing: 0) {
            QueueHeader(player: player, panel: panel)
            Divider()
            GeometryReader { proxy in
                QueueScroller(panel: panel) {
                    QueueRows(player: player, panel: panel, viewportHeight: proxy.size.height)
                }
                .onChange(of: proxy.size.height, initial: true) { _, height in panel.viewportHeight = height }
            }
        }
        .frame(width: Self.width)
        .background(alignment: .leading) { Rectangle().fill(.separator).frame(width: 0.5).ignoresSafeArea() }
        .panelMaterial()
        .onChange(of: isVisible) { panel.reset() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.queue.text)
    }
}

/// Lleva la posición del scroll. Es una vista aparte porque la posición cambia a cada paso
/// y no debe arrastrar consigo a las filas.
private struct QueueScroller<Content: View>: View {
    let panel: QueuePanelModel
    let content: Content
    @State private var position: ScrollPosition

    init(panel: QueuePanelModel, @ViewBuilder content: () -> Content) {
        self.panel = panel
        self.content = content()
        _position = State(initialValue: ScrollPosition(y: panel.offset))
    }

    var body: some View {
        ScrollView { content }
            .contentMargins(.bottom, PageLayout.playerClearance, for: .scrollContent)
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in panel.scrolled(to: offset) }
            .onChange(of: panel.scrollRequest) { _, request in
                if let request { position.scrollTo(y: request.y) }
            }
            .coordinateSpace(.queueViewport)
    }
}

extension CoordinateSpaceProtocol where Self == NamedCoordinateSpace {
    /// La parte visible de la lista.
    fileprivate static var queueViewport: NamedCoordinateSpace { .named("queue.viewport") }
}

/// Las filas visibles, cada una colocada en su altura. Hace de lista perezosa, pero sin
/// calcular nada sobre las demás: abrir la cola o recorrerla cuesta lo mismo con diez
/// entradas que con diez mil, y el scroll nunca se corrige solo al crecer el historial.
private struct QueueRows: View {
    let player: PlayerBarModel
    let panel: QueuePanelModel
    let viewportHeight: CGFloat

    var body: some View {
        let _ = BodyCount.add("QueueRows")
        let queue = player.queue
        let layout = QueueLayout(queue)
        let rows = panel.renderedRows(layout, viewportHeight: viewportHeight)
        ZStack(alignment: .top) {
            // Una sola lista para las dos secciones: una entrada que pasa de una a otra es la misma vista.
            ForEach(items(queue, rows)) { item in
                QueueRow(entry: item.entry, position: item.position, player: player, panel: panel)
                    .offset(y: layout.top(of: item.position))
            }
            if !queue.history.isEmpty {
                Text(verbatim: L10n.queue.text)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .frame(height: QueueLayout.separatorHeight)
                    .offset(y: layout.historyHeight)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        // Aunque quede poco por sonar, «a continuación» puede subir hasta arriba del todo.
        .frame(height: max(layout.height, layout.upcomingStart + viewportHeight - PageLayout.playerClearance), alignment: .top)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .top) { DraggedRow(panel: panel) }
        .overlay {
            if queue.upcoming.isEmpty, queue.history.isEmpty {
                Text(verbatim: L10n.queueEmpty.text).font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        // Un solo juego de gestos para toda la lista: la fila se deduce de la altura.
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .queueViewport)
                .onChanged { panel.dragMoved(from: $0.startLocation.y, to: $0.location.y) }
                .onEnded { _ in panel.dragEnded() }
        )
        .simultaneousGesture(SpatialTapGesture(count: 2, coordinateSpace: .queueViewport).onEnded { tap in
            if let entry = panel.entry(at: tap.location) { player.playEntry(entry.id) }
        })
        .simultaneousGesture(SpatialTapGesture(coordinateSpace: .queueViewport).onEnded { tap in
            panel.selection = panel.entry(at: tap.location)?.id
        })
        .modifier(QueueKeyboard(player: player, panel: panel))
        .onChange(of: layout) { old, new in panel.queueChanged(from: old, to: new) }
    }

    private struct Item: Identifiable {
        let entry: QueueEntry
        let position: QueueLayout.Position
        var id: QueueEntry.ID { entry.id }
    }

    private func items(_ queue: PlaybackQueue, _ rows: (history: Range<Int>, upcoming: Range<Int>)) -> [Item] {
        rows.history.map { Item(entry: queue.history[$0], position: .history($0)) } + rows.upcoming.map { Item(entry: queue.upcoming[$0], position: .upcoming($0)) }
    }
}

/// Título fijo del panel. Mientras se mira el historial, lo dice.
private struct QueueHeader: View {
    let player: PlayerBarModel
    let panel: QueuePanelModel

    var body: some View {
        let sourceTitle = player.queue.sourceTitle
        let canClear = !player.queue.upcoming.isEmpty
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: (panel.isShowingHistory ? L10n.history : .queue).text)
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if let sourceTitle, !panel.isShowingHistory {
                    Text(verbatim: L10n.queueFrom.text(sourceTitle)).font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            if player.actions.clearUpcoming != nil {
                Button(L10n.clearQueue.text) { player.clearUpcoming() }
                    .buttonStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(canClear ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                    .disabled(!canClear)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
    }
}

/// Teclado del panel: Intro salta a la entrada elegida y Suprimir la quita.
private struct QueueKeyboard: ViewModifier {
    let player: PlayerBarModel
    let panel: QueuePanelModel
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .onKeyPress(.return) {
                guard let selection = panel.selection else { return .ignored }
                player.playEntry(selection)
                return .handled
            }
            // El teclado manda U+007F, que no es lo que SwiftUI llama `.delete`.
            .onKeyPress(keys: ["\u{7F}", .delete, .deleteForward]) { _ in
                guard panel.selection != nil else { return .ignored }
                panel.removeSelection()
                return .handled
            }
            .onChange(of: panel.selection) { _, new in isFocused = new != nil }
    }
}
