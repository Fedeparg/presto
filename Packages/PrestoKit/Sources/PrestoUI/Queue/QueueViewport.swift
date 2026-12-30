import CoreGraphics

/// Qué parte de la cola se está mirando, deducido del scroll: las filas miden todas lo mismo.
///
/// De arriba abajo: el historial, una fila con el título de «a continuación» (solo si hay
/// historial) y «a continuación».
struct QueueViewport: Equatable {
    /// Primera fila a la vista.
    private(set) var topRow = 0

    init(offset: CGFloat = 0, rowHeight: CGFloat = QueueRow.height) { topRow = max(0, Int((offset / rowHeight).rounded())) }

    func isShowingHistory(of queue: PlaybackQueue) -> Bool { topRow < queue.history.count }

    /// Arriba está la primera entrada pendiente, y no una de más abajo ni el historial.
    func isAtNext(of queue: PlaybackQueue) -> Bool { topRow == (queue.history.isEmpty ? 0 : queue.history.count + 1) }

    /// Arriba está el título de «a continuación».
    func isAtTitle(of queue: PlaybackQueue) -> Bool { !queue.history.isEmpty && topRow == queue.history.count }

    /// Entrada que debe quedar arriba al cambiar la cola, o `nil` si no hay que mover la lista.
    ///
    /// Al avanzar la canción el historial crece por arriba y lo empujaría todo: se mantiene a la
    /// vista lo mismo, salvo que lo que se esté mirando sea el propio historial.
    func anchor(from old: PlaybackQueue, to new: PlaybackQueue) -> QueueEntry.ID? {
        guard old.history.count != new.history.count, !isShowingHistory(of: old) else { return nil }
        let index = topRow - (old.history.isEmpty ? 0 : old.history.count + 1)
        if index > 0, old.upcoming.indices.contains(index), new.upcoming.contains(where: { $0.id == old.upcoming[index].id }) {
            return old.upcoming[index].id
        }
        return new.upcoming.first?.id
    }
}
