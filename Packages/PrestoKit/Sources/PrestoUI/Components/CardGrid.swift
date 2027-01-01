import SwiftUI

/// Rejilla de tarjetas iguales que se montan al acercarse.
///
/// Es una lista perezosa de filas, y no un `LazyVGrid`. Al desplazarse, aquel hace entera la fila que entra en un solo
/// fotograma: con cinco o seis tarjetas, entre 15 y 30 ms, y a 120 Hz caben 8. Una fila que es una sola vista la
/// adelanta el sistema, a trozos, en lo que sobra de los fotogramas de antes. Las cifras, en
/// `docs/fases/fase-10-fluidez.md`.
struct CardGrid<Value: Identifiable, Cell: View>: View where Value.ID == String {
    let items: [UniqueItem<Value>]
    let columns: Int
    /// Entre una tarjeta y la de al lado.
    let spacing: CGFloat
    var rowSpacing: CGFloat = 22
    let place: GridPlace
    @ViewBuilder let cell: (UniqueItem<Value>) -> Cell

    var body: some View {
        LazyVStack(alignment: .leading, spacing: rowSpacing) {
            ForEach(CardRow.rows(of: items, columns: columns)) { row in
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(row.items) { cell($0) }
                }
                // Solo avisa cuando la fila entra o sale, no en cada paso.
                .onGeometryChange(for: Bool.self) { GridPlace.isSeen($0) } action: { place.set(row.id, isSeen: $0) }
                .onAppear { place.set(row.id, isMounted: true) }
                .onDisappear { place.set(row.id, isMounted: false) }
            }
        }
    }
}

/// Por qué tarjeta va una rejilla. Las filas son otras cuando cambian las columnas (al abrir un panel, al estrechar la
/// ventana), así que el sistema no sabe seguir donde estaba: se le dice qué tarjeta era la primera que se veía.
///
/// No se observa: solo se mira al cambiar las columnas.
@MainActor
final class GridPlace {
    /// Lo último que ha dicho cada fila, y las que están. Van aparte porque el sistema guarda un rato las que quita: si
    /// vuelve a poner una donde estaba, avisa de que está pero no de que se ve.
    private var seen: Set<CardRowID> = [], mounted: Set<CardRowID> = []
    private var card: String?
    /// La tarjeta que tiene el teclado, y con qué columnas lo cogió.
    private(set) var focused: String?
    private var focusedColumns = 0
    /// Se le está devolviendo.
    private(set) var isReturning = false
    private var task: Task<Void, Never>?

    /// Algo de ella está a la vista y, si se va por arriba, al menos la mitad. Las que el sistema monta por adelantado
    /// no cuentan: si se salta a otro sitio, de esas no avisa.
    nonisolated static func isSeen(_ row: GeometryProxy) -> Bool {
        guard let seen = row.bounds(of: .scrollView) else { return false }
        return seen.minY < row.size.height / 2 && seen.maxY > 0
    }

    func set(_ row: CardRowID, isSeen: Bool) { if isSeen { seen.insert(row) } else { seen.remove(row) } }
    func set(_ row: CardRowID, isMounted: Bool) { if isMounted { mounted.insert(row) } else { mounted.remove(row) } }
    func isMounted(_ row: CardRowID) -> Bool { mounted.contains(row) }
    func isSeen(_ row: CardRowID) -> Bool { isMounted(row) && seen.contains(row) }

    /// El teclado ha pasado a una tarjeta o se ha ido de todas. Si han cambiado las columnas no se ha ido nadie: es que
    /// su tarjeta ya no está. Eso puede saberse antes o después que el cambio de columnas.
    func set(focused card: String?, columns: Int) {
        if let card {
            (focused, focusedColumns) = (card, columns)
        } else if columns == focusedColumns, !isReturning {
            focused = nil
        }
    }

    /// Devuelve el teclado a su tarjeta, o deja de hacerlo.
    func giveBack(_ work: (@MainActor () async -> Void)?) {
        task?.cancel()
        isReturning = work != nil
        if work == nil { focused = nil }
        task = work.map { work in
            Task { [weak self] in
                await work()
                if !Task.isCancelled { self?.isReturning = false }
            }
        }
    }

    /// La primera a la vista, con las columnas que había. Mientras siga en la primera fila es la misma, aunque esta
    /// empiece ahora por otra: así abrir y cerrar un panel muchas veces no va subiendo la página.
    func first<Value: Identifiable>(of items: [UniqueItem<Value>], columns: Int) -> Int? {
        guard let first = items.firstIndex(where: { isSeen(CardRowID(columns: columns, first: $0.id)) }) else { return nil }
        if let card, let index = items.firstIndex(where: { $0.id == card }), (first..<first + max(1, columns)).contains(index) { return index }
        card = items[first].id
        return first
    }
}

/// Una fila es su primera tarjeta: si llegan más por el final, las que ya había siguen siendo las mismas. Con otras
/// columnas son otras: a una que se llamara igual, el sistema la da por puesta donde estaba y no se desplaza hasta ella.
struct CardRowID: Hashable, Sendable {
    let columns: Int, first: String
}

struct CardRow<Value: Identifiable>: Identifiable where Value.ID == String {
    let items: ArraySlice<UniqueItem<Value>>
    let columns: Int
    var id: CardRowID { CardRowID(columns: columns, first: items[items.startIndex].id) }

    static func rows(of items: [UniqueItem<Value>], columns: Int) -> [CardRow] {
        let columns = max(1, columns)
        return stride(from: 0, to: items.count, by: columns).map { CardRow(items: items[$0..<min(items.count, $0 + columns)], columns: columns) }
    }

    /// La fila de una tarjeta. Para desplazarse hasta una hay que pedir su fila: la tarjeta que aún no se ha montado
    /// no está en ninguna parte.
    static func holding(_ index: Int, of items: [UniqueItem<Value>], columns: Int) -> CardRowID {
        let columns = max(1, columns)
        return CardRowID(columns: columns, first: items[index - index % columns].id)
    }
}
