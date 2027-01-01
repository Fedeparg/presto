import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Una biblioteca de mentira: diez artistas, cada uno con dos álbumes de tres canciones.
@MainActor
private final class Library: PageSource {
    static let names = ["Ámbar", "Bruma", "Cala Norte", "Calima", "Duna", "El Faro", "Farol", "Galerna", "Humo", "Isla"]
    static func route(_ index: Int) -> Route { .artist(id: "r.\(index)", library: true) }
    static let cards = names.indices.map { MediaCard(id: "r.\($0)", title: names[$0], shape: .circle, route: route($0)) }

    private(set) var playedAll: [Route] = []
    private(set) var reloaded: [Route] = []
    var failing: Route?
    /// Lo que contesta Apple cuando se le pregunta de qué álbum es una canción, y cuándo.
    let answer = AsyncStream.makeStream(of: MusicLinks.self)
    /// Ya ha contestado, y quien preguntaba ha hecho lo suyo: sigue en el acto, sin soltar el hilo principal.
    private(set) var hasAnswered = false

    static func artist(_ index: Int) -> SavedArtist {
        SavedArtist(card: cards[index], summary: "2 álbumes, 6 canciones", albums: (0..<2).map { album in
            SavedArtist.Album(
                card: MediaCard(id: "l.\(index)\(album)", title: "Álbum \(index)-\(album)", route: .album(id: "l.\(index)\(album)", library: true)), caption: "Pop · 2020",
                tracks: (0..<3).map { TrackRow(id: "i.\(index)\(album)\($0)", number: $0 + 1, title: "Canción \(index)-\(album)-\($0)", artist: names[index]) }
            )
        })
    }

    func cachedState(for route: Route) -> PageState? {
        if route == failing { return PageState(errorMessage: "Sin conexión") }
        return switch route {
        case .libraryArtists: PageState(content: .grid(title: "Artistas", Self.cards))
        case .libraryAlbums: PageState(content: .grid(title: "Álbumes", [MediaCard(id: "l.1", title: "Uno de todos", route: .album(id: "l.1", library: true))]))
        case .artist(let id, _): PageState(content: .libraryArtist(Self.artist((Int(id.dropFirst(2)) ?? 0) % Self.names.count)))
        default: PageState(content: .shelves(title: "Inicio", []))
        }
    }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
    func playAll(in route: Route, shuffled: Bool) { playedAll.append(route) }
    func reload(_ route: Route) { reloaded.append(route) }
    func links(of target: LibraryTarget) -> MusicLinks {
        guard case .card(let card) = target, case .artist = card.route else { return MusicLinks(artists: [ArtistLink(name: Self.names[2], route: Self.route(2))]) }
        return MusicLinks(station: .artist(card.id))
    }
    func findLinks(of target: LibraryTarget) async -> MusicLinks? {
        for await links in answer.stream {
            hasAnswered = true
            return links
        }
        return nil
    }
}

@MainActor
@Suite struct LibraryArtistsModelTests {
    private let source = Library()
    private let page: PageModel
    private let model: LibraryArtistsModel

    init() {
        page = PageModel(route: .libraryArtists, source: source)
        model = LibraryArtistsModel(source: source)
    }

    @Test func itStartsWithEverybodysAlbums() {
        #expect(model.choice == .libraryAlbums && model.detail == nil, "sin nadie mirando no se abre nada")
        model.appeared(in: page)
        #expect(model.detail?.route == .libraryAlbums)
    }

    @Test func theArtistIsStillThereWhenComingBack() throws {
        model.appeared(in: page)
        model.choose(Library.route(3))
        let detail = try #require(model.detail)
        detail.scrollOffset = 250
        model.listOffset = 700
        model.disappeared(from: page)
        #expect(model.detail == nil && model.choice == Library.route(3))
        let again = PageModel(route: .libraryArtists, source: source)
        model.appeared(in: again)
        #expect(model.detail === detail && model.detail?.scrollOffset == 250 && model.listOffset == 700)
        // Y también al volver a uno anterior desde la lista.
        model.choose(Library.route(4))
        #expect(model.detail?.scrollOffset == 0)
        model.choose(Library.route(3))
        #expect(model.detail?.scrollOffset == 250)
    }

    @Test func onlyTheLastOnesAreKept() {
        model.appeared(in: page)
        model.choose(Library.route(0))
        let first = model.detail
        for index in 1...LibraryArtistsModel.retained { model.choose(.artist(id: "r.\(index)", library: true)) }
        model.choose(Library.route(0))
        #expect(model.detail !== first && model.detail?.route == Library.route(0))
    }

    /// Al ir de una visita de Artistas a otra, la vista que se va avisa después que la que llega.
    @Test func theVisitThatLeavesDoesNotCloseTheOneThatArrives() {
        let next = PageModel(route: .libraryArtists, source: source)
        model.appeared(in: page)
        model.appeared(in: next)
        model.disappeared(from: page)
        #expect(model.detail != nil)
        model.disappeared(from: next)
        #expect(model.detail == nil)
    }

    @Test func whenTheChosenOneLeavesTheLibraryItsPlaceIsTaken() {
        let routes = [LibraryArtistsModel.everyone] + (0..<4).map(Library.route)
        model.appeared(in: page)
        model.choose(Library.route(1))
        model.listChanged(from: routes, to: routes.filter { $0 != Library.route(3) })
        #expect(model.choice == Library.route(1), "se ha ido otro")
        model.listChanged(from: routes, to: routes.filter { $0 != Library.route(1) })
        #expect(model.choice == Library.route(2) && model.detail?.route == Library.route(2))
        model.choose(Library.route(3))
        model.listChanged(from: routes, to: Array(routes.dropLast()))
        #expect(model.choice == Library.route(2), "era el último: el de antes")
        model.listChanged(from: routes, to: [LibraryArtistsModel.everyone])
        #expect(model.choice == LibraryArtistsModel.everyone)
        model.choose(Library.route(3))
        model.listChanged(from: [], to: [LibraryArtistsModel.everyone, Library.route(0)])
        #expect(model.choice == LibraryArtistsModel.everyone, "se fue mientras no se miraba: no se sabe cuál era su sitio")
    }

    /// En la segunda columna no hay con qué cambiar el orden que se le puso a Álbumes en su sección.
    @Test func everybodysAlbumsComeInTheirOwnOrder() {
        let page = PageModel(route: .libraryAlbums, source: source)
        page.sort(by: ListSort(.title, reversed: true))
        defer { page.sort(by: nil) }
        model.appeared(in: self.page)
        #expect(page.request.sort != nil && model.detail?.route == .libraryAlbums && model.detail?.request.sort == nil)
    }

    @Test func anotherAccountStartsOver() {
        model.appeared(in: page)
        model.choose(Library.route(2))
        model.listOffset = 400
        model.reset()
        #expect(model.choice == LibraryArtistsModel.everyone && model.detail == nil && model.listOffset == 0)
    }

    /// Los menús son los de las demás páginas, y no ofrecen ir al artista que ya se ve a la derecha.
    @Test func theMenusKnowWhoIsShown() throws {
        let root = RootModel(source: source, initialRoute: .libraryArtists, isDebugPanelVisible: false, defaults: .temporary())
        root.artists.appeared(in: root.page(for: root.navigation.current))
        root.artists.choose(Library.route(2))
        func commands(_ target: LibraryTarget) -> [MenuCommand] { root.menuCommands(for: target).flatMap(\.self) }
        let album = try #require(Library.artist(2).albums.first)
        let playing = SongMenuItems.target(TrackRow(id: "i.200", title: "", artist: Library.names[2]), in: root)
        #expect(commands(.card(Library.cards[2])) == [.createStation(.artist("r.2"))])
        #expect(commands(.card(Library.cards[3])).last == .goToArtist([ArtistLink(name: Library.names[3], route: Library.route(3))]))
        for target in [.card(album.card), .track(album.tracks[0], route: Library.route(2)), playing] {
            #expect(!commands(target).contains { if case .goToArtist = $0 { true } else { false } }, "\(target)")
        }
        root.artists.choose(Library.route(3))
        #expect(commands(.card(album.card)).contains(.goToArtist([ArtistLink(name: Library.names[2], route: Library.route(2))])))
    }

    /// Elegir a otro no cambia de página, pero es irse igual: la respuesta de Apple ya no lleva a ninguna parte. Que
    /// deje de caber la segunda columna, no: nadie se ha ido.
    @Test(arguments: [true, false])
    func whoeverChoosesAnotherArtistIsNotTakenAway(_ choosesAnother: Bool) async {
        let root = RootModel(source: source, initialRoute: .libraryArtists, isDebugPanelVisible: false, defaults: .temporary())
        let page = root.page(for: root.navigation.current), album = Route.album(id: "999", library: false)
        root.artists.appeared(in: page)
        root.artists.choose(Library.route(2))
        root.perform(.goToAlbum(nil), on: .track(Library.artist(2).albums[0].tracks[0], route: Library.route(2)))
        if choosesAnother { root.artists.choose(Library.route(3)) } else { root.artists.disappeared(from: page) }
        source.answer.continuation.yield(MusicLinks(album: album))
        #expect(await eventually { source.hasAnswered })
        #expect(root.navigation.current.route == (choosesAnother ? .libraryArtists : album))
    }

    /// Las canciones con las que trabajan ⌘A, Escape, los menús y el panel de información son las del elegido.
    @Test func theSongsShownAreThoseOfTheChosenArtist() throws {
        let root = RootModel(source: source, initialRoute: .libraryArtists, isDebugPanelVisible: false, defaults: .temporary())
        #expect(root.shownList?.tracks.isEmpty == true)
        root.artists.appeared(in: root.page(for: root.navigation.current))
        root.artists.choose(Library.route(2))
        let list = try #require(root.shownList)
        #expect(list.page === root.artists.detail)
        #expect(list.tracks.map(\.id) == ["i.200", "i.201", "i.202", "i.210", "i.211", "i.212"])
        // Lo que se elige se anuncia, y otras pruebas escuchan a la vez.
        list.page.say = { _ in }
        list.page.click(4)
        #expect(root.escapeTarget == .selection)
        root.escape()
        #expect(list.page.selection.isEmpty)
    }

    /// ⌘R vuelve a pedir la lista y, si lo del elegido no se había podido cargar, también eso.
    @Test func reloadingAsksAgainForWhatFailed() {
        let root = RootModel(source: source, initialRoute: .libraryArtists, isDebugPanelVisible: false, defaults: .temporary())
        root.artists.appeared(in: root.page(for: root.navigation.current))
        root.artists.choose(Library.route(2))
        root.reloadPage()
        #expect(source.reloaded == [.libraryArtists])
        source.failing = Library.route(5)
        root.artists.choose(Library.route(5))
        root.reloadPage()
        #expect(source.reloaded == [.libraryArtists, .libraryArtists, Library.route(5)])
    }
}

@Suite struct LibraryArtistsLayoutTests {
    /// 1088 y 521 son lo que queda para la página en la ventana de fábrica y en la mínima; 251, en la mínima con un
    /// panel abierto.
    @Test(arguments: [(1088, 300), (880, 300), (879, 240), (660, 240), (659, 204), (521, 204), (499, nil), (251, nil)] as [(CGFloat, CGFloat?)])
    func theListLeavesRoomForTheArtist(_ width: CGFloat, _ list: CGFloat?) {
        #expect(LibraryArtistsLayout.listWidth(in: width, textScale: 1) == list)
        if let list { #expect(width - list >= 290) }
    }

    @Test func withLargerTextEverythingGrows() {
        #expect(LibraryArtistsLayout.listWidth(in: 1088, textScale: 2) == 360)
        #expect(LibraryArtistsLayout.listWidth(in: 521, textScale: 2) == nil, "en la mínima no caben las dos")
        #expect(LibraryArtistsLayout.rowHeight(textScale: 1) == 54)
        #expect(LibraryArtistsLayout.rowHeight(textScale: 2) == 92)
        #expect(LibraryArtistsLayout.rowHeight(textScale: 0.8) == 54, "la foto no encoge")
    }

    /// Con otra medida es otra dirección: se bajarían fotos que no se enseñan y las de la lista no se adelantarían.
    @Test(arguments: [(1088, 1), (521, 1), (251, 1), (1088, 2), (521, 2)] as [(CGFloat, CGFloat)])
    func thePhotosFetchedAheadAreTheOnesShown(_ width: CGFloat, _ textScale: CGFloat) {
        let cards = (0..<300).map { MediaCard(id: "\($0)", title: "", artwork: ArtworkSpec(urlTemplate: "https://example.invalid/\($0)/{w}x{h}bb.jpg", width: 1000, height: 1000), shape: .circle) }
        let layout = PageLayout(width: width, textScale: textScale), content = PageContent.grid(title: "", cards)
        func ahead(_ route: Route) -> [ArtworkRequest] { ArtworkForecast.requests(for: content, of: route, layout: layout, textScale: textScale, scale: 2) }
        func shown(_ side: CGFloat) -> [ArtworkRequest] { cards.prefix(ArtworkForecast.limit).compactMap { ArtworkRequest($0.artwork, size: CGSize(width: side, height: side), scale: 2) } }
        let isList = LibraryArtistsLayout.listWidth(in: width, textScale: textScale) != nil
        #expect(ahead(.libraryArtists) == shown(isList ? LibraryArtistsLayout.avatar : ArtworkStep.size(layout.cardSide)) && ahead(.libraryArtists).count == ArtworkForecast.limit)
        #expect(ahead(.libraryAlbums) == shown(ArtworkStep.size(layout.cardSide)), "las demás rejillas, como siempre")
    }

    @Test func arrowsStopAtTheEnds() {
        #expect(ArtistStep.next(.downArrow, from: 3, count: 10) == 4)
        #expect(ArtistStep.next(.upArrow, from: 3, count: 10) == 2)
        #expect(ArtistStep.next(.upArrow, from: 0, count: 10) == 0)
        #expect(ArtistStep.next(.downArrow, from: 9, count: 10) == 9)
        #expect(ArtistStep.next(.home, from: 5, count: 10) == 0)
        #expect(ArtistStep.next(.end, from: 5, count: 10) == 9)
        #expect(ArtistStep.next(.downArrow, from: nil, count: 10) == 0)
        #expect(ArtistStep.next(.end, from: nil, count: 0) == nil)
        #expect(ArtistStep.next(.pageDown, from: 2, count: 10) == nil)
    }

    @Test func typingTheFirstLettersFindsTheName() {
        let names = ["Todos los artistas", "Ámbar", "Cala Norte", "Calima", "Cálido", "El Faro", "Él"]
        let start = ContinuousClock.now
        var search = TypeSelect()
        func type(_ letters: String, at offset: Duration) -> Int? { TypeSelect.row(startingWith: search.type(letters, at: start + offset), in: names) }
        #expect(type("c", at: .zero) == 2)
        #expect(type("A", at: .milliseconds(300)) == 2)
        #expect(type("l", at: .milliseconds(600)) == 2)
        #expect(type("i", at: .milliseconds(900)) == 3)
        #expect(type("d", at: .milliseconds(1_200)) == 4, "sin mirar los acentos")
        #expect(type("z", at: .milliseconds(1_500)) == nil)
        #expect(type("a", at: .milliseconds(2_600)) == 1, "tras un segundo se empieza otro nombre")
        #expect(type("elf", at: .seconds(5)) == 5, "sin los espacios, que pausan")
        #expect(type("faro", at: .seconds(8)) == 5, "ni el artículo, como está ordenada")
    }
}

extension MountedTests {
    /// Las dos columnas montadas de verdad.
    @MainActor struct LibraryArtistsPageTests {
        private let source = Library()

        private func mount(width: CGFloat) async -> (Mounted, RootModel) {
            let root = RootModel(source: source, initialRoute: .libraryArtists, isDebugPanelVisible: false, defaults: .temporary())
            let page = PageView(page: root.page(for: root.navigation.current)).environment(root).environment(\.pageLayout, PageLayout(width: width))
            let mounted = Mounted(page, size: CGSize(width: width, height: 800), isAccessible: true)
            await mounted.settle()
            return (mounted, root)
        }

        private func headings(_ mounted: Mounted) -> [String] { mounted.elements.filter { $0.role == "AXHeading" }.map { $0.label.isEmpty ? $0.value : $0.label } }

        @Test func choosingAnArtistShowsTheirAlbumsBesideTheList() async throws {
            let (mounted, root) = await mount(width: 1088)
            defer { mounted.close() }
            // Las filas entran dibujadas.
            #expect(await mounted.until { mounted.elements.contains { $0.label.hasPrefix("Uno de todos") } }, "al principio, los álbumes de todos")
            try #require(mounted.element("Cala Norte")).press()
            #expect(await mounted.until { root.artists.detail?.route == Library.route(2) && headings(mounted).contains("Cala Norte") })
            await mounted.settle()
            #expect(headings(mounted) == ["Artistas", "Cala Norte", "Álbum 2-0, Pop · 2020", "Álbum 2-1, Pop · 2020"])
            #expect(mounted.elements.contains { $0.value == "2 álbumes, 6 canciones" })
            #expect(mounted.elements.filter { $0.label.hasPrefix("Canción 2-") }.count == 6)
            #expect(root.navigation.current.route == .libraryArtists, "sin salir de la página")
            let row = try #require(mounted.elements.first { $0.label == "Cala Norte" && $0.role == "AXButton" })
            #expect((row.object.value(forKey: "accessibilitySelected") as? NSNumber)?.boolValue == true)
            row.perform(L10n.play.text)
            #expect(source.playedAll == [Library.route(2)])
            try #require(mounted.element(L10n.playNamed.text("Cala Norte"))).press()
            #expect(await mounted.until { source.playedAll.count == 2 })
        }

        @Test func everyArtistHasItsMenuAndAllOfThemNone() async throws {
            let (mounted, _) = await mount(width: 1088)
            defer { mounted.close() }
            let menus = mounted.menus(x: 150)
            #expect(menus.count == 1 && menus.first?.contains(L10n.goToItsArtist.text) == true, "\(menus)")
            #expect(mounted.menu(x: 150, y: 41 + 8 + 27).isEmpty, "«Todos» no es de nadie")
        }

        /// Buscar en la lista ni cambia el elegido ni, sin resultados, deshace las dos columnas.
        @Test func searchingTheListKeepsTheArtistBeside() async throws {
            let (mounted, root) = await mount(width: 1088)
            defer { mounted.close() }
            let page = root.page(for: root.navigation.current)
            root.artists.choose(Library.route(2))
            #expect(await mounted.until { headings(mounted).contains("Cala Norte") })
            page.filter("faro")
            #expect(await mounted.until { mounted.element("Bruma") == nil && mounted.element("Farol") != nil && mounted.element("El Faro") != nil })
            #expect(root.artists.choice == Library.route(2) && headings(mounted).contains("Cala Norte"))
            page.filter("nadie se llama así")
            #expect(await mounted.until { mounted.element("Farol") == nil })
            #expect(root.artists.choice == Library.route(2) && headings(mounted).contains("Cala Norte"))
            page.filter("")
            #expect(await mounted.until { mounted.element("Bruma") != nil })
            #expect(root.artists.choice == Library.route(2))
        }

        /// En la ventana mínima con un panel abierto, cada uno abre su página, como antes.
        @Test func withoutRoomForBothThereIsOneColumn() async throws {
            let (mounted, root) = await mount(width: 251)
            defer { mounted.close() }
            #expect(root.artists.detail == nil && mounted.element(L10n.allArtists.text) == nil)
            #expect(headings(mounted) == ["Artistas"])
        }
    }
}
