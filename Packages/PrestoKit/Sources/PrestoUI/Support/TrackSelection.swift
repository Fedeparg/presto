import Foundation

/// Las filas elegidas de una lista de canciones, con el comportamiento de cualquier lista del Mac:
/// un clic elige una, ⌘ añade o quita, ⇧ extiende desde donde se empezó, y las flechas siguen desde
/// la última fila tocada. Los casos raros (extender tras quitar una, dos tramos que se tocan) están
/// copiados de lo que hace una `NSTableView` de verdad.
///
/// Guarda posiciones y no canciones: elegir todas las de una lista de miles es apuntar un solo
/// tramo, y preguntar por una fila no recorre nada.
struct TrackSelection: Equatable {
    /// Las posiciones elegidas.
    private(set) var rows = IndexSet()
    /// Desde dónde se extiende con ⇧.
    private(set) var anchor: Int?
    /// La última fila tocada: desde ella se mueven las flechas. Solo si no queda ninguna elegida puede
    /// ser una que no lo está.
    private(set) var cursor: Int?
    /// Lo último no lleva la lista a ninguna parte: elegirlas todas, o quitar una con ⌘.
    private var staysPut = false
    /// La que mandaba al elegirlas todas: sigue mandando, aunque las flechas sigan desde la última. Quitarle sus
    /// botones para hacerlos en otra era un tercio de lo que tardaba ⌘A.
    private var lead: Int?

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
    /// primera. Elegirlas todas no la cambia. `nil` sin nada elegido.
    var focused: Int? {
        if let lead, contains(lead) { return lead }
        if let cursor, contains(cursor) { return cursor }
        return rows.first
    }

    /// La que tiene que quedar a la vista: la última tocada. Elegirlas todas, o quitar una, no mueve la lista.
    var revealed: Int? { staysPut ? nil : focused }

    /// Clic, o una flecha: solo esa.
    mutating func select(_ row: Int) { self = TrackSelection(row) }

    /// ⌘clic: la añade o la quita. Desde ella se extiende después; si se ha quitado, desde la última
    /// de las que quedan.
    mutating func toggle(_ row: Int) {
        lead = nil
        staysPut = rows.contains(row)
        if staysPut {
            rows.remove(row)
            anchor = rows.last
        } else {
            rows.insert(row)
            anchor = row
        }
        cursor = anchor ?? row
    }

    /// ⇧clic o ⇧flecha: desde donde se empezó hasta esa, o desde la primera si no hay ninguna elegida.
    /// Los tramos ya elegidos que pise se sueltan: así ⇧↓ y luego ⇧↑ encoge. Los demás se quedan.
    mutating func extend(to row: Int) {
        let start = anchor ?? 0, span = min(start, row)..<max(start, row) + 1
        for block in rows.rangeView.filter({ $0.overlaps(span) }) { rows.remove(integersIn: block) }
        rows.insert(integersIn: span)
        anchor = start
        cursor = row
        lead = nil
        staysPut = false
    }

    /// ⌘A: todas, de la primera a la última.
    mutating func selectAll(count: Int) {
        guard count > 0 else { return clear() }
        lead = focused
        rows = IndexSet(integersIn: 0..<count)
        anchor = 0
        cursor = count - 1
        staysPut = true
    }

    /// Escape: ninguna.
    mutating func clear() { self = TrackSelection() }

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
            return isInPlace(row) && found.contains(row) ? row : found.first { new[$0] == old[row] }
        }
        var selection = TrackSelection(rows: found, anchor: moved(anchor), cursor: moved(cursor))
        selection.staysPut = staysPut
        selection.lead = moved(lead)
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
