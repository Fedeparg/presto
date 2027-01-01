import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// La página anterior se queda montada debajo para que volver sea enseñarla.
@MainActor
@Suite("La página anterior, conservada", .alone)
struct PageStackTests {
    private let source = RecordingSource()
    private let home = Route.home, album = Route.album(id: "7", library: false)

    private func content(_ title: String) -> PageContent {
        .tracks(title: title, (0..<40).map { TrackRow(id: "\(title)\($0)", title: "\(title) \($0)", artist: "Ana") })
    }

    private func model(_ route: Route) -> PageModel { PageModel(route: route, source: source, defaults: nil) }

    @Test func seConservaAquellaALaQueSeVuelve() {
        let held = HeldPages(), history = NavigationModel(section: .home)
        let first = history.current, page = model(.home)
        #expect(held.show(first, page, width: 900).map(\.id) == [first.id])
        history.open(album)
        let second = history.current
        #expect(held.show(second, model(album), width: 900).map(\.id) == [first.id, second.id])
        #expect(!held.trim(before: history), "no sobra ninguna")
        history.goBack()
        let back = held.show(first, page, width: 900)
        #expect(back.map(\.id) == [first.id, second.id] && back[0].page === page, "la misma, en su sitio: si cambiara el orden, se montaría otra vez")
        #expect(held.trim(before: history) && held.items.map(\.id) == [first.id])
    }

    @Test func conOtroAnchoSoloLaQueSeVe() {
        let held = HeldPages(), history = NavigationModel(section: .home)
        _ = held.show(history.current, model(.home), width: 900)
        history.open(album)
        _ = held.show(history.current, model(album), width: 900)
        #expect(held.show(history.current, held.items[1].page, width: 700).map(\.id) == [history.current.id])
    }

    @Test(arguments: [Route.search, .librarySongs, .libraryArtists]) func lasQueSueltanLoSuyoNoSeConservan(_ route: Route) {
        let held = HeldPages(), history = NavigationModel(section: route)
        _ = held.show(history.current, model(route), width: 900)
        history.open(album)
        #expect(held.show(history.current, model(album), width: 900).map(\.id) == [history.current.id])
    }

    /// Con la cuenta cambiada, la entrada puede ser la misma y la página, otra.
    @Test func otraPáginaEnLaMismaEntrada() {
        let held = HeldPages(), entry = NavigationModel(section: .home).current, new = model(.home)
        _ = held.show(entry, model(.home), width: 900)
        let items = held.show(entry, new, width: 900)
        #expect(items.count == 1 && items[0].page === new)
    }

    @Test("En la ventana: volver enseña la misma, y mientras no se ve no se lee, no se pulsa ni tiene el teclado") func enLaVentana() async throws {
        source.page = content("Inicio")
        let previous = UIAutomation.root
        let mounted = Mounted(RootView(source: source, initialRoute: .libraryAlbums, player: nil), size: CGSize(width: 1000, height: 700), styleMask: [.titled, .closable], isAccessible: true, isKey: true)
        defer { mounted.close() }
        #expect(await mounted.until { UIAutomation.root !== previous && mounted.elements.contains { $0.label.hasPrefix("Inicio 1") } })
        let root = try #require(UIAutomation.root)
        func scrolls() -> [NSScrollView] { mounted.views(NSScrollView.self).filter { ($0.documentView?.frame.height ?? 0) > 1500 } }
        let first = try #require(scrolls().first)
        // El teclado, en la lista: si se quedara allí, las flechas la moverían sin verse.
        root.page(for: root.navigation.current).click(0)
        #expect(await mounted.until { mounted.window.firstResponder !== mounted.window })
        let focused = mounted.window.firstResponder

        source.page = content("Disco")
        root.open(album)
        #expect(await mounted.until { mounted.elements.contains { $0.label.hasPrefix("Disco 1") } })
        #expect(scrolls().contains { $0 === first }, "sigue montada")
        #expect(!mounted.elements.contains { $0.label.hasPrefix("Inicio 1") }, "VoiceOver no la lee")
        #expect(await mounted.until { mounted.window.firstResponder !== focused }, "las flechas no la mueven: \(String(describing: focused)) \(String(describing: mounted.window.firstResponder))")
        #expect(await mounted.until { root.toolbarPage?.route == album && root.toolbarPage?.hasPageBehind == true }, "la barra llega con la página ya puesta")

        root.goBack()
        #expect(await mounted.until { mounted.elements.contains { $0.label.hasPrefix("Inicio 1") } && !mounted.elements.contains { $0.label.hasPrefix("Disco 1") } })
        #expect(scrolls().contains { $0 === first }, "es la misma")
        #expect(await mounted.until { root.toolbarPage?.route == .libraryAlbums && root.toolbarPage?.hasPageBehind == false })
        #expect(await mounted.until { scrolls() == [first] }, "la otra se desmonta cuando no molesta")
    }
}
