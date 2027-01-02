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
        #expect(held.show(page, in: history, width: 900).map(\.id) == [first.id])
        history.open(album)
        let second = history.current
        #expect(held.show(model(album), in: history, width: 900).map(\.id) == [first.id, second.id])
        #expect(!held.trim(in: history), "no sobra ninguna")
        history.goBack()
        let back = held.show(page, in: history, width: 900)
        #expect(back.map(\.id) == [first.id, second.id] && back[0].page === page, "la misma, en su sitio: si cambiara el orden, se montaría otra vez")
        #expect(held.trim(in: history) && held.items.map(\.id) == [first.id])
    }

    /// Lo que lee el registro del sistema, sin nada que diga qué se ha abierto.
    @Test func laMedidaDiceQuéClaseDePáginaEs() {
        let routes: [Route] = [.album(id: "secreto", library: true), .playlist(id: "secreto", library: false), .artist(id: "secreto", library: false), .shelf(id: "secreto", title: "Secreta"), .station(id: "secreto"), .concert(id: "secreto"), .home]
        #expect(routes.map(\.kindName) == ["library-album", "playlist", "artist", "shelf", "station", "concert", "home"])
        let page = model(album)
        page.activate(paint: nil)
        // Other tests may have turned it on.
        PageModel.isRead = false
        #expect(page.paintLabel("built") == "album new, built, waited")
        page.activate(paint: nil, isReturn: true)
        #expect(page.paintLabel("held") == "album return, held, waited")
        PageModel.isRead = true
        defer { PageModel.isRead = false }
        #expect(page.paintLabel("held") == "album return, held, waited, read by accessibility")
    }

    @Test func cambiandoSinPararNoSeJuntan() {
        let held = HeldPages(), history = NavigationModel(section: .home)
        _ = held.show(model(.home), in: history, width: 900)
        for step in 0..<20 {
            if step % 3 == 2 { history.goBack() } else { history.open(.album(id: "\(step)", library: false)) }
            #expect(held.show(model(history.current.route), in: history, width: 900).count <= 3)
        }
    }

    @Test func conOtroAnchoSoloLaQueSeVe() {
        let held = HeldPages(), history = NavigationModel(section: .home), page = model(album)
        _ = held.show(model(.home), in: history, width: 900)
        history.open(album)
        _ = held.show(page, in: history, width: 900)
        #expect(held.show(page, in: history, width: 700).map(\.id) == [history.current.id])
    }

    @Test(arguments: [Route.search, .librarySongs, .libraryArtists]) func lasQueSueltanLoSuyoNoSeConservan(_ route: Route) {
        let held = HeldPages(), history = NavigationModel(section: route)
        _ = held.show(model(route), in: history, width: 900)
        history.open(album)
        #expect(held.show(model(album), in: history, width: 900).map(\.id) == [history.current.id])
    }

    /// Con la cuenta cambiada, la entrada puede ser la misma y la página, otra.
    @Test func otraPáginaEnLaMismaEntrada() {
        let held = HeldPages(), history = NavigationModel(section: .home), new = model(.home)
        _ = held.show(model(.home), in: history, width: 900)
        let items = held.show(new, in: history, width: 900)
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

    /// As fresh as a new visit, without building it again.
    @Test func choosingTheSectionJustLeftShowsItsPageFromTheTop() async throws {
        let cards = (0..<20).map { MediaCard(id: "\($0)", title: "Card \($0)", route: .album(id: "\($0)", library: false)) }
        source.page = .shelves(title: "Shelves", (0..<8).map { shelf in Shelf(id: "s\(shelf)", title: "Shelf \(shelf)", items: cards.map { MediaCard(id: "\(shelf).\($0.id)", title: $0.title, route: $0.route) }) })
        let previous = UIAutomation.root
        let mounted = Mounted(RootView(source: source, initialRoute: .home, player: nil), size: CGSize(width: 1000, height: 700), styleMask: [.titled, .closable], isAccessible: true)
        defer { mounted.close() }
        #expect(await mounted.until { UIAutomation.root !== previous && mounted.elements.contains { $0.label.hasPrefix("Card 1") } })
        let root = try #require(UIAutomation.root), page = root.page(for: root.navigation.current)
        func scrolls(_ isIt: (CGSize) -> Bool) -> [NSScrollView] { mounted.views(NSScrollView.self).filter { isIt($0.documentView?.frame.size ?? .zero) } }
        let vertical = try #require(scrolls { $0.height > 1200 }.first), horizontal = try #require(scrolls { $0.width > 2000 }.first)
        horizontal.contentView.scroll(to: CGPoint(x: 600, y: 0))
        #expect(await mounted.until { page.shelfOffsets.values.contains { $0 > 500 } })
        vertical.contentView.scroll(to: CGPoint(x: 0, y: 500))
        #expect(await mounted.until { page.scrollOffset > 400 })

        source.page = content("Disco")
        root.open(album)
        #expect(await mounted.until { mounted.elements.contains { $0.label.hasPrefix("Disco 1") } })
        root.select(section: .home)
        #expect(await mounted.until { mounted.elements.contains { $0.label.hasPrefix("Card 1") } && !mounted.elements.contains { $0.label.hasPrefix("Disco 1") } })
        #expect(root.page(for: root.navigation.current) === page && scrolls { $0.height > 1200 }.contains { $0 === vertical }, "the same one, still mounted")
        #expect(await mounted.until { page.scrollOffset < 1 && page.shelfOffsets.values.allSatisfy { $0 < 1 } && horizontal.contentView.bounds.minX < 1 })
        #expect(!root.navigation.canGoBack && !root.navigation.canGoForward)
    }

    @Test func theSectionsVisitedStayMountedAndStartOver() async throws {
        let cards = (0..<60).map { MediaCard(id: "\($0)", title: "Card \($0)", route: .album(id: "\($0)", library: false)) }
        source.page = .grid(title: "Grid", cards)
        let previous = UIAutomation.root
        let mounted = Mounted(RootView(source: source, initialRoute: .libraryAlbums, player: nil), size: CGSize(width: 1000, height: 700), styleMask: [.titled, .closable], isAccessible: true)
        defer { mounted.close() }
        #expect(await mounted.until { UIAutomation.root !== previous && mounted.elements.contains { $0.label.hasPrefix("Card 1") } })
        let root = try #require(UIAutomation.root), page = root.page(for: root.navigation.current), first = root.navigation.current
        func scrolls() -> [NSScrollView] { mounted.views(NSScrollView.self).filter { ($0.documentView?.frame.height ?? 0) > 1200 } }
        let vertical = try #require(scrolls().first)
        vertical.contentView.scroll(to: CGPoint(x: 0, y: 500))
        #expect(await mounted.until { page.scrollOffset > 400 })

        for route in [Route.home, .browse] {
            root.select(section: route)
            #expect(await mounted.until { root.toolbarPage?.route == route })
        }
        root.select(section: .libraryAlbums)
        #expect(root.navigation.current == first && root.page(for: first) === page)
        #expect(await mounted.until { page.scrollOffset < 1 && vertical.contentView.bounds.minY < 1 })
        #expect(scrolls().contains { $0 === vertical }, "still mounted")
        #expect(!root.navigation.canGoBack && !root.navigation.canGoForward)
    }

    @Test func onlySoManySectionsAreKeptAndNotAFilteredOne() {
        let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        source.page = .grid(title: "Grid", [MediaCard(id: "1", title: "Card", route: album)])
        root.start()
        defer { root.stop() }
        let routes: [Route] = [.home, .browse, .radio, .recentlyAdded, .libraryAlbums, .madeForYou]
        for route in routes { root.select(section: route) }
        #expect(root.heldSections.count == RootModel.keptSections)

        let page = root.page(for: root.navigation.current)
        page.apply(PageState(content: source.page))
        page.filter("card")
        #expect(!page.canStartOver && root.heldSections.count == RootModel.keptSections - 1)
    }

    /// What was chosen or searched for in a list does not survive a new visit.
    @Test func aListIsBuiltAgain() {
        let page = model(.libraryAlbums)
        source.page = content("Inicio")
        page.activate(paint: nil)
        #expect(!page.startOver())
    }
}
