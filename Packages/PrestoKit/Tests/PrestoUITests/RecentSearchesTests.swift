import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

private func track(_ id: String, album: Route? = nil) -> TrackRow { TrackRow(id: id, title: "Canción \(id)", artist: "Artista", isExplicit: true, albumRoute: album) }
private func album(_ id: String, library: Bool = false) -> MediaCard { MediaCard(id: id, title: "Álbum \(id)", route: .album(id: id, library: library)) }

@MainActor
@Suite struct RecentSearchesTests {
    @Test func theLastOneGoesFirstAndOnlyOnce() {
        let recents = RecentSearches()
        for id in ["1", "2", "3", "1"] { recents.add(RecentSearch(album(id), isLibrary: false)!) }
        #expect(recents.items.map(\.id) == ["1", "3", "2"])
    }

    @Test func eachPlaceKeepsItsOwnUpToALimit() {
        let recents = RecentSearches()
        recents.add(RecentSearch(album("mío", library: true), isLibrary: true)!)
        for id in 0..<50 { recents.add(RecentSearch(album("\(id)"), isLibrary: false)!) }
        #expect(recents.items(inLibrary: false).count == RecentSearches.limit && recents.items(inLibrary: false).first?.id == "49")
        #expect(recents.items(inLibrary: true).map(\.id) == ["mío"])
        recents.clear(inLibrary: false)
        #expect(recents.items.map(\.id) == ["mío"])
    }

    @Test func itIsReadOnceAndSavedWithEachChange() {
        var reads = 0, saved: [[RecentSearch]] = []
        let old = RecentSearch(album("viejo"), isLibrary: false)!
        let recents = RecentSearches(load: { reads += 1; return [old] }) { saved.append($0) }
        #expect(recents.items == [old] && recents.items == [old] && reads == 1)
        recents.warmUp([])
        #expect(recents.items == [old], "lo leído de antemano ya no hace falta")
        recents.add(old)
        #expect(saved.isEmpty, "nada ha cambiado")
        recents.forget()
        #expect(saved == [[]] && recents.items.isEmpty)
    }

    /// Lo que se guarda basta para enseñarlo y abrirlo.
    @Test func whatIsSavedComesBackTheSame() throws {
        let cards = [
            album("a"), MediaCard(id: "b", title: "B", shape: .circle, route: .artist(id: "b", library: false)),
            MediaCard(id: "c", title: "C", route: .playlist(id: "c", library: true)),
            MediaCard(id: "d", title: "Canción d", artwork: ArtworkSpec(urlTemplate: "x/{w}x{h}"), playable: .track(track("d", album: .album(id: "z", library: false)))),
            MediaCard(id: "e", title: "E", route: .station(id: "e"), playable: .station(id: "e", isLive: true)),
            MediaCard(id: "f", title: "F", shape: .wide, playable: .video(VideoItem(id: "f", catalogID: "g", title: "F", artist: "Artista"))),
        ]
        let recents = cards.compactMap { RecentSearch($0, isLibrary: false) }
        #expect(recents.count == cards.count)
        let read = try JSONDecoder().decode([RecentSearch].self, from: JSONEncoder().encode(recents))
        #expect(read == recents)
        for (card, recent) in zip(cards, read) {
            #expect(recent.card.id == card.id && recent.card.title == card.title && recent.card.route == card.route && recent.card.opensSomething)
        }
        #expect(read[1].card.shape == .circle && read[1].card.subtitle == L10n.kindArtist.text)
        #expect(read[3].card.isExplicit && read[3].card.artwork?.urlTemplate == "x/{w}x{h}", "la de la tarjeta, si la canción no la trae")
        #expect(read[4].card.playable == cards[4].playable && read[5].card.playable == cards[5].playable)
    }

    @Test func aCategoryIsNotASearch() {
        #expect(RecentSearch(MediaCard(id: "1", title: "Pop", route: .shelf(id: "1", title: "Pop")), isLibrary: false) == nil)
    }
}

extension MountedTests {
    /// Qué se apunta, y la fila en la página.
    @MainActor struct RecentSearchesPageTests {
        private static let results = Route.shelf(id: "search:la", title: "la"), all = Route.shelf(id: "albums:la", title: "Álbumes")
        private let source = RecordingSource()

        private func root() -> RootModel {
            source.recents = RecentSearches()
            source.resultsRoute = Self.results
            let root = RootModel(source: source, initialRoute: .search, search: source, isDebugPanelVisible: false, defaults: .temporary())
            root.start()
            return root
        }

        private func mount(_ root: RootModel) async -> Mounted {
            let page = PageView(page: root.page(for: root.navigation.current)).environment(root).environment(\.pageLayout, PageLayout(width: 1088))
            let mounted = Mounted(page, size: CGSize(width: 1088, height: 700), isAccessible: true)
            await mounted.settle()
            return mounted
        }

        private func search(_ root: RootModel) {
            root.search.setText("la")
            root.search.submit()
            root.search.resultsPage?.apply(PageState(content: .shelves(title: "la", [
                Shelf(id: "songs", title: "Canciones", items: [MediaCard(id: "s", title: "S", playable: .track(track("s")))]),
                Shelf(id: "albums", title: "Álbumes", items: [album("a")], seeAll: Self.all),
            ])))
        }

        @Test func onlyWhatIsOpenedOrPlayedFromTheResultsCounts() throws {
            let root = root(), recents = try #require(source.recents)
            defer { root.stop() }
            // Una categoría y lo escrito, no.
            root.open(.shelf(id: "pop", title: "Pop"))
            root.goBack()
            search(root)
            #expect(recents.items.isEmpty)
            root.play(track("s"), in: Self.results)
            #expect(recents.items.map(\.id) == ["s"])
            // El artista al que lleva el menú de una canción no se ha buscado.
            root.open(.artist(id: "otro", library: false))
            root.goBack()
            #expect(recents.items.map(\.id) == ["s"])
            root.open(.album(id: "a", library: false))
            #expect(recents.items.map(\.id) == ["a", "s"])
            // Ni lo que se abre o suena después, desde ahí.
            root.play(track("x"), in: .album(id: "a", library: false))
            root.play(album("b"))
            #expect(recents.items.map(\.id) == ["a", "s"])
        }

        @Test func seeAllIsStillTheSearch() throws {
            let root = root(), recents = try #require(source.recents)
            defer { root.stop() }
            search(root)
            root.open(Self.all)
            #expect(recents.items.isEmpty)
            root.page(for: root.navigation.current).apply(PageState(content: .grid(title: "Álbumes", [album("a"), album("c")])))
            root.play(album("c"))
            root.open(.album(id: "a", library: false))
            #expect(recents.items.map(\.id) == ["a", "c"])
        }

        @Test func aSongOpensItsAlbumAndTheRestTheirPage() throws {
            let root = root()
            defer { root.stop() }
            root.open(RecentSearch(track("s", album: .album(id: "z", library: false)), isLibrary: false))
            #expect(root.navigation.current.route == .album(id: "z", library: false) && source.played.isEmpty)
            root.open(RecentSearch(album("a"), isLibrary: false)!)
            #expect(root.navigation.current.route == .album(id: "a", library: false))
            #expect(source.recents?.items.map(\.id) == ["a", "s"], "y pasa a ser lo primero")
        }

        /// Desde el primer fotograma, sin esperar a las categorías, y en el mismo sitio cuando llegan.
        @Test func theRowDoesNotWaitNorMove() async throws {
            let root = root()
            defer { root.stop() }
            source.recents?.add(RecentSearch(album("a"), isLibrary: false)!)
            let mounted = await mount(root)
            defer { mounted.close() }
            let name = L10n.searchRecent.text
            func title() -> CGRect? { mounted.elements.first { $0.role == "AXHeading" && $0.label == name }?.frame }
            let before = try #require(title())
            #expect(mounted.elements.contains { $0.role == "AXButton" && $0.label.hasPrefix("Álbum a") }, "y se puede pulsar")
            let skeleton = mounted.element(L10n.loading.text) != nil
            #expect(skeleton)
            let page = root.page(for: root.navigation.current)
            page.apply(PageState(content: .shelves(title: "Buscar", [Shelf(id: "c", title: "Categorías", style: .tiles, items: [MediaCard(id: "1", title: "Pop", route: .shelf(id: "1", title: ""))])])))
            #expect(await mounted.until { mounted.elements.contains { $0.label == "Categorías" } })
            let after = try #require(title())
            #expect(abs(after.minY - before.minY) <= 1 && abs(after.minX - before.minX) <= 1)
            // Y las categorías, debajo, donde las dejaba la silueta.
            let categories = try #require(mounted.elements.first { $0.label == "Categorías" && $0.role == "AXHeading" }).frame
            #expect(abs(after.maxY - categories.maxY - RecentSearchesRow.height(textScale: 1) - 26) <= 3, "\(after.maxY - categories.maxY)")
        }

        @Test func eachScopeShowsItsOwn() async {
            let root = root()
            defer { root.stop() }
            source.recents?.add(RecentSearch(album("a"), isLibrary: false)!)
            source.recents?.add(RecentSearch(album("b", library: true), isLibrary: true)!)
            let mounted = await mount(root)
            defer { mounted.close() }
            func shows(_ id: String) -> Bool { mounted.elements.contains { $0.role == "AXButton" && $0.label.hasPrefix("Álbum \(id)") } }
            #expect(shows("a") && !shows("b"))
            root.search.setScope(.library)
            #expect(await mounted.until { shows("b") && !shows("a") })
            source.recents?.forget()
            #expect(await mounted.until { !shows("b") })
        }
    }
}
