import Observation
import SwiftUI

/// Selección y arrastre dentro del panel de la cola. Vive lo que está abierto.
@MainActor
@Observable
final class QueuePanelModel {
    var selection: QueueEntry.ID?
    private(set) var drag: QueueDrag?
    /// Altura, en el contenido, del borde superior de la fila arrastrada. Solo la lee la
    /// copia que sigue al ratón: las demás filas únicamente cambian al cambiar el hueco.
    private(set) var dragTop: CGFloat = 0
    /// Adónde tiene que ir la lista. La posición la lleva quien la pinta: si estuviera aquí,
    /// cada paso del scroll volvería a evaluar todas las filas.
    private(set) var scrollRequest: ScrollRequest?
    /// Desde dónde hay filas creadas. Avanza a saltos, para no rehacer la lista a cada paso.
    private(set) var renderTop: CGFloat
    /// Lo primero que se ve es del historial.
    private(set) var isShowingHistory = false

    struct ScrollRequest: Equatable {
        /// Distingue dos peticiones seguidas a la misma altura.
        let number: Int
        let y: CGFloat
    }

    @ObservationIgnored let player: PlayerBarModel
    /// Scroll y altura visibles.
    @ObservationIgnored var offset: CGFloat
    @ObservationIgnored var viewportHeight: CGFloat = 0

    /// Distancia entre el ratón y el borde superior de la fila que ha cogido.
    @ObservationIgnored private var grip: CGFloat = 0
    /// Altura del ratón en la parte visible.
    @ObservationIgnored private var pointer: CGFloat = 0
    @ObservationIgnored private var autoscroll: Task<Void, Never>?
    /// El gesto ha empezado donde no hay nada que arrastrar, o la cola ha cambiado a mitad.
    @ObservationIgnored private var isIgnoringDrag = false

    init(player: PlayerBarModel) {
        self.player = player
        let start = QueueLayout(player.queue).upcomingStart
        offset = start
        renderTop = Self.renderTop(for: start)
    }

    private var layout: QueueLayout { QueueLayout(player.queue) }

    func scrolled(to offset: CGFloat) {
        self.offset = offset
        let top = Self.renderTop(for: offset)
        if top != renderTop { renderTop = top }
        let isShowingHistory = offset < layout.historyHeight - QueueLayout.rowHeight / 2
        if isShowingHistory != self.isShowingHistory { self.isShowingHistory = isShowingHistory }
    }

    /// Filas que hay que tener creadas: las visibles y unas pocas a cada lado.
    func renderedRows(_ layout: QueueLayout, viewportHeight: CGFloat) -> (history: Range<Int>, upcoming: Range<Int>) {
        layout.rows(from: renderTop, to: renderTop + viewportHeight + 3 * Self.renderStep)
    }

    private static let renderStep = 2 * QueueLayout.rowHeight

    private static func renderTop(for offset: CGFloat) -> CGFloat {
        ((offset / renderStep).rounded(.down) - 1) * renderStep
    }

    /// Entrada en un punto de la parte visible. En el botón de quitar no hay ninguna: dos
    /// clics seguidos para quitar dos no son un doble clic para reproducir la siguiente.
    func entry(at point: CGPoint) -> QueueEntry? {
        guard let position = layout.position(at: point.y + offset) else { return nil }
        if case .upcoming = position, player.actions.removeEntry != nil, point.x > QueuePanel.width - QueueLayout.removeZone { return nil }
        return player.queue[position]
    }

    /// Vuelve a como estaba al abrirse: al principio de «a continuación» y sin nada elegido.
    func reset() {
        cancelDrag()
        selection = nil
        let start = layout.upcomingStart
        if offset != start { scroll(to: start) }
    }

    func removeSelection() {
        guard let selection else { return }
        let upcoming = player.queue.upcoming
        guard let index = upcoming.firstIndex(where: { $0.id == selection }) else { return }
        player.removeEntry(selection)
        // La siguiente queda elegida, para poder quitar varias seguidas.
        let left = player.queue.upcoming
        self.selection = left.isEmpty ? nil : left[min(index, left.count - 1)].id
    }

    // MARK: Arrastre

    func dragMoved(from start: CGFloat, to y: CGFloat) {
        guard !isIgnoringDrag else { return }
        pointer = y
        if drag == nil {
            guard player.actions.moveEntry != nil, case .upcoming(let index) = layout.position(at: start + offset) else {
                isIgnoringDrag = true
                return
            }
            let entry = player.queue.upcoming[index]
            grip = start + offset - layout.upcomingStart - CGFloat(index) * QueueLayout.rowHeight
            selection = entry.id
            drag = QueueDrag(entry: entry, from: index, target: index)
        }
        updateDrag()
        updateAutoscroll()
    }

    func dragEnded() {
        if let drag, drag.target != drag.from {
            player.moveEntry(drag.entry.id, before: drag.successor(in: player.queue.upcoming))
        }
        cancelDrag()
        isIgnoringDrag = false
    }

    /// La cola ha cambiado: lo que se estaba arrastrando puede no estar ya donde estaba.
    func queueChanged(from old: QueueLayout, to new: QueueLayout) {
        if drag != nil {
            cancelDrag()
            isIgnoringDrag = true
        }
        // Al avanzar la canción el historial crece por arriba; se mantiene a la vista lo mismo,
        // salvo que lo que se esté mirando sea el propio historial.
        let growth = new.upcomingStart - old.upcomingStart
        if growth != 0, !isShowingHistory { scroll(to: max(0, offset + growth)) }
    }

    private func scroll(to y: CGFloat) {
        scrollRequest = ScrollRequest(number: (scrollRequest?.number ?? 0) + 1, y: y)
        scrolled(to: y)
    }

    private func cancelDrag() {
        autoscroll?.cancel()
        autoscroll = nil
        drag = nil
    }

    private func updateDrag() {
        guard var updated = drag else { return }
        let top = pointer + offset - grip
        dragTop = top
        updated.target = QueueDrag.target(forTop: top - layout.upcomingStart, count: player.queue.upcoming.count)
        if updated != drag { drag = updated }
    }

    /// Cerca de los bordes la lista avanza sola, más deprisa cuanto más cerca.
    private func updateAutoscroll() {
        guard Self.autoscrollSpeed(pointer: pointer, height: viewportHeight) != 0 else {
            autoscroll?.cancel()
            autoscroll = nil
            return
        }
        guard autoscroll == nil else { return }
        autoscroll = Task { [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled, let self {
                let now = ContinuousClock.now
                let steps = Self.autoscrollSteps(in: now - last)
                last = now
                let layout = self.layout
                let end = max(layout.upcomingStart, layout.upcomingStart + CGFloat(layout.upcomingCount) * QueueLayout.rowHeight + PageLayout.playerClearance - self.viewportHeight)
                let speed = Self.autoscrollSpeed(pointer: self.pointer, height: self.viewportHeight) * steps
                let destination = min(max(self.offset + speed, layout.upcomingStart), end)
                if destination != self.offset {
                    self.scroll(to: destination)
                    self.updateDrag()
                }
                try? await Task.sleep(for: Self.autoscrollStep)
            }
        }
    }

    private static let autoscrollStep = Duration.milliseconds(16)

    /// Pasos que tocan según el tiempo pasado: si un fotograma se retrasa, la lista avanza lo
    /// mismo por segundo. Con un tope, para que un parón largo no la haga saltar.
    static func autoscrollSteps(in elapsed: Duration) -> CGFloat {
        min(max(elapsed / autoscrollStep, 1), 6)
    }

    /// Puntos por paso, con signo.
    static func autoscrollSpeed(pointer: CGFloat, height: CGFloat) -> CGFloat {
        let zone: CGFloat = 36, fastest: CGFloat = 14
        if pointer < zone { return -fastest * min(1, (zone - pointer) / zone) }
        if pointer > height - zone { return fastest * min(1, (pointer - height + zone) / zone) }
        return 0
    }
}

extension PlaybackQueue {
    subscript(position: QueueLayout.Position) -> QueueEntry {
        switch position {
        case .history(let index): history[index]
        case .upcoming(let index): upcoming[index]
        }
    }
}

extension QueueLayout {
    init(_ queue: PlaybackQueue) {
        self.init(historyCount: queue.history.count, upcomingCount: queue.upcoming.count)
    }
}
