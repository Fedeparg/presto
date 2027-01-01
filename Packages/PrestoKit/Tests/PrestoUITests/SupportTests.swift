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
    @Test(arguments: [(0, "0:00"), (499, "0:00"), (59_499, "0:59"), (59_500, "1:00"), (80_640, "1:21"), (147_000, "2:27"), (3_599_700, "1:00:00"), (3_600_000, "1:00:00"), (3_729_000, "1:02:09"), (-5, "0:00")])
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
    /// Desde la ventana mínima con el panel abierto (252 puntos de página) hasta que caben de sobra: ninguna se
    /// sale ni queda tan estrecha que no se lea.
    @Test(arguments: Array(stride(from: CGFloat(252), through: 900, by: 9)), [1, 1.25, 1.5, 2] as [CGFloat])
    func narrowPagesDropColumnsInsteadOfSquashingCards(_ width: CGFloat, textScale: CGFloat) {
        let layout = PageLayout(width: width, textScale: textScale), inside = width - 2 * PageLayout.margin
        #expect(layout.cardSide >= 120 && layout.cardSide <= inside)
        #expect(layout.largeCardWidth >= min(200, inside.rounded(.down)) && layout.largeCardWidth <= inside)
        #expect(CGFloat(layout.columns) * layout.cardSide + CGFloat(layout.columns - 1) * layout.gridSpacing <= inside)
        // Las filas de tarjetas grandes y las de pequeñas llevan el mismo ritmo, el de Música.
        #expect(layout.cardSpacing >= 14 && layout.gridSpacing >= 16 && abs(layout.largeCardSpacing - layout.cardSpacing) <= 4)
        for grid in [layout.categoryGrid(textScale: textScale), layout.grid(minimum: 220, most: 3, textScale: textScale)] {
            #expect(grid.columns >= 1 && grid.side.truncatingRemainder(dividingBy: 4) == 0 && grid.spacing >= 20)
            #expect(CGFloat(grid.columns) * grid.side + CGFloat(grid.columns - 1) * grid.spacing <= inside)
        }
    }

    @Test func categoriesFillThePage() {
        #expect(PageLayout(width: 1117).categoryGrid(textScale: 1).columns == 4 && PageLayout(width: 552).categoryGrid(textScale: 1).columns == 2)
        #expect(PageLayout(width: 1117).grid(minimum: 220, most: 3).columns == 3 && PageLayout(width: 252).grid(minimum: 220, most: 3).columns == 1)
    }

    @Test func theNarrowestPageHasOneColumn() {
        #expect(PageLayout(width: 252).columns == 1 && PageLayout(width: 252, textScale: 2).columns == 1)
        #expect(PageLayout(width: 552).columns == 3)
    }

    /// Medidas en capturas de Música: el ancho de la página, las pequeñas, su lado, el ancho de las grandes y la separación.
    @Test(arguments: [(772, 4, 159.5, 218, 16), (858, 4, 181, 246.8, 16), (1117, 5, 189.5, 241.7, 20), (1303, 6, 185.6, 254, 20)] as [(CGFloat, Int, CGFloat, CGFloat, CGFloat)])
    func matchesMusic(width: CGFloat, columns: Int, side: CGFloat, large: CGFloat, spacing: CGFloat) {
        let layout = PageLayout(width: width)
        #expect(layout.columns == columns && abs(layout.cardSpacing - spacing) <= 2 && abs(layout.largeCardSpacing - spacing) <= 2)
        #expect(abs(layout.cardSide - side) <= 2 && abs(layout.largeCardWidth - large) <= 2)
        #expect(abs(layout.largeCardHeight - layout.largeCardWidth * 4 / 3) <= 0.5)
    }

    @Test(arguments: Array(stride(from: CGFloat(500), through: 3000, by: 37)))
    func cardsFitAndTheNextOnePeeks(width: CGFloat) {
        let layout = PageLayout(width: width), pitch = layout.cardSide + layout.cardSpacing
        let peek = width - PageLayout.margin - CGFloat(layout.columns) * pitch
        #expect(peek >= PageLayout.peek && peek < PageLayout.peek + CGFloat(layout.columns), "asoma siempre lo mismo: \(peek)")
        #expect(layout.cardSide.rounded() == layout.cardSide && layout.largeCardWidth.rounded() == layout.largeCardWidth && layout.largeCardHeight.rounded() == layout.largeCardHeight, "sin medios puntos")
        #expect(CGFloat(layout.columns) * layout.cardSide + CGFloat(layout.columns - 1) * layout.gridSpacing <= width - 2 * PageLayout.margin)
        #expect(layout.columns <= 6 && layout.largeColumns <= 5, "en una ventana más ancha crecen, no hay más")
        #expect(layout.cardSide >= 120)
    }

    /// Como en Música: los vídeos son más anchos que los álbumes, y su miniatura, algo más baja.
    @Test(arguments: Array(stride(from: CGFloat(252), through: 3000, by: 37)))
    func videosAreWiderThanAlbums(width: CGFloat) {
        let layout = PageLayout(width: width), height = MediaCard.Shape.wide.size(width: layout.videoWidth).height
        // Con una sola columna no siempre hay sitio para más ancho.
        #expect(layout.videoWidth >= layout.cardSide * (layout.columns > 1 ? 1.1 : 1) && layout.videoWidth <= layout.cardSide * 1.75 && height <= layout.cardSide)
        #expect(layout.videoWidth <= width - 2 * PageLayout.margin && abs(layout.videoSpacing - layout.cardSpacing) <= 4)
    }

    /// Un vídeo suelto entre álbumes no deja la fila con dos altos.
    @Test func aVideoAmongAlbumsIsSquare() {
        let album = MediaCard(id: "1", title: "Disco"), video = MediaCard(id: "2", title: "Vídeo", shape: .wide)
        #expect(Shelf(id: "a", title: "", items: [video, video]).isOfVideos && !Shelf(id: "b", title: "", items: [album, video]).isOfVideos)
        #expect(!Shelf(id: "c", title: "", items: []).isOfVideos && video.inMixedRow.shape == .square && album.inMixedRow == album)
    }

    /// Al arrastrar el borde de la ventana: entre dos saltos, un punto más de ancho es como mucho uno más de una tarjeta
    /// a la siguiente, y las tarjetas cambian pocas veces.
    @Test func resizingIsSmooth() {
        let layouts = stride(from: CGFloat(500), through: 3000, by: 1).map { PageLayout(width: $0) }
        var jumps = 0, largeJumps = 0
        for (old, new) in zip(layouts, layouts.dropFirst()) {
            let step = new.cardSide + new.cardSpacing - old.cardSide - old.cardSpacing, largeStep = new.largeCardWidth + new.largeCardSpacing - old.largeCardWidth - old.largeCardSpacing
            if new.columns == old.columns { #expect((0...1).contains(step) && [0, 4].contains(new.cardSide - old.cardSide)) } else { jumps += 1 }
            if !(0...1).contains(largeStep) { largeJumps += 1 }
        }
        let inSix = layouts.filter { $0.columns == 6 && $0.width < 1800 }
        #expect(zip(inSix, inSix.dropFirst()).count { $0.cardSide != $1.cardSide } <= 26, "una de cada 24 veces")
        #expect(jumps == 3 && largeJumps <= 4, "saltan \(jumps) y \(largeJumps) veces")
    }

    /// Cada escalón es otra dirección y otra descarga.
    @Test func resizingAsksForFewImages() {
        #expect(ArtworkStep.size(185) == 200 && ArtworkStep.size(200) == 200 && ArtworkStep.size(200.5) == 220)
        let widths = stride(from: CGFloat(1200), through: 1512, by: 1).map { PageLayout(width: $0).cardSide }
        #expect(widths.allSatisfy { ArtworkStep.size($0) >= $0 && ArtworkStep.size($0) < $0 + ArtworkStep.points }, "nunca se amplía")
        #expect(Set(widths).count > 10 && Set(widths.map(ArtworkStep.size)).count <= 4)
    }

    /// Con la ventana justo en un corte, un punto de más y uno de menos no cambian nada; pasándose, sí, y una sola vez.
    @Test(arguments: [480, 700, 718, 1000, 1200] as [CGFloat])
    @MainActor func aroundACutTheSizeHolds(cut: CGFloat) {
        for start in [cut - 40, cut + 40] {
            let memory = PageLayoutMemory()
            _ = memory.layout(width: start, textScale: 1)
            let there = stride(from: start, to: cut, by: start < cut ? 1 : -1).map { memory.layout(width: $0, textScale: 1) }.last!
            for shake in [0, 1, -1, 2, -2, 5, -5, 0] as [CGFloat] {
                let now = memory.layout(width: cut + shake, textScale: 1)
                #expect(now.columns == there.columns && abs(now.largeCardWidth - there.largeCardWidth) <= 4 && abs(now.cardSide - there.cardSide) <= 4, "\(cut + shake)")
            }
            let end = 2 * cut - start
            for width in stride(from: cut, through: end, by: start < cut ? 1 : -1) { _ = memory.layout(width: width, textScale: 1) }
            #expect(memory.layout(width: end, textScale: 1).tier == PageLayout(width: end).tier, "pasado de sobra, lo de siempre")
        }
    }

    /// Abrir y cerrar la cola deja la página como estaba, también cerca de un corte. Poner la ventana de otro tamaño de
    /// una vez no arrastra lo de antes.
    @MainActor @Test func closingThePanelBringsTheSizeBack() {
        let memory = PageLayoutMemory()
        _ = memory.layout(width: 600, textScale: 1)
        let before = memory.layout(width: 1205, textScale: 1)
        #expect(before == PageLayout(width: 1205) && before.columns == 6)
        for width in stride(from: CGFloat(1205), through: 885, by: -10) { _ = memory.layout(width: width, textScale: 1, hasPanel: true) }
        for width in stride(from: CGFloat(895), to: 1205, by: 10) { _ = memory.layout(width: width, textScale: 1) }
        #expect(memory.layout(width: 1205, textScale: 1) == before && memory.layout(width: 1205, textScale: 1) == before)
        #expect(memory.layout(width: 1195, textScale: 1).columns == 6)
    }

    /// Con el panel abierto hay las mismas tarjetas, más pequeñas, mientras quepan: así solo encogen. De golpe, como lo
    /// hace la ventana, y a pasos.
    @MainActor @Test(arguments: [1326, 1205, 900] as [CGFloat]) func thePanelKeepsTheColumns(width: CGFloat) {
        let memory = PageLayoutMemory()
        let before = memory.layout(width: width, textScale: 1)
        let now = memory.layout(width: width - 270, textScale: 1, hasPanel: true)
        #expect(now.columns == before.columns && now.cardSide < before.cardSide && now.cardSide >= 116, "\(before.columns) → \(now.columns), \(now.cardSide)")
        #expect(memory.layout(width: width, textScale: 1) == before)
    }
}

struct UniqueItemsTests {
    @Test func repeatedItemsGetDifferentIdentifiers() throws {
        let rows = ["a", "b", "a", "a"].map { TrackRow(id: $0, title: $0, artist: "") }
        let items = uniqueItems(rows)
        try #require(Set(items.map(\.id)).count == 4)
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
        #expect(spanish.localizedString(forKey: L10n.recentlyAdded.rawValue, value: nil, table: nil) == "Añadido recientemente")
        #expect(spanish.localizedString(forKey: L10n.musicVideos.rawValue, value: nil, table: nil) == "Videoclips")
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
#if !PRESTO_PUBLICA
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
#endif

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
}

struct AccessibilityTests {
    @Test func increasedContrastBrightensTheOtherLines() {
        #expect(LyricsStyle.dimmed(.increased, colorScheme: .dark) > LyricsStyle.dimmed(.standard, colorScheme: .dark))
    }
}

struct SystemColorTests {
    /// SwiftUI tiene los suyos para todo lo que pinta la interfaz; lo que siga siendo de AppKit va en la tabla de
    /// excepciones de `docs/fases/fase-8-integracion.md`.
    @Test func theInterfaceUsesTheColorsOfSwiftUI() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/PrestoUI")
        let files = (FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" && $0.lastPathComponent != "SelectionInk.swift" }
        #expect(files.count > 50)
        for file in files { #expect(try !String(contentsOf: file, encoding: .utf8).contains("Color(nsColor:"), "\(file.lastPathComponent)") }
    }
}
