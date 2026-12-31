import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// La ventana entera: lo que va encima de la página tiene que ser de la que se ve.
@MainActor
@Suite("La ventana sobre la página", .serialized)
struct WindowOverPageTests {
    private let source = RecordingSource()

    private func mount(_ route: Route, _ content: PageContent, isDark: Bool = true) async -> (window: Mounted, root: RootModel?) {
        source.page = content
        let previous = UIAutomation.root, player = PlayerBarModel(nowPlaying: NowPlaying(id: "x", title: "Otra", artist: "Eva", isPlaying: false, position: 60, duration: 200))
        let mounted = Mounted(RootView(source: source, initialRoute: route, player: player), size: CGSize(width: 1000, height: 700), styleMask: [.titled, .closable, .fullSizeContentView])
        mounted.window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        #expect(await mounted.until { UIAutomation.root !== previous && UIAutomation.root?.player === player })
        return (mounted, UIAutomation.root)
    }

    private func album(_ cover: String) -> PageContent {
        .detail(DetailHeader(title: "Costa", subtitle: "Ana", artwork: ArtworkSpec(urlTemplate: "", backgroundHex: cover)), tracks: [TrackRow(id: "1", title: "Faro", artist: "Ana")], more: [])
    }

    private func field(_ mounted: Mounted) -> NSSearchToolbarItem? { mounted.window.toolbar?.items.lazy.compactMap { $0 as? NSSearchToolbarItem }.first }

    @Test func laBarraYSuCampoSonDeLaPáginaQueSeVe() async throws {
        let (mounted, model) = await mount(.librarySongs, .tracks(title: "Canciones", [TrackRow(id: "1", title: "Faro", artist: "Ana")]))
        defer { mounted.close() }
        let root = try #require(model)
        #expect(await mounted.until { root.toolbarPage === root.page(for: root.navigation.current) && field(mounted) != nil }, "sale solo, sin que nadie lo pida")
        source.page = .shelves(title: "Inicio", [])
        root.select(section: .home)
        #expect(await mounted.until { root.toolbarPage?.route == .home && field(mounted) == nil })
    }

    /// En modo oscuro, una página clara lleva la barra y la cápsula en claro; al salir de ella, vuelven.
    @Test func laBarraYLaCápsulaSeLeenSobreUnaPáginaClara() async throws {
        let (mounted, model) = await mount(.album(id: "7", library: false), album("f16e70"))
        defer { mounted.close() }
        let root = try #require(model), bar = try #require(mounted.window.standardWindowButton(.closeButton)?.superview?.superview)
        func isDark(_ view: NSView) -> Bool { view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
        #expect(await mounted.until { !isDark(bar) })
        #expect(await mounted.until { field(mounted).map { !isDark($0.searchField) } == true })
        #expect(mounted.window.contentView.map(isDark) == true, "el resto de la ventana no cambia")
        source.page = album("2f0d16")
        root.open(.album(id: "8", library: false))
        #expect(await mounted.until { isDark(bar) })
        root.goBack()
        #expect(await mounted.until { !isDark(bar) })
        // Con la letra encima, la página no se ve.
        root.toggleLyricsFullScreen()
        #expect(await mounted.until { isDark(bar) })
    }

    /// El cristal recolorea lo que lleva encima al componerse, y eso no sale en ningún mapa de bits: se mira que la
    /// ventana le ponga a la cápsula el modo de la página y, aparte, cuál es.
    @Test func laCápsulaVaConLaPágina() async throws {
        let before = BodyCount.counts["PlayerOverPage", default: 0]
        let whole = await mount(.album(id: "7", library: false), album("f16e70")).window
        #expect(BodyCount.counts["PlayerOverPage", default: 0] != before)
        whole.close()
        final class Seen { var schemes: [ColorScheme] = [] }
        struct Probe: View {
            let seen: Seen
            @Environment(\.colorScheme) private var scheme
            var body: some View { let _ = seen.schemes.append(scheme); Color.clear }
        }
        for (cover, expected) in [("f16e70", ColorScheme.light), ("2f0d16", .dark)] {
            source.page = album(cover)
            let root = RootModel(source: source, initialRoute: .album(id: "7", library: false), isDebugPanelVisible: false, defaults: .temporary()), seen = Seen()
            let mounted = Mounted(Probe(seen: seen).floatsOverPage(of: root))
            defer { mounted.close() }
            mounted.window.appearance = NSAppearance(named: .darkAqua)
            #expect(await mounted.until { seen.schemes.last == expected }, "\(cover)")
        }
    }

    /// Sobre el cristal con el color de la página, el de énfasis no se distingue: lo encendido lleva un fondo.
    @Test(arguments: [false, true]) func loEncendidoSeVeSobreElCristalConColor(isTinted: Bool) async throws {
        let mounted = Mounted(PlayerButton(label: .debugPanel, symbol: "list.bullet", size: 14, isOn: true, action: {}).environment(\.isOnTintedGlass, isTinted).background(.white), size: CGSize(width: 60, height: 60))
        defer { mounted.close() }
        mounted.window.appearance = NSAppearance(named: .aqua)
        await mounted.settle()
        let pixels = try mounted.pixels()
        let colored = pixels.count { max($0.red, $0.green, $0.blue) - min($0.red, $0.green, $0.blue) > 0.3 }
        #expect(isTinted ? colored == 0 : colored > 0, "\(colored) puntos de color")
        #expect(isTinted == (pixels.count { $0.red > 0.7 && $0.red < 0.97 } > 50), "el fondo")
    }
}
