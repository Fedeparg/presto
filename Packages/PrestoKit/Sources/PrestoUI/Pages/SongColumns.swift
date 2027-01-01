import SwiftUI

/// Las columnas de Canciones y dónde cae cada una.
///
/// Llenan la página. Si no caben, encogen las de texto y, si ni así, se van quitando las que menos falta hacen.
struct SongColumns: Equatable {
    struct Column: Equatable {
        let field: ListSort.Field
        let x: CGFloat
        let width: CGFloat

        /// Donde va el texto.
        var text: ClosedRange<CGFloat> { (x + SongColumns.gap)...max(x + SongColumns.gap, x + width - SongColumns.gap) }
    }

    /// A cada lado del texto de una columna.
    static let gap: CGFloat = 6
    /// La de la que suena, que no lleva título.
    static let mark: CGFloat = 26
    /// Detrás de la última.
    static let trailing: CGFloat = 8
    /// «…», al final del título.
    static let more: CGFloat = 28
    static let badge: CGFloat = 16

    private static let order: [ListSort.Field] = [.title, .time, .artist, .album, .genre, .favorite, .plays]
    /// De la que menos falta hace a la que más.
    private static let expendable: [ListSort.Field] = [.genre, .plays, .album, .time, .artist]

    let columns: [Column]
    /// Cuánto crece el texto.
    let scale: CGFloat

    var rowHeight: CGFloat { Self.rowHeight(scale) }
    static func rowHeight(_ scale: CGFloat) -> CGFloat { (24 * scale).rounded() }
    static func headerHeight(_ scale: CGFloat) -> CGFloat { (28 * scale).rounded() }

    subscript(field: ListSort.Field) -> Column? { columns.first { $0.field == field } }

    /// - Parameter width: lo que mide la página.
    init(width: CGFloat, scale: CGFloat, showsPlays: Bool) {
        let room = max(0, width - Self.mark - Self.trailing)
        var fields = Self.order.filter { showsPlays || $0 != .plays }
        for field in Self.expendable where fields.reduce(0, { $0 + Self.minimum($1, scale) }) > room { fields.removeAll { $0 == field } }
        var widths = fields.map { max(Self.minimum($0, scale), Self.ideal($0) * scale) }
        let total = widths.reduce(0, +), texts = fields.indices.filter { Self.isText(fields[$0]) }
        if total > room {
            // Encogen lo que tienen de más sobre su mínimo, todas en la misma proporción. Las de números, si no basta con las de texto.
            var excess = total - room
            for group in [texts, fields.indices.filter { !Self.isText(fields[$0]) }] {
                let spare = group.reduce(0) { $0 + widths[$1] - Self.minimum(fields[$1], scale) }, part = spare > 0 ? min(1, excess / spare) : 0
                for index in group { widths[index] -= (widths[index] - Self.minimum(fields[index], scale)) * part }
                excess -= spare * part
            }
        } else {
            let sum = texts.reduce(0) { $0 + widths[$1] }
            for index in texts { widths[index] += (room - total) * widths[index] / sum }
        }
        var x = Self.mark
        columns = zip(fields, widths).map { field, width in
            defer { x += width.rounded(.down) }
            return Column(field: field, x: x, width: width.rounded(.down))
        }
        self.scale = scale
    }

    static func isText(_ field: ListSort.Field) -> Bool { switch field { case .title, .artist, .album, .genre: true; case .time, .favorite, .plays: false } }
    static func isTrailing(_ field: ListSort.Field) -> Bool { field == .time || field == .plays }

    private static func ideal(_ field: ListSort.Field) -> CGFloat {
        switch field {
        case .title: 260
        case .artist, .album: 150
        case .genre: 100
        case .time: 62
        case .plays: 64
        case .favorite: 30
        }
    }

    static func minimum(_ field: ListSort.Field, _ scale: CGFloat) -> CGFloat {
        let width: CGFloat = switch field {
        case .title: 120
        case .artist, .album: 64
        case .genre: 52
        case .time: 50
        case .plays: 48
        case .favorite: 30
        }
        return (width * scale).rounded()
    }
}
