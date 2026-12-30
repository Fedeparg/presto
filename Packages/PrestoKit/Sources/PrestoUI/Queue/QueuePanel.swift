import SwiftUI

/// Muestra u oculta el panel sobre la parte derecha de la página, sin cambiar su tamaño:
/// así abrirlo no obliga a recolocar ni repintar lo que hay debajo.
struct QueuePanelOverlay: View {
    let player: PlayerBarModel
    let root: RootModel

    var body: some View {
        let isVisible = root.isQueueVisible
        ZStack {
            if root.isQueueLoaded {
                QueuePanel(player: player, isVisible: isVisible)
                    // Entra entero: lo que cambie dentro mientras tanto va con el panel.
                    .geometryGroup()
                    // Cerrado sigue creado un rato, transparente.
                    .opacity(isVisible ? 1 : 0)
                    .allowsHitTesting(isVisible)
                    .accessibilityHidden(!isVisible)
                    .onChange(of: isVisible, initial: true) { if isVisible { root.queueAppeared() } }
                    .transition(.opacity)
            }
        }
        .animation(PlayerMotion.panel, value: isVisible)
    }
}

/// Cola de reproducción: «a continuación» y, subiendo, el historial.
struct QueuePanel: View {
    let player: PlayerBarModel
    let isVisible: Bool

    @State private var isShowingHistory = false

    static let width: CGFloat = 270

    var body: some View {
        VStack(spacing: 0) {
            QueueHeader(player: player, isShowingHistory: isShowingHistory)
            Divider()
            QueueList(player: player, isVisible: isVisible, isShowingHistory: $isShowingHistory)
        }
        .frame(width: Self.width)
        .background(alignment: .leading) { Rectangle().fill(.separator).frame(width: 0.5).ignoresSafeArea() }
        .panelMaterial()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.queue.text)
    }
}

/// La lista del sistema: de ella salen la selección, el teclado, el arrastre para reordenar y el
/// deslizar para quitar.
private struct QueueList: View {
    let player: PlayerBarModel
    let isVisible: Bool
    @Binding var isShowingHistory: Bool

    @State private var selection = QueueSelection()
    /// No se pinta: fuera del estado de la vista, el scroll no la recalcula.
    @State private var scroll = Scroll()
    @ScaledMetric(relativeTo: .body) private var rowHeight = QueueRow.height
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private final class Scroll { var viewport = QueueViewport() }

    var body: some View {
        let _ = BodyCount.add("QueueList")
        let queue = player.queue
        // Las filas que `List` conserva mientras todo cambia a su alrededor (otra cola, o la misma
        // barajada) hacen que toque su tabla dentro de un aviso de la propia tabla: el sistema avisa de
        // una «reentrant operation», que en el futuro será un cierre. De ahí el `id` del título y que
        // «a continuación» cuelgue del número de `queueArrangement`: en esos casos son filas nuevas.
        // Poner ese número como `id` de la lista o del `ForEach` no vale: con 2.000 entradas da el
        // aviso igual, o deja la app parada. Barajando miles de entradas sale a veces de todos modos:
        // es la propia tabla, que se llama a sí misma al calcular alturas.
        ScrollViewReader { reader in
            List(selection: $selection.entry) {
                if !queue.history.isEmpty {
                    ForEach(queue.history) { QueueRow(entry: $0, isPast: true, player: player, selection: selection) }
                    Text(verbatim: L10n.queue.text)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .frame(height: rowHeight)
                        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
                        .listRowSeparator(.hidden)
                        .selectionDisabled()
                        .id("titulo-\(queue.history.count)-\(player.queueArrangement)")
                }
                ForEach([player.queueArrangement], id: \.self) { _ in
                    ForEach(queue.upcoming) { QueueRow(entry: $0, isPast: false, player: player, selection: selection) }
                        .onMove(perform: player.actions.moveEntry == nil ? nil : { player.moveUpcoming(from: $0, to: $1) })
                        .onDelete(perform: player.actions.removeEntry == nil ? nil : { player.removeUpcoming(at: $0) })
                }
            }
            .environment(\.defaultMinListRowHeight, rowHeight)
            .scrollContentBackground(.hidden)
            .safeAreaPadding(.bottom, PageLayout.playerClearance)
            .contextMenu(forSelectionType: QueueEntry.ID.self) { ids in
                if let id = ids.first { QueueEntryMenu(id: id, player: player) }
            } primaryAction: { ids in
                if let id = ids.first { player.playEntry(id) }
            }
            .onDeleteCommand {
                guard let entry = selection.entry else { return }
                withAnimation(PlayerMotion.control) { selection.entry = player.removeEntryAndSelectNext(entry) }
            }
            .onScrollGeometryChange(for: QueueViewport.self) { [rowHeight] in QueueViewport(offset: $0.contentOffset.y + $0.contentInsets.top, rowHeight: rowHeight) } action: { _, new in
                scroll.viewport = new
                updateHeader()
            }
            .onChange(of: player.queue) { old, new in
                if new.isRearrangement(of: old) {
                    if let first = new.upcoming.first { reader.scrollTo(first.id, anchor: .top) }
                } else if isVisible, let entry = scroll.viewport.anchor(from: old, to: new) {
                    withAnimation(reduceMotion ? nil : PlayerMotion.panel) { reader.scrollTo(entry, anchor: .top) }
                }
                updateHeader()
            }
            .onChange(of: isVisible, initial: true) {
                // Se abre siempre por lo siguiente y sin nada elegido.
                guard isVisible else { return }
                selection.entry = nil
                if let first = player.queue.upcoming.first { reader.scrollTo(first.id, anchor: .top) }
            }
        }
        .overlay {
            if queue.upcoming.isEmpty, queue.history.isEmpty {
                Text(verbatim: L10n.queueEmpty.text).foregroundStyle(.secondary)
            }
        }
    }

    private func updateHeader() {
        let isHistory = scroll.viewport.isShowingHistory(of: player.queue)
        if isHistory != isShowingHistory { isShowingHistory = isHistory }
    }
}

/// Entrada elegida. Aparte del estado de la lista: al cambiar solo se repintan las filas a la vista.
@MainActor
@Observable
final class QueueSelection {
    var entry: QueueEntry.ID?
}

/// Título fijo del panel. Mientras se mira el historial, lo dice.
private struct QueueHeader: View {
    let player: PlayerBarModel
    let isShowingHistory: Bool

    var body: some View {
        let sourceTitle = player.queue.sourceTitle
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: (isShowingHistory ? L10n.history : .queue).text)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if let sourceTitle, !isShowingHistory {
                    Text(verbatim: L10n.queueFrom.text(sourceTitle)).font(.callout).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            if player.actions.clearUpcoming != nil {
                Button(L10n.clearQueue.text) { withAnimation(PlayerMotion.control) { player.clearUpcoming() } }
                    .buttonStyle(.link)
                    .disabled(player.queue.upcoming.isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 48)
    }
}
