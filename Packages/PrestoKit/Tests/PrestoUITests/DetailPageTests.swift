import SwiftUI
import Testing
@testable import PrestoUI

@Suite("Los discos de un álbum")
struct DiscHeadingsTests {
    private func tracks(_ places: [(Int?, Int)]) -> [TrackRow] {
        places.enumerated().map { TrackRow(id: "\($0)", title: "Canción \($0)", artist: "Ana", place: AlbumPlace(disc: $1.0, track: $1.1)) }
    }

    @Test func soloSeSeparanSiHayVarios() {
        let two = tracks([(1, 1), (1, 2), (2, 1), (2, 2)]), one = tracks([(1, 1), (1, 2)])
        #expect(DiscHeadings(two, of: two).starts == [0: 1, 2: 2])
        #expect(DiscHeadings(one, of: one).isEmpty)
        #expect(DiscHeadings([], of: []).isEmpty)
    }

    /// Lo que queda es de un solo disco: hay que decir cuál, que los números se repiten.
    @Test func buscandoSeSigueSabiendoDeCuálEs() {
        let all = tracks([(1, 1), (1, 2), (2, 1), (2, 2)])
        #expect(DiscHeadings([all[3]], of: all).starts == [0: 2])
    }
}

@MainActor
@Suite("La página de un álbum, montada", .alone)
struct DetailPageMountedTests {
    private func mount(_ content: PageContent, _ route: Route = .album(id: "7", library: false), size: CGSize = CGSize(width: 900, height: 900)) async -> (window: Mounted, page: PageModel, source: RecordingSource) {
        let source = RecordingSource()
        source.page = content
        let root = RootModel(source: source, initialRoute: route, isDebugPanelVisible: false, defaults: .temporary())
        let page = root.page(for: root.navigation.current)
        page.say = { _ in }
        let window = Mounted(PageView(page: page).environment(root).environment(\.pageLayout, PageLayout(width: size.width)).environment(\.pageBreakpoints, PageBreakpoints(width: size.width)), size: size, isAccessible: true)
        await window.settle()
        return (window, page, source)
    }

    private func track(_ id: Int, disc: Int = 1, isExplicit: Bool = false) -> TrackRow {
        TrackRow(id: "\(id)", number: id, title: "Canción \(id)", artist: "Ana", album: "Costa", isExplicit: isExplicit, place: AlbumPlace(disc: disc, track: id))
    }

    @Test func dosDiscosConSuTítulo() async {
        let (window, _, _) = await mount(.detail(DetailHeader(title: "Costa", subtitle: "Ana"), tracks: [track(1), track(2), track(1, disc: 2)], more: []))
        defer { window.close() }
        #expect(window.element(L10n.discNumber.text("1")) != nil && window.element(L10n.discNumber.text("2")) != nil)
    }

    @Test func elTítuloDiceSiEsExplícito() async {
        let (window, page, _) = await mount(.detail(DetailHeader(title: "Costa", subtitle: "Ana"), tracks: [track(1), track(2, isExplicit: true)], more: []))
        defer { window.close() }
        #expect(window.element("Costa, \(L10n.explicit.text)") != nil)
        page.filter("canción 1")
        #expect(await window.until { page.shown?.tracks.count == 1 && window.element("Costa, \(L10n.explicit.text)") != nil }, "lo es el álbum, no lo que se ve de él")
    }

    @Test(arguments: [(3, false), (400, true)])
    func laDescripciónSoloSeAmplíaSiNoCabe(words: Int, isLong: Bool) async {
        let text = Array(repeating: "palabra", count: words).joined(separator: " ")
        let (window, _, _) = await mount(.detail(DetailHeader(title: "Costa", subtitle: "Ana", description: text), tracks: [track(1)], more: []))
        defer { window.close() }
        #expect(await window.until { (window.element(L10n.descriptionShowAll.text) != nil) == isLong })
        #expect(window.elements.filter { $0.label == text || $0.value == text }.count == 1, "la copia con la que se mide no se lee")
    }

    /// El texto va con el color de la página, que en claro puede ser oscuro: al revés no se leería. Y las barritas,
    /// que llevan color propio, también se tienen que ver.
    @Test(arguments: [("f16e70", true, false), ("f16e70", false, true), ("2f0d16", false, false)])
    func elTextoSeLeeSobreElColor(cover: String, isWindowDark: Bool, isTextBlack: Bool) async throws {
        let source = RecordingSource(), route = Route.album(id: "7", library: false), size = CGSize(width: 700, height: 600)
        source.page = .detail(DetailHeader(title: "Costa", subtitle: "Ana", artwork: ArtworkSpec(urlTemplate: "", backgroundHex: cover)), tracks: [track(1), track(2)], more: [])
        source.favorites?.set(track: "2", true)
        let player = PlayerBarModel(nowPlaying: NowPlaying(id: "e", trackIDs: ["1"], title: "Canción 1", artist: "Ana", isPlaying: true, position: 1, duration: 200))
        let root = RootModel(source: source, initialRoute: route, player: player, isDebugPanelVisible: false, defaults: .temporary()), page = root.page(for: root.navigation.current)
        page.say = { _ in }
        let window = Mounted(PageView(page: page).environment(root).environment(\.pageLayout, PageLayout(width: size.width)).environment(\.pageBreakpoints, PageBreakpoints(width: size.width)), size: size)
        defer { window.close() }
        window.window.appearance = NSAppearance(named: isWindowDark ? .darkAqua : .aqua)
        #expect(await window.until { !window.views(EqualizerView.self).isEmpty })
        await window.settle(10)
        let pixels = try window.pixels()
        let black = pixels.count { max($0.red, $0.green, $0.blue) < 0.2 }, white = pixels.count { min($0.red, $0.green, $0.blue) > 0.8 }
        #expect(isTextBlack ? black > 100 && black > 20 * white : white > 100, "\(black) puntos negros y \(white) blancos")
        // La estrella va gris, como en Música: amarillo no hay en ningún sitio.
        #expect(!pixels.contains { $0.red > 0.85 && $0.green > 0.7 && $0.blue < 0.35 })
        let bar = try #require(window.views(EqualizerView.self).first?.layer?.sublayers?.first?.backgroundColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB))
        let shown = HexColor(red: bar.redComponent, green: bar.greenComponent, blue: bar.blueComponent)
        #expect(shown.contrast(with: try #require(CoverPalette(HexColor(cover), in: isWindowDark ? .dark : .light)).background) >= 3, "\(shown)")
    }

    /// «…» va gris como la duración, en reposo, que es un dibujo, y con el ratón encima, que es el menú.
    @Test(arguments: ["ffffff", "080d1e"], [false, true])
    func losPuntosDeUnaCanciónVanGrises(cover: String, isPointed: Bool) async throws {
        UIAutomation.simulatesHover = isPointed
        defer { UIAutomation.simulatesHover = false }
        let header = DetailHeader(title: "Costa", subtitle: "Ana", artwork: ArtworkSpec(urlTemplate: "", backgroundHex: cover)), size = CGSize(width: 700, height: 600)
        let (window, _, _) = await mount(.detail(header, tracks: [track(1)], more: []), size: size)
        defer { window.close() }
        window.window.appearance = NSAppearance(named: .aqua)
        await window.settle(10)
        let row = try #require(window.elements.first { $0.label.contains("Canción 1") }), y = window.window.frame.maxY - row.frame.midY
        let view = try #require(window.window.contentView), bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / size.width, palette = try #require(CoverPalette(HexColor(cover), in: .light))
        var strongest = 1.0
        for x in Int(630 * scale)..<Int(680 * scale) {
            for y in Int((y - 8) * scale)..<Int((y + 8) * scale) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                strongest = max(strongest, HexColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent).contrast(with: palette.background))
            }
        }
        // Son tres puntos pequeños y la copia no da el color exacto: basta con cuál de los dos es.
        let grey = palette.secondary.contrast(with: palette.background), title = palette.primary.contrast(with: palette.background)
        #expect(grey >= 4.49 && strongest > 3 && strongest < (grey + title) / 2, "\(strongest), y el gris \(grey)")
    }

    /// Las cabeceras ordenan, dicen cómo está y solo salen donde hay columnas.
    @Test func lasCabecerasDeUnaPlaylistOrdenan() async throws {
        let rows = [("b", "Eva"), ("c", "Ana"), ("a", "Zoe")].map { TrackRow(id: $0.0, title: "Tema \($0.0)", artist: $0.1, album: "Costa", artwork: ArtworkSpec(urlTemplate: "")) }
        let content = PageContent.detail(DetailHeader(title: "Lista"), tracks: rows, more: [])
        let (window, page, _) = await mount(content, .playlist(id: "p.1", library: true))
        defer { window.close() }
        let name = "\(L10n.sortBy.text) \(L10n.columnArtist.text)"
        #expect(try #require(window.element(name)).value == "")
        window.element(name)?.press()
        #expect(page.shown?.tracks.map(\.id) == ["c", "b", "a"])
        #expect(await window.until { window.element(name)?.value == L10n.sortAscending.text })
        window.element(name)?.press()
        #expect(page.shown?.tracks.map(\.id) == ["a", "b", "c"])
        #expect(await window.until { window.element(name)?.value == L10n.sortDescending.text })
        window.element(name)?.press()
        #expect(page.shown?.tracks.map(\.id) == ["b", "c", "a"], "otra vez, el de la playlist")

        // En los resultados de una búsqueda («Ver todo») no se ordena: son títulos, también para VoiceOver.
        let found = await mount(.tracks(title: "mar", rows), .shelf(id: "library-search:mar", title: "mar"))
        defer { found.window.close() }
        #expect(await found.window.until { found.window.elements.contains { $0.label == L10n.columnArtist.text || $0.value == L10n.columnArtist.text } })
        #expect(found.window.element(name) == nil)

        let narrow = await mount(content, .playlist(id: "p.1", library: true), size: CGSize(width: 480, height: 900))
        defer { narrow.window.close() }
        #expect(narrow.window.element(name) == nil)
    }
}
