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
    @ViewBuilder let cell: (UniqueItem<Value>) -> Cell

    var body: some View {
        LazyVStack(alignment: .leading, spacing: rowSpacing) {
            ForEach(CardRow.rows(of: items, columns: columns)) { row in
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(row.items) { cell($0) }
                }
            }
        }
    }
}

struct CardRow<Value: Identifiable>: Identifiable where Value.ID == String {
    let items: ArraySlice<UniqueItem<Value>>
    /// El de su primera tarjeta: si llegan más por el final, las filas que ya había siguen siendo las mismas.
    var id: String { items[items.startIndex].id }

    static func rows(of items: [UniqueItem<Value>], columns: Int) -> [CardRow] {
        let columns = max(1, columns)
        return stride(from: 0, to: items.count, by: columns).map { CardRow(items: items[$0..<min(items.count, $0 + columns)]) }
    }

    /// La fila de una tarjeta. Para desplazarse hasta una hay que pedir su fila: la tarjeta que aún no se ha montado
    /// no está en ninguna parte.
    static func holding(_ index: Int, of items: [UniqueItem<Value>], columns: Int) -> String { items[index - index % max(1, columns)].id }
}
