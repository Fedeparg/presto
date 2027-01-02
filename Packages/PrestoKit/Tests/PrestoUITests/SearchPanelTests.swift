import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

private func card(_ id: String, kind: String = "Álbum") -> MediaCard { MediaCard(id: id, title: "Título \(id)", subtitle: "\(kind) · Alguien", isExplicit: true, route: .album(id: id, library: false)) }
private func song(_ id: String) -> MediaCard { MediaCard(id: id, title: "Tema \(id)", subtitle: "Canción · Alguien", playable: .track(TrackRow(id: id, title: "Tema \(id)", artist: "Alguien"))) }

@MainActor
@Suite struct SearchPanelPiecesTests {
    @Test func whatIsTypedIsTheBrightPart() {
        #expect(SearchMatch.ofTerm("the beatles", typed: "the") == 3)
        #expect(SearchMatch.ofTerm("the beatles", typed: " The ") == 4)
        #expect(SearchMatch.ofTerm("canción", typed: "cancio") == 6, "sin distinguir acentos")
        #expect(SearchMatch.ofTerm("the cure", typed: "the b") == 4, "mientras llegan otros, hasta donde coincide")
        #expect(SearchMatch.ofTerm("otra cosa", typed: "the") == 0)
        // Como en Música: «The Cure» va entero en claro al escribir «the».
        #expect(SearchMatch.ofTitle("the cure", typed: "the ") == 3 && SearchMatch.ofTitle("The Cure", typed: "the") == 8)
    }

    /// El panel nace con su alto: lo que se calcula es lo que ocupan las filas.
    @Test func theHeightIsKnownBeforehand() {
        let layout = SearchPanelLayout(textScale: 1)
        let term = SearchModel.Item.suggestion(.term(search: "a", display: "a")), found = SearchModel.Item.suggestion(.item(card("1")))
        #expect(layout.height(of: .init(terms: [term, term, term], found: Array(repeating: found, count: 7))) == 523)
        #expect(layout.height(of: .init(found: [found])) == 63 && layout.height(of: .init(notice: .failed)) == 44)
    }

    @Test func eachRowSaysWhatItIs() {
        #expect(SearchModel.Item.suggestion(.item(card("1"))).spoken == "Título 1, \(L10n.explicit.text), Álbum · Alguien")
        let artist = SearchModel.Item.libraryCard(MediaCard(id: "a", title: "Ana", shape: .circle, route: .artist(id: "a", library: true)))
        #expect(artist.spoken == "Ana, \(L10n.kindArtist.text)")
    }
}

extension MountedTests {
    /// El panel en la página, con clics como los de verdad.
    @MainActor struct SearchPanelTests {
        private let source = RecordingSource()

        private func mount(textScale: CGFloat = 1) async -> (Mounted, RootModel) {
            source.page = .shelves(title: "Buscar", [Shelf(id: "c", title: "Categorías", style: .tiles, items: (0..<20).map { MediaCard(id: "t\($0)", title: "Categoría \($0)", route: .shelf(id: "\($0)", title: "")) })])
            source.resultsRoute = .shelf(id: "search:la", title: "la")
            source.recents = RecentSearches()
            let root = RootModel(source: source, initialRoute: .search, search: source, isDebugPanelVisible: false, defaults: .temporary())
            root.start()
            let page = PageView(page: root.page(for: root.navigation.current)).environment(root)
                .environment(\.textScale, textScale).environment(\.pageLayout, PageLayout(width: 1088, textScale: textScale))
            let mounted = Mounted(page, size: CGSize(width: 1088, height: 800), isAccessible: true)
            await mounted.settle()
            return (mounted, root)
        }

        private func row(_ mounted: Mounted, _ prefix: String) -> Mounted.Element? { mounted.elements.first { $0.role == "AXButton" && $0.label.hasPrefix(prefix) } }

        @Test func itHangsFromTheFieldOverThePageAndThePageStays() async throws {
            source.suggested = [.item(card("1")), .term(search: "la uno", display: "la uno"), .item(song("2"))]
            let (mounted, root) = await mount()
            defer { mounted.close(); root.stop() }
            #expect(await mounted.until { row(mounted, "Categoría 0") != nil })
            BodyCount.reset()
            root.search.setText("la")
            #expect(await mounted.until { row(mounted, "Título 1") != nil })
            await mounted.settle()
            #expect(row(mounted, "Categoría 0") != nil, "las categorías siguen debajo")
            for view in ["SearchPage", "PageView", "ShelfView", "TileCardView", "RecentSearchesRow", "SearchResultsView"] { #expect(BodyCount.counts[view] == nil, "\(view)") }
            let field = try #require(mounted.elements.first { $0.role == "AXTextField" }).frame
            let term = try #require(row(mounted, "la uno")).frame, first = try #require(row(mounted, "Título 1")).frame, second = try #require(row(mounted, "Tema 2")).frame
            // Los textos primero, y todo debajo del campo. En pantalla, `y` crece hacia arriba.
            #expect(term.maxY < field.minY && first.maxY <= term.minY && second.maxY <= first.minY)
            #expect(abs(first.height - 63) <= 1 && first.width > field.width)
        }

        @Test func aClickOpensAndTwoPlay() async throws {
            source.suggested = [.item(song("2")), .item(card("1"))]
            let (mounted, root) = await mount()
            defer { mounted.close(); root.stop() }
            root.search.setText("la")
            #expect(await mounted.until { row(mounted, "Título 1") != nil })
            // La acción de VoiceOver hace lo que Intro.
            let first = try #require(root.search.items.first)
            root.search.select(first)
            #expect(root.search.selection == 0 && root.search.isPanelShown)
            row(mounted, "Título 1")?.press()
            #expect(await mounted.until { root.navigation.current.route == .album(id: "1", library: false) })
            #expect(!root.search.isPanelOpen && source.recents?.items.map(\.id) == ["1"])
        }

        /// Un clic en la página cierra el panel y se queda ahí; en el campo lo vuelve a abrir; en el panel no lo toca.
        @Test func aClickOutsideClosesIt() async throws {
            source.suggested = [.term(search: "la", display: "la")]
            let (mounted, root) = await mount()
            defer { mounted.close(); root.stop() }
            root.search.setText("la")
            #expect(await mounted.until { row(mounted, "la") != nil })
            let marks = mounted.views(SearchClickArea.Mark.self)
            #expect(Set(marks.map(\.place)) == [.page, .field, .scope, .panel])
            let own = try #require(marks.first?.clicks)
            func click(_ place: SearchClicks.Place) throws -> Bool {
                let mark = try #require(marks.first { $0.place == place })
                let point = place == .page ? CGPoint(x: mark.bounds.maxX - 20, y: mark.bounds.midY) : CGPoint(x: mark.bounds.midX, y: mark.bounds.midY)
                return own.takes(clickAt: mark.convert(point, to: nil))
            }
            for place in [SearchClicks.Place.panel, .field, .scope] { #expect(try !click(place) && root.search.isPanelShown) }
            #expect(try click(.page) && !root.search.isPanelShown && root.search.text == "la")
            #expect(try !click(.page), "cerrado, los clics son de la página")
            #expect(try !click(.field) && root.search.isPanelShown)
            // En la cápsula lo cierra, y el clic es suyo.
            #expect(!own.takes(clickAt: CGPoint(x: 900, y: 40)) && !root.search.isPanelShown)
        }

        /// The field is still there under Now Playing, and its clicks are heard before the window gets them.
        @Test func aClickInNowPlayingDoesNotOpenIt() async throws {
            source.suggested = [.term(search: "la", display: "la")]
            let (mounted, root) = await mount()
            defer { mounted.close(); root.stop() }
            root.search.setText("la")
            #expect(await mounted.until { row(mounted, "la") != nil })
            root.search.closePanel()
            let field = try #require(mounted.views(SearchClickArea.Mark.self).first { $0.place == .field }), clicks = try #require(field.clicks)
            let point = field.convert(CGPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil)
            root.toggleLyricsFullScreen()
            #expect(!clicks.takes(clickAt: point) && !root.search.isPanelShown)
            root.toggleLyricsFullScreen()
            #expect(!clicks.takes(clickAt: point) && root.search.isPanelShown, "closed, the field is the field again")
            // Opened with the panel still there, its clicks are not for closing it either: it would keep them.
            root.toggleLyricsFullScreen()
            let page = try #require(mounted.views(SearchClickArea.Mark.self).first { $0.place == .page })
            #expect(!clicks.takes(clickAt: page.convert(CGPoint(x: page.bounds.maxX - 20, y: page.bounds.midY), to: nil)))
        }

        /// Con la letra al 200 % cabe todo en las filas, y lo que no cabe hasta la cápsula se desplaza.
        @Test func largeTextFits() async throws {
            source.suggested = [.term(search: "la uno", display: "la uno")] + (0..<7).map { .item(card("\($0)")) }
            let (mounted, root) = await mount(textScale: 2)
            defer { mounted.close(); root.stop() }
            root.search.setText("la")
            #expect(await mounted.until { row(mounted, "Título 0") != nil })
            let panel = try #require(mounted.views(SearchClickArea.Mark.self).first { $0.place == .panel })
            #expect(panel.convert(panel.bounds, to: nil).minY >= PageLayout.playerClearance(textScale: 2))
            #expect(SearchPanelLayout(textScale: 2).rowHeight >= 2 * 1.25 * (13 + 11))
        }

        /// Con la cola o la letra abiertas, el campo y lo que cuelga de él acaban donde la página.
        @Test(arguments: [(1326, false), (1326, true), (760, false), (760, true)] as [(CGFloat, Bool)])
        func itStopsWhereThePageEnds(width: CGFloat, isLyrics: Bool) async throws {
            source.suggested = [.term(search: "la", display: "la"), .item(card("1"))]
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", trackIDs: ["1"], title: "Uno", artist: "Alguien", isPlaying: false, duration: 200))
            let mounted = Mounted(RootView(source: source, player: player, search: source).defaultAppStorage(.temporary()), size: CGSize(width: width, height: 600))
            defer { mounted.close() }
            #expect(await mounted.until { UIAutomation.root?.player === player })
            let root = try #require(UIAutomation.root)
            root.showSearch()
            func edge(_ place: SearchClicks.Place) -> CGFloat? { mounted.views(SearchClickArea.Mark.self).first { $0.place == place }.map { $0.convert($0.bounds, to: nil).maxX } }
            #expect(await mounted.until { edge(.field) != nil })
            if isLyrics { root.toggleLyrics() } else { root.toggleQueue() }
            root.search.setText("la")
            let end = width - root.panelWidth(textScale: 1)
            #expect(end < width)
            #expect(await mounted.until { edge(.panel).map { $0 <= end } == true && edge(.field).map { $0 < end } == true && !root.panelRoom.isUnanswered }, "\(String(describing: edge(.field))) y \(String(describing: edge(.panel))) de \(end)")
        }

        /// Cuántas hay, una vez y al dejar de escribir.
        @Test func howManyThereAreIsSaidOnce() async {
            var heard: [String] = []
            let original = Announcer.post
            Announcer.post = { heard.append($0) }
            defer { Announcer.post = original }
            source.suggested = [.term(search: "la", display: "la"), .item(card("1"))]
            let (mounted, root) = await mount()
            defer { mounted.close(); root.stop() }
            for text in ["l", "la", "las"] {
                root.search.setText(text)
                await mounted.settle()
            }
            #expect(heard.isEmpty)
            #expect(await mounted.until { !heard.isEmpty })
            #expect(heard == [L10n.searchCount.text("2")])
        }

        /// El anuncio del ámbito ya dice cuántas hay: al rato no se repite.
        @Test func changingTheScopeSaysItOnce() async {
            var heard: [String] = []
            let original = Announcer.post
            Announcer.post = { heard.append($0) }
            defer { Announcer.post = original }
            source.suggested = [.term(search: "la", display: "la"), .item(card("1"))]
            let (mounted, root) = await mount()
            defer { mounted.close(); root.stop() }
            root.search.setText("la")
            root.search.setScope(.library)
            root.search.setScope(.appleMusic)
            let count = L10n.searchCount.text("2")
            #expect(await mounted.until { heard.contains { $0.hasSuffix(count) } })
            try? await Task.sleep(for: .seconds(1))
            await mounted.settle()
            #expect(heard.filter { $0.hasSuffix(count) } == ["\(SearchScope.appleMusic.title.text). \(count)"])
        }
    }
}
