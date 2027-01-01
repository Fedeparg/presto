import SwiftUI

/// Las líneas de «a continuación»: lo pendiente y, delante de lo que ha añadido la reproducción automática, su título.
/// Va todo en una lista para poder arrastrar de una parte a la otra. No copia la cola.
struct QueueLines: RandomAccessCollection {
    struct Line: Identifiable {
        let id: String
        /// `nil` en el título.
        let entry: QueueEntry?
    }

    static let headingID = "reproduccion-automatica"

    private let entries: [QueueEntry]
    /// El puesto del título, si lo hay.
    let heading: Int?

    init(_ queue: QueueDisplay) {
        entries = queue.upcoming
        let count = queue.autoplayCount
        heading = count > 0 ? entries.count - count : nil
    }

    var startIndex: Int { 0 }
    var endIndex: Int { entries.count + (heading == nil ? 0 : 1) }

    subscript(index: Int) -> Line {
        if index == heading { return Line(id: Self.headingID, entry: nil) }
        let entry = entries[place(of: index)]
        return Line(id: entry.id, entry: entry)
    }

    /// Cuántas entradas hay por encima de una línea: en la cola, su puesto.
    func place(of line: Int) -> Int { heading.map { $0 < line } == true ? line - 1 : line }

    /// Las entradas de estas líneas.
    func places(of lines: IndexSet) -> IndexSet { IndexSet(lines.filter { $0 != heading }.map(place)) }
}

/// Una línea de «a continuación».
struct QueueLineRow: View {
    let line: QueueLines.Line
    let player: PlayerBarModel

    var body: some View {
        // Todo dentro de una sola vista: con una fila que puede ser de dos clases, `List` crea de golpe todas las de la cola.
        ZStack {
            if let entry = line.entry { QueueRow(entry: entry, isPast: false, player: player) } else { AutoplayHeading() }
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
        .listRowSeparator(line.entry == nil ? .hidden : .automatic)
        .selectionDisabled(line.entry == nil)
        .moveDisabled(line.entry == nil)
        .deleteDisabled(line.entry == nil)
    }
}

/// Como en Música, separa lo que ha puesto el usuario de lo que se añade solo.
private struct AutoplayHeading: View {
    @Environment(\.textScale) private var textScale

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Image(systemName: "infinity").accessibilityHidden(true)
                Text(verbatim: L10n.autoplay.text)
            }
            .prestoFont(.headline)
            Text(verbatim: L10n.autoplayNote.text).prestoFont(.callout).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Mide lo mismo que las demás, que es con lo que cuenta `QueueViewport`.
        .frame(height: QueueRow.height(textScale: textScale))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
