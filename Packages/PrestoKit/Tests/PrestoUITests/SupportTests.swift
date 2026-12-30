import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import PrestoUI

struct RouteNameTests {
    @Test(arguments: [
        Route.search, .home, .browse, .radio, .recentlyAdded, .libraryArtists, .libraryAlbums, .librarySongs, .libraryPlaylists, .pins, .libraryMusicVideos, .madeForYou,
        .album(id: "123", library: false), .album(id: "l.a:b", library: true), .playlist(id: "pl.x", library: false),
        .playlist(id: "p.y", library: true), .artist(id: "9", library: false), .artist(id: "r.1", library: true), .station(id: "ra.1"),
    ])
    func roundTrips(route: Route) {
        #expect(Route(name: route.name) == route)
    }

    @Test(arguments: ["", "nope", "album:", ":1", "otra:1"])
    func rejectsUnknownNames(name: String) {
        #expect(Route(name: name) == nil)
    }
}

struct DurationTextTests {
    @Test(arguments: [(0, "0:00"), (59_999, "0:59"), (147_000, "2:27"), (3_600_000, "1:00:00"), (3_729_000, "1:02:09"), (-5, "0:00")])
    func formats(milliseconds: Int, expected: String) {
        #expect(DurationText.format(milliseconds: milliseconds) == expected)
    }
}

struct HexColorTests {
    @Test func parsesWithAndWithoutHash() {
        #expect(HexColor("ff8000") == HexColor("#FF8000"))
        #expect(HexColor("ff8000")?.red == 1)
        #expect(HexColor("ff8000")?.blue == 0)
    }

    @Test(arguments: [nil, "", "fff", "gggggg", "+12345", "1234567"] as [String?])
    func rejectsInvalid(hex: String?) {
        #expect(HexColor(hex) == nil)
    }

    @Test func knowsWhichTextColorFits() {
        #expect(HexColor("ffffff")?.isLight == true)
        #expect(HexColor("101040")?.isLight == false)
    }
}

struct PageLayoutTests {
    /// La ventana mínima con el panel abierto: dos tarjetas enteras, sin salirse de la página.
    @Test(arguments: [283.0, 300, 330, 400]) func narrowPagesKeepTheirCardsInside(_ width: Double) {
        let layout = PageLayout(width: width)
        #expect(layout.columns == 2)
        #expect(PageLayout.margin + 2 * layout.cardSide + layout.cardSpacing <= width)
        #expect(PageLayout.margin + 2 * layout.largeCardWidth + layout.largeCardSpacing <= width)
        #expect(2 * PageLayout.margin + 2 * layout.cardSide + layout.gridSpacing <= width)
    }

    @Test func matchesMusicAtItsReferenceWidth() {
        // Ancho del contenido en las capturas de Music.app: cinco tarjetas de unos 189 puntos y cuatro grandes de 242.
        let layout = PageLayout(width: 1117)
        #expect(layout.columns == 5)
        #expect(abs(layout.cardSide - 189) <= 4)
        #expect(abs(layout.largeCardWidth - 242) <= 4)
    }

    @Test(arguments: Array(stride(from: CGFloat(500), through: 2600, by: 37)))
    func cardsFitAndSizesAreQuantized(width: CGFloat) {
        let layout = PageLayout(width: width)
        let gaps = CGFloat(layout.columns - 1)
        #expect(layout.cardSide.truncatingRemainder(dividingBy: 4) == 0)
        #expect(layout.cardSpacing >= 18)
        #expect(CGFloat(layout.columns) * layout.cardSide + gaps * layout.cardSpacing <= width - PageLayout.margin - PageLayout.peek)
        #expect(CGFloat(layout.columns) * layout.cardSide + gaps * layout.gridSpacing <= width - 2 * PageLayout.margin)
        #expect((150...260).contains(layout.cardSide))
    }
}

struct UniqueItemsTests {
    @Test func repeatedItemsGetDifferentIdentifiers() {
        let rows = ["a", "b", "a", "a"].map { TrackRow(id: $0, title: $0, artist: "") }
        let items = uniqueItems(rows)
        #expect(Set(items.map(\.id)).count == 4)
        #expect(items[0].id == "a")
        #expect(items.map(\.index) == [0, 1, 2, 3])
    }
}

struct LocalizationTests {
    @Test(arguments: ["en", "es"])
    func everyKeyIsTranslated(language: String) throws {
        let path = try #require(Bundle.module(for: language))
        for key in L10n.allCases {
            let text = path.localizedString(forKey: key.rawValue, value: "∅", table: nil)
            #expect(text != "∅" && !text.isEmpty, "falta \(key.rawValue) en \(language)")
        }
    }

    @Test func spanishUsesMusicNames() throws {
        let spanish = try #require(Bundle.module(for: "es"))
        #expect(spanish.localizedString(forKey: L10n.browse.rawValue, value: nil, table: nil) == "Novedades")
        #expect(spanish.localizedString(forKey: L10n.recentlyAdded.rawValue, value: nil, table: nil) == "Añadidos recientemente")
    }
}

private extension Bundle {
    static func module(for language: String) -> Bundle? {
        L10n.bundle.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
    }
}

struct NowPlayingTests {
    @Test func advancesOnlyWhilePlaying() {
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        var now = NowPlaying(id: "1", title: "", artist: "", isPlaying: true, position: 50, positionDate: start, duration: 200)
        #expect(now.progress(at: start) == 0.25)
        #expect(now.progress(at: start.addingTimeInterval(50)) == 0.5)
        #expect(now.progress(at: start.addingTimeInterval(1000)) == 1)
        now.isPlaying = false
        #expect(now.progress(at: start.addingTimeInterval(50)) == 0.25)
        now.duration = nil
        #expect(now.progress(at: start) == 0)
    }
}

struct SnapshotRequestTests {
    @Test func readsTheEnvironment() throws {
        let request = try #require(SnapshotRequest(environment: [
            "PRESTO_SNAPSHOT": "/tmp/a.png", "PRESTO_ROUTE": "album:7", "PRESTO_APPEARANCE": "light",
            "PRESTO_SNAPSHOT_PHASE": "skeleton", "PRESTO_SNAPSHOT_SIZE": "900x600", "PRESTO_DEBUG_PANEL": "1",
        ]))
        #expect(request.file.path() == "/tmp/a.png")
        #expect(request.route == .album(id: "7", library: false))
        #expect(request.isDark == false)
        #expect(request.phase == .skeleton)
        #expect(request.windowSize == CGSize(width: 900, height: 600))
        #expect(request.showsDebugPanel)
    }

    @Test func isAbsentWithoutAFile() {
        #expect(SnapshotRequest(environment: ["PRESTO_ROUTE": "home"]) == nil)
    }
}

@MainActor
struct HoverPrefetcherTests {
    @Test func prefetchesOncePerRoute() async throws {
        var requested: [Route] = []
        let prefetcher = HoverPrefetcher(dwell: .milliseconds(10)) { requested.append($0) }
        for _ in 0..<5 { prefetcher.hover(.home, isInside: true) }
        // Con el Mac cargado, los 10 ms pueden ser muchos más.
        for _ in 0..<500 where requested.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        prefetcher.hover(.home, isInside: false)
        prefetcher.hover(.home, isInside: true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(requested == [.home])
    }

    @Test func passingOverQuicklyDoesNothing() async throws {
        var requested: [Route] = []
        let prefetcher = HoverPrefetcher(dwell: .milliseconds(200)) { requested.append($0) }
        prefetcher.hover(.home, isInside: true)
        prefetcher.hover(.home, isInside: false)
        prefetcher.hover(.radio, isInside: true)
        // El aviso de salida de una tarjeta puede llegar después del de entrada en la siguiente.
        prefetcher.hover(.home, isInside: false)
        for _ in 0..<500 where requested.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(requested == [.radio])
    }
}

struct KeyboardStepTests {
    @Test func arrowsStayInsideTheGrid() {
        // Diez tarjetas en filas de cuatro.
        func go(_ index: Int, _ direction: MoveCommandDirection) -> Int? { KeyboardStep.target(from: index, direction, columns: 4, count: 10) }
        #expect(go(0, .left) == nil && go(0, .up) == nil)
        #expect(go(0, .right) == 1 && go(0, .down) == 4 && go(5, .up) == 1)
        #expect(go(7, .down) == nil, "debajo no hay ninguna")
        #expect(go(9, .right) == nil)
    }

    @Test func aRowHasNothingAboveOrBelow() {
        #expect(KeyboardStep.target(from: 2, .down, columns: 5, count: 5) == nil)
        #expect(KeyboardStep.target(from: 2, .up, columns: 5, count: 5) == nil)
    }

    @Test func revealingMovesAsLittleAsPossible() {
        // Tarjetas de 100 cada 120 puntos, con 340 a la vista: caben tres.
        func offset(_ index: Int, from offset: CGFloat) -> CGFloat { KeyboardStep.offset(revealing: index, from: offset, step: 120, itemWidth: 100, visibleWidth: 340) }
        #expect(offset(1, from: 0) == 0)
        #expect(offset(3, from: 0) == 120)
        #expect(offset(1, from: 240) == 120)
    }
}

struct AccessibilityTests {
    @Test func increasedContrastBrightensTheOtherLines() {
        #expect(LyricsStyle.dimmed(.increased) > LyricsStyle.dimmed(.standard))
    }
}
