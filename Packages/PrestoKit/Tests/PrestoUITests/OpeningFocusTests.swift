import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Con la «Navegación con teclado» de macOS encendida, solo en estas pruebas. El sistema reparte el foco al enseñar la ventana:
/// aquí se enseña, transparente y detrás de todas.
@MainActor
@Suite("Foco al abrir", .alone)
struct OpeningFocusTests {
    private let source = RecordingSource()
    private let player = PlayerBarModel(nowPlaying: NowPlaying(id: "x", title: "Otra", artist: "Eva", isPlaying: false, position: 60, duration: 200), volume: 0.5)

    /// La primera fila no lleva a «ver todo», como en Inicio.
    private func shelves(_ title: String) -> PageContent {
        let cards = (0..<12).map { MediaCard(id: "\($0)", title: "Disco \($0)", subtitle: "Ana", route: .album(id: "\($0)", library: false)) }
        return .shelves(title: "Inicio", [Shelf(id: "a", title: "Para ti", items: cards), Shelf(id: title, title: title, items: cards, seeAll: .librarySongs)])
    }

    private func mount(_ view: some View, size: CGSize = CGSize(width: 1000, height: 700)) async -> Mounted {
        let mounted = Mounted(view, size: size, styleMask: [.titled, .closable, .fullSizeContentView], isKey: true)
        await mounted.settle(10)
        return mounted
    }

    private func close(_ mounted: Mounted) {
        mounted.window.orderOut(nil)
        mounted.close()
    }

    private func isFree(_ mounted: Mounted) -> Bool { mounted.window.firstResponder === mounted.window }

    /// Lo que hace el sistema, y por lo que existe `OpeningFocus`. Sin esto, las demás pasarían sin probar nada.
    @Test func elSistemaSeLoDaAlPrimerBotón() async {
        let mounted = await mount(Button("Uno") {}, size: CGSize(width: 200, height: 100))
        defer { close(mounted) }
        mounted.window.orderInvisibly()
        #expect(!isFree(mounted))
    }

    enum Page: CaseIterable { case home, songs, album }

    @Test("Ningún botón sale elegido: al abrir, al reabrir ni al llegar la página nueva", arguments: Page.allCases) func nadaSaleElegido(_ page: Page) async throws {
        let track = TrackRow(id: "1", title: "Faro", artist: "Ana")
        source.page = switch page {
        case .home: shelves("Reciente")
        case .songs: .tracks(title: "Canciones", [track])
        case .album: .detail(DetailHeader(title: "Costa", subtitle: "Ana"), tracks: [track], more: [])
        }
        let route: Route = switch page {
        case .home: .home
        case .songs: .librarySongs
        case .album: .album(id: "7", library: false)
        }
        let mounted = await mount(RootView(source: source, initialRoute: route, player: player))
        defer { close(mounted) }
        mounted.window.orderInvisibly()
        #expect(isFree(mounted))
        mounted.window.orderOut(nil)
        mounted.window.orderInvisibly()
        #expect(isFree(mounted), "al reabrirla")
        source.page = shelves("Otra")
        UIAutomation.root?.select(section: route == .home ? .browse : .home)
        await mounted.settle(20)
        #expect(isFree(mounted), "con otra página")
    }

    @Test("El primer tabulador va al principio de la página") func elPrimerTabulador() async throws {
        source.page = shelves("Reciente")
        let mounted = await mount(RootView(source: source, initialRoute: .home, player: player))
        defer { close(mounted) }
        mounted.window.orderInvisibly()
        // La tecla completa las tarjetas antes de llegar a la ventana.
        CardHands.shared.useKeyboard()
        defer { CardHands.shared.prepare(for: NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        await mounted.settle(10)
        #expect(isFree(mounted))
        mounted.window.selectNextKeyView(nil)
        let first = try #require(mounted.window.firstResponder as? NSView)
        #expect(first.frame.height > 100 && first.convert(first.bounds, to: nil).minX < 300, "la primera tarjeta, y no un título: \(first.convert(first.bounds, to: nil))")
        mounted.window.selectPreviousKeyView(nil)
        #expect(!isFree(mounted) && mounted.window.firstResponder !== first)
    }

    @Test("Tampoco en el minirreproductor", arguments: [false, true]) func elMini(isCompact: Bool) async {
        let defaults = UserDefaults.temporary()
        defaults.set(isCompact, forKey: MiniPlayerSettings.hidesArtworkKey)
        let mounted = await mount(MiniPlayerWindow(player: player).defaultAppStorage(defaults), size: CGSize(width: 320, height: 320))
        defer {
            close(mounted)
            MiniPlayerPresence.shared.close()
        }
        mounted.window.orderInvisibly()
        await mounted.settle(10)
        #expect(MiniPlayerPresence.shared.isOpen && isFree(mounted))
        mounted.window.selectNextKeyView(nil)
        #expect(!isFree(mounted))
    }

    @Test("Una lista lo conserva: las flechas funcionan desde el principio") func laListaLoConserva() async {
        let mounted = await mount(List(0..<3, id: \.self) { Text(verbatim: "\($0)") }.background { OpeningFocus() }, size: CGSize(width: 200, height: 200))
        defer { close(mounted) }
        mounted.window.orderInvisibly()
        #expect(mounted.window.firstResponder is NSTableView)
    }

    @Test("Con VoiceOver se queda donde lo pone el sistema", arguments: [false, true]) func conVoiceOver(isOn: Bool) async throws {
        let mounted = await mount(Button("Uno") {}, size: CGSize(width: 200, height: 100))
        defer { close(mounted) }
        let watcher = OpeningFocus.Watcher { isOn }
        try #require(mounted.window.contentView).addSubview(watcher.view)
        mounted.window.orderInvisibly()
        #expect(isFree(mounted) == !isOn)
    }

    @Test("Lo que ya tenía el foco no lo pierde") func loQueYaLoTenía() async throws {
        let mounted = await mount(Button("Uno") {}.background { OpeningFocus() }, size: CGSize(width: 200, height: 100))
        defer { close(mounted) }
        mounted.window.orderInvisibly()
        mounted.window.selectNextKeyView(nil)
        let focused = try #require(mounted.window.firstResponder)
        #expect(focused !== mounted.window)
        mounted.window.orderOut(nil)
        mounted.window.orderInvisibly()
        #expect(mounted.window.firstResponder === focused)
    }
}
