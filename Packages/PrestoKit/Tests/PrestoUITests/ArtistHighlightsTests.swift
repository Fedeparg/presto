import CoreGraphics
import SwiftUI
import Testing
@testable import PrestoUI

struct ArtistHighlightsLayoutTests {
    /// Los cambios de número de columnas de la web de Apple, por el ancho de la página.
    @Test(arguments: [(540, 1), (739, 1), (740, 2), (999, 2), (1000, 3), (1319, 3), (1320, 4), (2400, 4)])
    func columnsDependOnTheWidth(width: Int, columns: Int) {
        let layout = ArtistHighlightsLayout(width: CGFloat(width))
        #expect(layout.columns == columns && layout.isStacked == (columns == 1))
        // Llenan el ancho entre los márgenes, sin pasarse.
        let used = CGFloat(columns) * layout.step - ArtistHighlightsLayout.gap, available = CGFloat(width) - 2 * PageLayout.margin
        #expect(used <= available && used > available - CGFloat(columns))
    }

    @Test(arguments: [(0, 0), (1, 1), (3, 1), (4, 2), (12, 4), (24, 8)])
    func songsFillColumnsOfThree(songs: Int, columns: Int) {
        #expect(ArtistHighlightsLayout.columns(for: songs) == columns)
    }

    @Test func rowsGrowWithTheText() {
        let normal = ArtistHighlightsLayout(width: 1106), large = ArtistHighlightsLayout(width: 1106, textScale: 1.5)
        #expect(normal.rowHeight == 54 && large.rowHeight == 81 && large.titleHeight == 30)
        // La carátula del lanzamiento cabe en lo que ocupan las tres filas.
        #expect(normal.songsHeight >= ArtistHighlightsLayout.releaseSide)
    }

    /// 7 canciones: dos columnas enteras y una con una sola.
    @Test(arguments: [
        (nil, .down, 0), (nil, .right, 0),
        (0, .down, 1), (2, .down, 2), (6, .down, 6),
        (3, .up, 3), (4, .up, 3), (0, .up, 0),
        (0, .right, 3), (4, .right, 6), (5, .right, 6), (6, .right, 6),
        (6, .left, 3), (5, .left, 2), (1, .left, 1),
    ] as [(Int?, MoveCommandDirection, Int)])
    func arrowsMoveThroughTheGrid(current: Int?, direction: MoveCommandDirection, expected: Int) {
        #expect(TrackStep.next(from: current, direction, count: 7, rows: 3) == expected)
    }

    @Test func aPlainListOnlyGoesUpAndDown() {
        #expect(TrackStep.next(from: 2, .down, count: 7, rows: nil) == 3)
        #expect(TrackStep.next(from: 6, .down, count: 7, rows: nil) == 6)
        #expect(TrackStep.next(from: 2, .right, count: 7, rows: nil) == 2)
        #expect(TrackStep.next(from: nil, .down, count: 0, rows: 3) == nil)
    }

    @Test func aChosenColumnScrollsJustEnough() {
        #expect(ScrollSteps.first(toReveal: 1, first: 0, visible: 3) == nil)
        #expect(ScrollSteps.first(toReveal: 3, first: 0, visible: 3) == 1)
        #expect(ScrollSteps.first(toReveal: 1, first: 4, visible: 3) == 1)
        #expect(ScrollSteps.snapped(520, step: 352) == 352 && ScrollSteps.snapped(529, step: 352) == 704)
    }

    @Test @MainActor func theArrowsAndTheMenuFindTheSongsOfAnArtist() {
        let songs = (0..<4).map { TrackRow(id: "\($0)", title: "Canción \($0)", artist: "Ana") }
        let content = PageContent.artist(ArtistHeader(name: "Ana", highlights: ArtistHighlights(title: "Populares", songs: songs, details: Array(repeating: "", count: 4))), [Shelf(id: "a", title: "", items: [MediaCard(id: "1", title: "Uno")])])
        #expect(content.tracks == songs && content.elementCount == 5)
    }
}
