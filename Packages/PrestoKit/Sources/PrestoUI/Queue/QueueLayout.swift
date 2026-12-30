import CoreGraphics

/// Medidas del panel de la cola. Todas las filas miden lo mismo, así que saber qué hay en
/// un punto, o dónde empieza una sección, es una cuenta y no depende de lo que esté pintado.
///
/// De arriba abajo: el historial, un separador con el título de «a continuación» (solo si
/// hay historial) y «a continuación».
struct QueueLayout: Equatable {
    static let rowHeight: CGFloat = 50
    static let separatorHeight: CGFloat = 40
    /// Ancho, desde el borde derecho, que ocupa el botón de quitar.
    static let removeZone: CGFloat = 40

    var historyCount: Int
    var upcomingCount: Int

    enum Position: Equatable { case history(Int), upcoming(Int) }

    var historyHeight: CGFloat { CGFloat(historyCount) * Self.rowHeight }
    /// Dónde empieza «a continuación». Es la posición de scroll con la que se abre el panel.
    var upcomingStart: CGFloat { historyCount == 0 ? 0 : historyHeight + Self.separatorHeight }

    var height: CGFloat { upcomingStart + CGFloat(upcomingCount) * Self.rowHeight }

    /// Altura a la que empieza una fila.
    func top(of position: Position) -> CGFloat {
        switch position {
        case .history(let index): CGFloat(index) * Self.rowHeight
        case .upcoming(let index): upcomingStart + CGFloat(index) * Self.rowHeight
        }
    }

    /// Filas de cada sección que tocan una franja del contenido.
    func rows(from top: CGFloat, to bottom: CGFloat) -> (history: Range<Int>, upcoming: Range<Int>) {
        func range(start: CGFloat, count: Int) -> Range<Int> {
            let first = min(max(Int(((top - start) / Self.rowHeight).rounded(.down)), 0), count)
            let last = min(max(Int(((bottom - start) / Self.rowHeight).rounded(.up)), first), count)
            return first..<last
        }
        return (range(start: 0, count: historyCount), range(start: upcomingStart, count: upcomingCount))
    }

    /// Fila en una altura del contenido.
    func position(at y: CGFloat) -> Position? {
        if y >= 0, y < historyHeight { return .history(Int(y / Self.rowHeight)) }
        let index = Int(((y - upcomingStart) / Self.rowHeight).rounded(.down))
        return y >= upcomingStart && index < upcomingCount ? .upcoming(index) : nil
    }
}

/// Entrada que se está arrastrando dentro de «a continuación».
struct QueueDrag: Equatable {
    let entry: QueueEntry
    let from: Int
    /// Puesto que ocuparía si se soltara ahora.
    var target: Int

    /// Puesto para una fila cuyo borde superior está en `top`, medido desde el comienzo de la lista.
    static func target(forTop top: CGFloat, count: Int) -> Int {
        min(max(Int((top / QueueLayout.rowHeight).rounded()), 0), max(count - 1, 0))
    }

    /// Cuántos puestos se aparta la fila `index` para dejar el hueco.
    func shift(of index: Int) -> Int {
        if index > from, index <= target { return -1 }
        if index < from, index >= target { return 1 }
        return 0
    }

    /// Entrada delante de la que hay que soltarla, o `nil` si va al final.
    func successor(in upcoming: [QueueEntry]) -> QueueEntry.ID? {
        let index = target > from ? target + 1 : target
        return upcoming.indices.contains(index) ? upcoming[index].id : nil
    }
}
