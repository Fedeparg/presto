import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// La ventana entera: lo que va encima de la página tiene que ser de la que se ve.
@MainActor
@Suite("La ventana sobre la página", .alone)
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

    /// En claro, la cápsula es oscura sobre un álbum oscuro. Con una carátula clara, sin color o con «Aumentar contraste», como la ventana.
    @Test func laCápsulaVaComoLaPágina() async throws {
        let (mounted, model) = await mount(.album(id: "7", library: false), album("080d1e"), isDark: false)
        defer { mounted.close() }
        let root = try #require(model)
        func scheme(_ window: ColorScheme, _ contrast: ColorSchemeContrast = .standard) -> ColorScheme { root.page(for: root.navigation.current).capsuleScheme(in: window, contrast: contrast) }
        #expect(await mounted.until { scheme(.light) == .dark })
        #expect(scheme(.light, .increased) == .light && scheme(.dark) == .dark)
        source.page = album("eda8b0")
        root.open(.album(id: "8", library: false))
        #expect(await mounted.until { root.page(for: root.navigation.current).coverPalette(in: .light) != nil })
        #expect(scheme(.light) == .light && scheme(.dark) == .dark)
        source.page = .shelves(title: "Inicio", [])
        root.select(section: .home)
        #expect(scheme(.light) == .light && scheme(.dark) == .dark)
        // Sin color también se aclara lo encendido, solo en oscuro: 6eb0ec en Música.
        func glass(_ window: ColorScheme, _ contrast: ColorSchemeContrast = .standard) -> HexColor? { root.page(for: root.navigation.current).darkCapsule(in: window, contrast: contrast) }
        #expect(glass(.light) == nil && glass(.dark, .increased) == nil)
        var environment = EnvironmentValues()
        environment.colorScheme = .dark
        environment.darkCapsule = try #require(glass(.dark))
        let ink = HexColor(GlassInk(color: Color(red: 0, green: 0x7a / 255, blue: 1)).resolve(in: environment), in: environment)
        #expect(ink.contrast(with: try #require(HexColor("353c47"))) >= 3.5 && ink.blue - ink.red >= 0.4, "\(ink)")
    }

    /// Como en Música: encendido cambia de color y nada más. Con los ajustes que piden no fiarse del color, lleva un fondo.
    @Test(arguments: [(false, false), (true, false), (false, true)]) func loEncendidoSoloCambiaDeColor(sinColor: Bool, contraste: Bool) async throws {
        let button = PlayerButton(label: .debugPanel, symbol: "list.bullet", size: 14, isOn: true, action: {})
            .environment(\._accessibilityDifferentiateWithoutColor, sinColor).environment(\._colorSchemeContrast, contraste ? .increased : .standard)
        let mounted = Mounted(button.background(.white), size: CGSize(width: 60, height: 60))
        defer { mounted.close() }
        mounted.window.appearance = NSAppearance(named: .aqua)
        await mounted.settle()
        let pixels = try mounted.pixels()
        let colored = pixels.count { max($0.red, $0.green, $0.blue) - min($0.red, $0.green, $0.blue) > 0.3 }
        // El fondo es un gris liso: lo que no llega a blanco y no tiene color.
        let shaded = pixels.count { $0.red > 0.7 && $0.red < 0.97 && abs($0.red - $0.blue) < 0.02 }
        #expect(colored > 0 && (shaded > 50) == (sinColor || contraste), "\(colored) puntos de color y \(shaded) de fondo")
    }
}
