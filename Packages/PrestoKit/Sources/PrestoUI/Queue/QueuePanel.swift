import SwiftUI

/// La cola dentro de la columna lateral del sistema, que pone el ancho, el fondo y la línea de
/// separación. Cerrada, sigue creada un rato para volver a abrirse sin rehacer la lista.
struct QueuePanelOverlay: View {
    let player: PlayerBarModel
    let root: RootModel

    var body: some View {
        let isVisible = root.isQueueVisible || root.leavingPanel == .queue
        ZStack {
            if root.queueMount.isLoaded {
                QueuePanel(player: player, isVisible: isVisible, mount: root.queueMount, root: root)
                    // Cerrado sigue creado un rato, transparente.
                    .opacity(isVisible ? 1 : 0)
                    .allowsHitTesting(isVisible)
                    .accessibilityHidden(!isVisible)
                    .onChange(of: root.isQueueVisible, initial: true) { if root.isQueueVisible { root.queueAppeared() } }
            }
        }
    }
}

/// Cola de reproducción: «a continuación» y, subiendo, el historial.
struct QueuePanel: View {
    let player: PlayerBarModel
    let isVisible: Bool
    /// Quien la quita. Antes, la lista se queda sin filas.
    var mount: QueueMount?
    /// La ventana de la que sale lo que se suelta en ella. `nil` en el minirreproductor, que no tiene páginas.
    var root: RootModel?

    @State private var isShowingHistory = false
    @Environment(\.textScale) private var textScale

    static let width: CGFloat = 270

    var body: some View {
        VStack(spacing: 0) {
            if let toggle = player.actions.toggleAutoplay { AutoplayButton(isOn: player.isAutoplayOn, toggle: toggle) }
            QueueHeader(player: player, isShowingHistory: isShowingHistory)
            Divider()
            HeldQueueList(player: player, isVisible: isVisible, isEmptied: mount?.isEmptied == true, root: root, textScale: textScale, isShowingHistory: $isShowingHistory)
                .onChange(of: mount?.isEmptied) { mount?.emptied() }
        }
        .frame(maxWidth: .infinity)
        .panelMaterial()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.queue.text)
    }
}

/// What the list shows.
private struct ShownQueue: Equatable {
    let queue: QueueDisplay
    /// `PlayerBarModel.queueArrangement` and `queueReplacement`.
    let arrangement: Int, replacement: Int
}

/// The list, with the rows it had while something is being dragged: see `DragHold`.
///
/// Apart from the list, which must not even be evaluated again: that alone makes its table forget where the drop goes.
private struct HeldQueueList: View {
    let player: PlayerBarModel
    let isVisible: Bool
    let isEmptied: Bool
    let root: RootModel?
    let textScale: CGFloat
    @Binding var isShowingHistory: Bool

    /// What there was when the drag in progress began.
    @State private var held: ShownQueue?

    var body: some View {
        // The mini player has no pages: what reaches it comes from the main window.
        let isHeld = (root ?? UIAutomation.root)?.drags.hold.isOn == true
        let current = ShownQueue(queue: player.queue, arrangement: player.queueArrangement, replacement: player.queueReplacement)
        QueueList(
            player: player, shown: isHeld ? held ?? current : current, isVisible: isVisible, isEmptied: isEmptied, root: root, textScale: textScale,
            isShowingHistory: $isShowingHistory
        )
        .onChange(of: isHeld, initial: true) { held = isHeld ? current : nil }
    }
}

/// La lista del sistema: de ella salen la selección, el teclado, el arrastre para reordenar y el
/// deslizar para quitar.
private struct QueueList: View {
    let player: PlayerBarModel
    let shown: ShownQueue
    let isVisible: Bool
    let isEmptied: Bool
    let root: RootModel?
    @Binding var isShowingHistory: Bool

    @State private var selection = QueueSelection()
    /// Lo que ya está en la lista.
    @State private var filled: Filling
    /// No se pinta: fuera del estado de la vista, el scroll no la recalcula.
    @State private var scroll = Scroll()
    private let textScale: CGFloat
    @PlayerClearance private var playerClearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Lo que mide la lista a lo alto.
    @State private var height: CGFloat = 0

    /// Con qué se llenó la lista. Si cambia, se vacía y se vuelve a llenar con filas nuevas.
    private struct Filling: Hashable {
        /// La disposición de la cola.
        let arrangement: Int
        /// Which queue it is, when it is another one.
        let replacement: Int
        /// El tamaño del texto: las filas que no se ven se quedarían con el alto de antes, y `QueueViewport`, que cuenta con
        /// que miden todas igual, creería que se está mirando el historial.
        let textScale: CGFloat
    }

    /// How much of a long queue the list has. What comes next goes in first, and then what has been played: both at once make the
    /// table call itself too. See `QueueDisplay.listLimit`.
    private enum Reach { case nearby, upcoming, all }
    @State private var reach: Reach

    private static func start(of queue: QueueDisplay) -> Reach { queue.isLong ? .nearby : .all }

    private var wanted: Filling { Filling(arrangement: shown.arrangement, replacement: shown.replacement, textScale: textScale) }

    /// What the list shows now.
    private var queue: QueueDisplay {
        // A list about to be filled again starts from what is near.
        switch filled != wanted || isEmptied ? .nearby : reach {
        case .nearby: shown.queue.nearby(isComplete: false)
        case .upcoming: shown.queue.nearby(isComplete: true)
        case .all: shown.queue
        }
    }

    private struct Contents: Equatable {
        let queue: QueueDisplay
        let reach: Reach
    }

    private final class Scroll {
        /// What the list shows now, for what runs later.
        var queue = QueueDisplay()
        var viewport = QueueViewport()
        /// Lo siguiente está arriba, o tiene que estarlo: se acaba de abrir y la lista aún no ha llegado. Sin
        /// nada a continuación, es el final de la lista, donde se dice.
        var isAtNext = true
        /// Se ve algo del hueco de debajo de la última fila.
        var showsRoom = false
        /// La comprobación de que el último salto ha llegado.
        var settling: Task<Void, Never>?
        /// The rest of a long queue, on its way into the list.
        var growth: Task<Void, Never>?
    }

    private struct Position: Equatable {
        let viewport: QueueViewport
        let height: CGFloat
        let isAtEnd: Bool
        let showsRoom: Bool
    }

    /// La fila que dice que no hay nada a continuación.
    private static let nothingNext = "nada-a-continuacion"

    /// Sitio bajo la última fila: el que tapa la barra y, si lo siguiente no llena el panel, lo que falta. Sin
    /// eso no habría recorrido para dejarlo arriba, y se vería primero el historial.
    private var bottomRoom: CGFloat {
        guard !queue.history.isEmpty, !queue.upcoming.isEmpty else { return playerClearance }
        return max(playerClearance, height - CGFloat(QueueLines(queue).count) * rowHeight)
    }

    init(player: PlayerBarModel, shown: ShownQueue, isVisible: Bool, isEmptied: Bool, root: RootModel?, textScale: CGFloat, isShowingHistory: Binding<Bool>) {
        self.player = player
        self.shown = shown
        self.isVisible = isVisible
        self.isEmptied = isEmptied
        self.root = root
        _isShowingHistory = isShowingHistory
        self.textScale = textScale
        _filled = State(initialValue: Filling(arrangement: shown.arrangement, replacement: shown.replacement, textScale: textScale))
        _reach = State(initialValue: Self.start(of: shown.queue))
    }

    /// One step per frame, and never before the last one is in the list: SwiftUI would put both in at once, and with several changes
    /// in the same frame it stops telling about them (`onChange`).
    private func grow() {
        scroll.growth?.cancel()
        scroll.growth = Task {
            while reach != .all {
                await withCheckedContinuation { done in AfterCommit.run { done.resume() } }
                try? await Task.sleep(for: .milliseconds(17))
                if Task.isCancelled { return }
                reach = reach == .nearby ? .upcoming : .all
            }
        }
    }

    private var rowHeight: CGFloat { QueueRow.height(textScale: textScale) }

    /// Mientras se anima una fila nueva, el sistema deja la lista un momento sin el hueco de abajo. Si se estaba
    /// viendo, no queda recorrido y la lista salta al historial: entonces lo soltado entra sin animar.
    private func dropAnimation() -> Animation? {
        scroll.showsRoom ? nil : PlayerMotion.moving(PlayerMotion.control, reduceMotion: reduceMotion)
    }

    var body: some View {
        let _ = BodyCount.add("QueueList")
        // Cuando todo cambia de golpe (otra cola, o la misma barajada) y `List` intenta conservar alguna
        // fila, su tabla se llama a sí misma al calcular alturas: el sistema avisa de una «reentrant
        // operation», que en el futuro será un cierre. Por eso el título es una fila nueva, y «a
        // continuación» se vacía y se llena en dos pasos, seguidos y antes de pintar.
        // Poner el número de `queueArrangement` como `id` de la lista o del `ForEach` no vale: con
        // 2.000 entradas da el aviso igual, o deja la app parada.
        let wanted = wanted, queue = queue
        let isEmptied = isEmptied || filled.textScale != textScale
        let upcoming = filled == wanted && !isEmptied ? [wanted] : []
        let lines = QueueLines(queue)
        ScrollViewReader { reader in
            List(selection: $selection.entry) {
                if !queue.history.isEmpty, !isEmptied {
                    ForEach([textScale], id: \.self) { _ in
                        ForEach(queue.history) { QueueRow(entry: $0, isPast: true, player: player) }
                            // Lo ya oído no se cambia: lo que se suelta encima es lo siguiente.
                            .queueDropDestination(in: root, animation: dropAnimation) { _ in .next }
                    }
                    Text(verbatim: L10n.queue.text)
                        .prestoFont(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .frame(height: rowHeight)
                        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
                        .listRowSeparator(.hidden)
                        .selectionDisabled()
                        .id("titulo-\(queue.history.count)-\(shown.arrangement)-\(textScale)")
                }
                if queue.upcoming.isEmpty, !isEmptied {
                    // Sin esto el historial parecería la cola que queda por sonar. Vacía del todo, el aviso va en el
                    // centro, pero la fila sigue: el sistema no deja soltar nada en una lista sin filas.
                    ForEach([Self.nothingNext], id: \.self) { _ in
                        Text(verbatim: L10n.queueEmpty.text)
                            .prestoFont(.body)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: rowHeight)
                            .opacity(queue.history.isEmpty ? 0 : 1)
                            .accessibilityHidden(queue.history.isEmpty)
                            .listRowSeparator(.hidden)
                            .selectionDisabled()
                    }
                    .queueDropDestination(in: root, animation: dropAnimation) { _ in .bottom }
                }
                ForEach(upcoming, id: \.self) { _ in
                    ForEach(lines) { QueueLineRow(line: $0, player: player) }
                        .onMove(perform: player.actions.moveEntry == nil ? nil : { player.moveUpcoming(from: lines.places(of: $0), to: lines.place(of: $1)) })
                        .onDelete(perform: player.actions.removeEntry == nil ? nil : { player.removeUpcoming(at: lines.places(of: $0)) })
                        .queueDropDestination(in: root, animation: dropAnimation) { line in
                            let index = lines.place(of: line)
                            return queue.upcoming.indices.contains(index) ? .before(queue.upcoming[index].id) : .bottom
                        }
                }
            }
            .environment(\.defaultMinListRowHeight, rowHeight)
            .onChange(of: queue, initial: true) { scroll.queue = queue }
            .scrollContentBackground(.hidden)
            .modifier(LateScrollIndicators(isVisible: isVisible))
            .safeAreaPadding(.bottom, bottomRoom)
            // Que ese hueco no cuente para el alto mínimo. Sale del alto de la lista: con una o dos canciones
            // pendientes, la columna pedía cada vez un poco más, la lista crecía y vuelta a empezar, hasta que
            // AppKit cerraba la app.
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .contextMenu(forSelectionType: QueueEntry.ID.self) { ids in
                if let id = ids.first { QueueEntryMenu(id: id, player: player) }
            } primaryAction: { ids in
                if let id = ids.first { player.playEntry(id) }
            }
            .onDeleteCommand {
                guard let entry = selection.entry else { return }
                let count = player.queue.upcoming.count
                withAnimation(PlayerMotion.moving(PlayerMotion.control, reduceMotion: reduceMotion)) { selection.entry = player.removeEntryAndSelectNext(entry) }
                // Lo que ya ha sonado no se quita.
                if player.queue.upcoming.count < count { QueueSpeech.removed() }
            }
            // ⌥↑ y ⌥↓ mueven la elegida, como arrastrarla.
            .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                guard press.modifiers.intersection([.command, .option, .control, .shift]) == .option, let entry = selection.entry else { return .ignored }
                move(entry, by: press.key == .upArrow ? -1 : 1, with: reader)
                return .handled
            }
            .onScrollGeometryChange(for: Position.self) { [rowHeight] in
                Position(
                    viewport: QueueViewport(offset: $0.contentOffset.y + $0.contentInsets.top, rowHeight: rowHeight), height: $0.containerSize.height,
                    isAtEnd: $0.visibleRect.maxY > $0.contentSize.height - rowHeight, showsRoom: $0.visibleRect.maxY > $0.contentSize.height
                )
            } action: { old, new in
                scroll.viewport = new.viewport
                scroll.showsRoom = new.showsRoom
                // Al cambiar de tamaño no se ha ido a ningún sitio: de eso se encarga `bottomRoom`.
                if old.viewport != new.viewport, old.height == new.height {
                    scroll.isAtNext = scroll.queue.upcoming.isEmpty ? new.isAtEnd : new.viewport.isAtNext(of: scroll.queue)
                }
                updateHeader()
            }
            .onChange(of: [height, bottomRoom]) { if scroll.isAtNext { showNext(with: reader) } }
            .onChange(of: wanted) { _, new in
                // Con otro tamaño de texto se vacía entera: si no llega a pintarse así, el sistema no avisa de dónde queda el
                // scroll al llenarla, y se creería que arriba está el historial.
                func fill() {
                    reach = Self.start(of: shown.queue)
                    filled = new
                    grow()
                }
                scroll.growth?.cancel()
                if new.textScale == filled.textScale { fill() } else { AfterCommit.run { fill() } }
            }
            .onChange(of: isEmptied, initial: true) {
                if isEmptied {
                    scroll.growth?.cancel()
                    reach = Self.start(of: shown.queue)
                } else {
                    grow()
                }
            }
            .onDisappear { scroll.growth?.cancel() }
            .onChange(of: filled) { old, new in
                // Lo que se estuviera mirando ha cambiado de sitio: se vuelve a lo siguiente.
                if old.textScale != new.textScale { scroll.isAtNext = true }
                guard let first = QueueLines(scroll.queue).first else { return }
                reader.scrollTo(first.id, anchor: .top)
                settle(with: reader)
            }
            .onChange(of: Contents(queue: queue, reach: reach)) { old, new in
                let hasGrown = old.reach != new.reach, (old, new) = (old.queue, new.queue)
                // The rest of a long queue has gone in, out of sight: what there was stays where it was.
                if hasGrown {
                    guard old != new else { return }
                    if scroll.isAtNext {
                        scrollToNext(with: reader)
                        settle(with: reader)
                    } else if let entry = scroll.viewport.anchor(from: old, to: new) {
                        reader.scrollTo(entry, anchor: .top)
                    }
                    return updateHeader()
                }
                // Al acabarse lo pendiente y al volver a haberlo, lo siguiente cambia de sitio en la lista.
                let runsOut = !new.history.isEmpty && old.upcoming.isEmpty != new.upcoming.isEmpty
                if scroll.isAtNext, bottomRoom > playerClearance || runsOut {
                    showNext(with: reader)
                } else if !new.isRearrangement(of: old), isVisible, let entry = scroll.viewport.anchor(from: old, to: new) {
                    // En la ventana principal, cambiar de canción va de golpe. El minirreproductor, que no tiene páginas, lo anima.
                    withAnimation(root == nil ? PlayerMotion.moving(PlayerMotion.panel, reduceMotion: reduceMotion) : nil) { reader.scrollTo(entry, anchor: .top) }
                    if scroll.isAtNext { settle(with: reader) }
                }
                updateHeader()
            }
            .onChange(of: isVisible, initial: true) {
                // Se abre siempre por lo siguiente y sin nada elegido. Se vuelve ahí ya al cerrar: si la
                // lista está lejos del principio, dar ese salto mientras la columna se abre hace que el
                // sistema mida todas las filas (con 2.000, seis segundos parado y 1 GB).
                selection.entry = nil
                scroll.isAtNext = true
                scrollToNext(with: reader)
                if isVisible { settle(with: reader) }
                if scroll.queue.upcoming.isEmpty { updateHeader() }
            }
        }
        .steadyDragRegion()
        .overlay {
            if queue.upcoming.isEmpty, queue.history.isEmpty {
                Text(verbatim: L10n.queueEmpty.text).prestoFont(.body).foregroundStyle(.secondary)
            }
        }
    }

    /// Se queda elegida y a la vista, para poder seguir moviéndola.
    private func move(_ entry: QueueEntry.ID, by step: Int, with reader: ScrollViewProxy) {
        guard player.canMoveEntry(entry, by: step) else { return }
        withAnimation(PlayerMotion.moving(PlayerMotion.control, reduceMotion: reduceMotion)) {
            player.moveEntry(entry, by: step)
            reader.scrollTo(entry)
        }
        QueueSpeech.moved(entry, in: player.queue)
    }

    /// La tabla recibe el margen después que las filas, y hasta entonces no hay recorrido: se espera a que
    /// acabe esta pasada. Sin animación, que saldría hacia el recorrido de antes.
    private func showNext(with reader: ScrollViewProxy) {
        Task {
            scrollToNext(with: reader)
            settle(with: reader)
        }
    }

    /// Si la cola cambia dos veces casi a la vez, la tabla recoloca las filas después del salto y se queda en el
    /// título, una fila antes. Se mira varias veces, porque con el Mac ocupado tarda en recolocarlas, y si está ahí
    /// se repite el salto. En cualquier otro sitio, es que alguien se ha ido a mirarlo.
    private func settle(with reader: ScrollViewProxy) {
        scroll.settling?.cancel()
        scroll.settling = Task {
            for delay in [80, 160, 320, 640] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled else { return }
                if !scroll.queue.upcoming.isEmpty, scroll.viewport.isAtTitle(of: scroll.queue) { scrollToNext(with: reader) }
            }
        }
    }

    private func scrollToNext(with reader: ScrollViewProxy) {
        if let first = QueueLines(scroll.queue).first {
            reader.scrollTo(first.id, anchor: .top)
        } else if !scroll.queue.history.isEmpty {
            reader.scrollTo(Self.nothingNext, anchor: .bottom)
        }
    }

    private func updateHeader() {
        let isHistory = scroll.viewport.isShowingHistory(of: scroll.queue)
        if isHistory != isShowingHistory { isShowingHistory = isHistory }
    }
}

/// Al aparecer, el sistema enseña un momento la barra de desplazamiento y la funde a envío por fotograma: medio segundo
/// en el que el servidor de ventanas no da abasto. Entra sin ella.
///
/// Aparte de la lista, para no rehacerla cuando vuelve la barra: con algo arrastrado quieto encima, la tabla dejaba de
/// admitirlo hasta que se movía el ratón, y al soltarlo no entraba en la cola.
private struct LateScrollIndicators: ViewModifier {
    let isVisible: Bool

    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .scrollIndicators(isVisible && isShown ? .automatic : .never)
            .task(id: isVisible) {
                isShown = false
                guard isVisible else { return }
                try? await Task.sleep(for: .seconds(2 * PanelMotion.duration))
                if !Task.isCancelled { isShown = true }
            }
    }
}

/// Entrada elegida. Aparte del estado de la lista: al cambiar solo se repintan las filas a la vista.
@MainActor
@Observable
final class QueueSelection {
    var entry: QueueEntry.ID?
}

/// Seguir con música parecida al acabarse la cola: el infinito, en una cápsula arriba del todo, como en Música.
private struct AutoplayButton: View {
    let isOn: Bool
    let toggle: PlayerBarActions.Action

    /// Va debajo de la barra de título: en ella, el campo de buscar de la página llega hasta la columna del panel y lo
    /// taparía.
    private static let height: CGFloat = 40

    var body: some View {
        Toggle(isOn: Binding { isOn } set: { _ in toggle() }) {
            Image(systemName: "infinity").prestoFont(.body.weight(.medium)).frame(maxWidth: .infinity)
        }
        .toggleStyle(.button)
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .help(L10n.autoplay.text)
        .accessibilityLabel(L10n.autoplay.text)
        .padding(.horizontal, 12)
        .frame(minHeight: Self.height)
    }
}

/// Título fijo del panel. Mientras se mira el historial, lo dice.
private struct QueueHeader: View {
    let player: PlayerBarModel
    let isShowingHistory: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let sourceTitle = player.queue.sourceTitle
        let titles = VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: (isShowingHistory ? L10n.history : .queue).text)
                .prestoFont(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if let sourceTitle, !isShowingHistory {
                Text(verbatim: L10n.queueFrom.text(sourceTitle))
                    .prestoFont(.callout)
                    .foregroundStyle(.secondary)
                    // El nombre del disco se corta: no cuenta para saber si el botón cabe al lado.
                    .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
        }
        .lineLimit(1)
        // Con el texto ampliado, el botón pasa debajo antes que cortar el título.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                titles
                Spacer(minLength: 8)
                clear
            }
            VStack(alignment: .leading, spacing: 2) {
                titles
                clear
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .frame(minHeight: 48)
    }

    @ViewBuilder private var clear: some View {
        if player.actions.clearUpcoming != nil {
            let isEmpty = !player.queue.hasOwnUpcoming
            Button {
                withAnimation(PlayerMotion.moving(PlayerMotion.control, reduceMotion: reduceMotion)) { player.clearUpcoming() }
                QueueSpeech.cleared()
            } label: {
                // En rojo, como en Música: se lleva lo que hay.
                Text(verbatim: L10n.clearQueue.text).prestoFont(.body).foregroundStyle(isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(GlassInk(color: .red, isText: true)))
            }
            .buttonStyle(.borderless)
            .disabled(isEmpty)
        }
    }
}
