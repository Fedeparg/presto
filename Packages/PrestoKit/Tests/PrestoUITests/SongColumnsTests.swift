import Foundation
import Testing
@testable import PrestoUI

/// El reparto de las columnas de Canciones.
struct SongColumnsTests {
    private func fields(_ columns: SongColumns) -> [ListSort.Field] { columns.columns.map(\.field) }
    private func end(_ columns: SongColumns) -> CGFloat { columns.columns.last.map { $0.x + $0.width } ?? 0 }

    @Test func sinTocarlasLlenanLaPágina() {
        let columns = SongColumns(width: 1100, scale: 1, showsPlays: true)
        #expect(fields(columns) == [.title, .time, .artist, .album, .genre, .favorite, .plays])
        #expect(end(columns) <= 1100 - SongColumns.trailing && end(columns) > 1085)
        for (one, next) in zip(columns.columns, columns.columns.dropFirst()) { #expect(one.x + one.width == next.x) }
        // Los números no crecen: el sitio es para los textos.
        #expect(columns[.time]?.width == SongColumns(width: 2000, scale: 1, showsPlays: true)[.time]?.width)
    }

    @Test func sinReproduccionesNoHayColumna() {
        #expect(SongColumns(width: 1100, scale: 1, showsPlays: false)[.plays] == nil)
    }

    /// Estrecha, primero encogen y luego se quitan; el título no falta nunca, ni con la letra al doble.
    @Test(arguments: [CGFloat(1), 1.5, 2]) func estrechaCabeSiempre(scale: CGFloat) {
        for width in stride(from: CGFloat(420), through: 1400, by: 20) {
            let columns = SongColumns(width: width, scale: scale, showsPlays: true)
            #expect(end(columns) <= width && columns[.title] != nil && columns[.favorite] != nil, "\(width)")
            for column in columns.columns { #expect(column.width >= SongColumns.minimum(column.field, scale) - 1, "\(column.field) a \(width)") }
        }
        #expect(fields(SongColumns(width: 420, scale: 1, showsPlays: true)).contains(.artist))
    }
}
