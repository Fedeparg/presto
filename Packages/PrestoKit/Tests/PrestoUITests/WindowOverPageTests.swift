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

    /// En modo oscuro la página también lo es: nada de lo que va encima cambia de modo, tampoco con una carátula clara.
    @Test func enOscuroTodoSigueEnOscuro() async throws {
        let (mounted, model) = await mount(.album(id: "7", library: false), album("f16e70"))
        defer { mounted.close() }
        let root = try #require(model), bar = try #require(mounted.window.standardWindowButton(.closeButton)?.superview?.superview)
        #expect(await mounted.until { root.page(for: root.navigation.current).coverPalette(in: .dark) != nil })
        await mounted.settle()
        #expect(bar.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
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
