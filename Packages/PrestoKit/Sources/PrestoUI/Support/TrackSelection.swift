import Foundation

/// Las filas elegidas de una lista de canciones, con el comportamiento de cualquier lista del Mac:
/// un clic elige una, ⌘ añade o quita, ⇧ extiende desde donde se empezó, y las flechas siguen desde
/// la última fila tocada.
///
/// Guarda posiciones y no canciones: elegir todas las de una lista de miles es apuntar un solo
/// tramo, y preguntar por una fila no recorre nada.
struct TrackSelection: Equatable {
    /// Las posiciones elegidas.
    private(set) var rows = IndexSet()
    /// Desde dónde se extiende con ⇧.
    private(set) var anchor: Int?
    /// La última fila tocada: desde ella se mueven las flechas. Con ⌘ puede no estar elegida.
    private(set) var cursor: Int?
    /// Lo último ha sido elegirlas todas.
    private var isWhole = false

    init() {}

    /// Solo esa fila.
    init(_ row: Int) {
        rows = [row]
        anchor = row
        cursor = row
    }

    /// Estas filas, tal cual. La última tocada, si no se dice, es la primera.
    init(rows: IndexSet, anchor: Int? = nil, cursor: Int? = nil) {
        self.rows = rows
        self.anchor = anchor ?? rows.first
        self.cursor = cursor ?? rows.first
    }

    var isEmpty: Bool { rows.isEmpty }
    var count: Int { rows.count }
    var first: Int? { rows.first }

    func contains(_ row: Int) -> Bool { row >= 0 && rows.contains(row) }

    /// La fila que manda cuando hace falta una sola: la última tocada si sigue elegida y, si no, la
    /// primera. `nil` sin nada elegido.
    var focused: Int? {
        if let cursor, contains(cursor) { return cursor }
        return rows.first
    }

    /// La que tiene que quedar a la vista: la última tocada. Elegirlas todas no mueve la lista.
    var revealed: Int? { isWhole ? nil : focused }

    /// Clic, o una flecha: solo esa.
    mutating func select(_ row: Int) { self = TrackSelection(row) }

    /// ⌘clic: la añade o la quita. Desde ella se extiende después.
    mutating func toggle(_ row: Int) {
        if rows.contains(row) { rows.remove(row) } else { rows.insert(row) }
        anchor = row
        cursor = row
        isWhole = false
    }

    /// ⇧clic o ⇧flecha: desde donde se empezó hasta esa. El tramo que se había extendido antes
    /// desde el mismo sitio se suelta: así ⇧↓ y luego ⇧↑ encoge. Lo añadido con ⌘ fuera de ese
    /// tramo se queda.
    mutating func extend(to row: Int) {
        guard let anchor else { return select(row) }
        if let cursor { rows.remove(integersIn: Self.span(anchor, cursor)) }
        rows.insert(integersIn: Self.span(anchor, row))
        cursor = row
        isWhole = false
    }

    /// ⌘A: todas, de la primera a la última.
    mutating func selectAll(count: Int) {
        guard count > 0 else { return clear() }
        rows = IndexSet(integersIn: 0..<count)
        anchor = 0
        cursor = count - 1
        isWhole = true
    }

    /// Escape: ninguna.
    mutating func clear() { self = TrackSelection() }

    private static func span(_ one: Int, _ other: Int) -> ClosedRange<Int> { min(one, other)...max(one, other) }

    /// La misma selección cuando la lista cambia: sigue a las canciones, no a las filas. Las que ya
    /// no están se sueltan. Con una canción repetida se elige la copia que estaba elegida, si sigue
    /// en su sitio, y si no la primera libre.
    ///
    /// - Parameters:
    ///   - old: identificadores de la lista de antes, por orden.
    ///   - new: los de la de ahora.
    func relocated<ID: Hashable>(from old: [ID], to new: [ID]) -> TrackSelection {
        guard !isEmpty else { return self }
        func isInPlace(_ row: Int) -> Bool { old.indices.contains(row) && new.indices.contains(row) && old[row] == new[row] }
        // Lo normal es que lleguen más filas por debajo: nada de lo elegido se ha movido.
        if rows.allSatisfy(isInPlace) { return self }
        var wanted: [ID: Int] = [:]
        for row in rows where old.indices.contains(row) { wanted[old[row], default: 0] += 1 }
        var found = IndexSet()
        // Antes, las que siguen donde estaban: una copia no le quita el sitio a la elegida.
        for row in rows where isInPlace(row) {
            found.insert(row)
            wanted[new[row], default: 1] -= 1
        }
        for (row, id) in new.enumerated() where !found.contains(row) {
            guard let pending = wanted[id], pending > 0 else { continue }
            found.insert(row)
            wanted[id] = pending - 1
        }
        func moved(_ row: Int?) -> Int? {
            guard let row, old.indices.contains(row) else { return nil }
            if isInPlace(row), found.contains(row) || !rows.contains(row) { return row }
            let id = old[row]
            return found.first { new[$0] == id } ?? (rows.contains(row) ? nil : new.firstIndex(of: id))
        }
        var selection = TrackSelection(rows: found, anchor: moved(anchor), cursor: moved(cursor))
        selection.isWhole = isWhole
        return selection
    }
}

/// Qué pide un clic según las teclas que se tengan pulsadas.
enum TrackClick: Equatable {
    /// Elige solo esa fila.
    case plain
    /// ⌘: la añade a lo elegido o la quita.
    case toggle
    /// ⇧: extiende lo elegido hasta ella.
    case extend
}

/// Lo que se le dice a VoiceOver al cambiar cuántas canciones hay elegidas. Aparte, para probarlo.
enum SelectionSpeech {
    /// «5 canciones seleccionadas».
    static func count(_ count: Int) -> String {
        switch count {
        case 0: L10n.selectionNone.text
        case 1: L10n.selectionOne.text
        default: L10n.selectionMany.text(count.formatted(.number.locale(L10n.locale)))
        }
    }

    /// `nil` si no hay nada que decir: al pasar de una fila a otra ya se oye la fila.
    static func announcement(from old: Int, to new: Int) -> String? {
        guard old != new, old > 1 || new > 1 || new == 0 else { return nil }
        return count(new)
    }
}
