import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

extension MountedTests {
    /// La página Buscar entera: el título, el campo, los avisos y lo que se anuncia.
    @MainActor struct SearchPageTests {
        private static let title = L10n.search.text
        private static let results = Route.shelf(id: "search:la", title: "la")
        private let source = RecordingSource()

        private func shelf(_ style: Shelf.Style) -> Shelf { Shelf(id: "a", title: "Categorías", style: style, items: (0..<3).map { MediaCard(id: "\($0)", title: "T\($0)", route: .shelf(id: "\($0)", title: "")) }) }

        private func mount(_ route: Route = .search, width: CGFloat = 1088) async -> (Mounted, RootModel) {
            let root = RootModel(source: source, initialRoute: route, search: source, isDebugPanelVisible: false, defaults: .temporary())
            let page = PageView(page: root.page(for: root.navigation.current)).environment(root).environment(\.pageLayout, PageLayout(width: width))
            let mounted = Mounted(page, size: CGSize(width: width, height: 700), isAccessible: true)
            await mounted.settle()
            return (mounted, root)
        }

        private func titles(_ mounted: Mounted) -> [Mounted.Element] { mounted.elements.filter { $0.role == "AXHeading" && $0.label == Self.title } }

        /// Una vez, arriba, y donde el de cualquier otra página: también al buscar.
        @Test func theTitleStaysWhereInTheOtherPages() async throws {
            source.page = .shelves(title: Self.title, [shelf(.tiles)])
            source.resultsRoute = Self.results
            let (home, _) = await mount(.home)
            let place = try #require(titles(home).first).frame.maxY - home.window.frame.minY
            home.close()
            let (mounted, root) = await mount()
            defer { mounted.close() }
            func check(_ mode: String) throws {
                let found = titles(mounted)
                #expect(found.count == 1, "\(mode): \(found.count) títulos")
                let shown = try #require(found.first).frame.offsetBy(dx: 0, dy: -mounted.window.frame.minY)
                #expect(abs(shown.maxY - place) <= 1, "\(mode)")
                let field = try #require(mounted.views(NSTextField.self).first { $0.isEditable })
                #expect(field.convert(field.bounds, to: nil).maxY < shown.minY, "el campo va debajo")
            }
            try check("categorías")
            #expect(mounted.elements.contains { $0.role == "AXButton" && $0.label.hasPrefix("T0") })
            root.search.setText("la")
            await mounted.settle()
            try check("escribiendo")
            root.search.submit()
            await mounted.settle()
            #expect(root.search.mode == .results(Self.results))
            try check("resultados")
        }

        @Test func theFieldDoesNotStretchWithThePage() async throws {
            let (mounted, _) = await mount()
            defer { mounted.close() }
            let field = try #require(mounted.elements.first { $0.role == "AXTextField" })
            #expect(field.frame.width <= 480)
            let scope = try #require(mounted.views(NSSegmentedControl.self).first)
            #expect(scope.convert(scope.bounds, to: nil).minX < 34 + 480 + 20, "el selector, a su lado")
        }

        /// Al repetir una búsqueda que no contesta, lo que se veía sigue ahí y se dice que es lo de antes.
        @Test func whatWasFoundSaysItIsOldAndCanBeRetried() async throws {
            source.page = .shelves(title: "la", [shelf(.cards)])
            source.resultsRoute = Self.results
            let (mounted, root) = await mount()
            defer { mounted.close() }
            root.search.setText("la")
            root.search.submit()
            await mounted.settle()
            let page = try #require(root.search.resultsPage)
            #expect(!mounted.elements.contains { $0.value.contains(L10n.showingSaved.text) } && mounted.element(L10n.retry.text) == nil)
            page.apply(PageState(errorMessage: "Sin conexión"))
            #expect(await mounted.until { mounted.element(L10n.retry.text) != nil })
            #expect(mounted.elements.contains { $0.value.contains(L10n.showingSaved.text) })
            #expect(mounted.elements.contains { $0.role == "AXButton" && $0.label.hasPrefix("T0") }, "lo encontrado no se va")
            mounted.element(L10n.retry.text)?.press()
            #expect(await mounted.until { page.isReloading && page.state.errorMessage == nil })
        }

        /// Lo encontrado se renueva solo: con la página a la vista, en cuanto cambia la biblioteca; y si ha cambiado
        /// mientras se miraba otra, al volver.
        @Test func whatWasFoundFollowsTheLibrary() async throws {
            func found(_ title: String) { source.foundInLibrary = LibrarySearchContent(songs: [TrackRow(id: title, title: title, artist: "Ana")]) }
            found("Azotea")
            let (mounted, root) = await mount()
            root.search.setScope(.library)
            root.search.setText("la")
            #expect(await mounted.until { mounted.elements.contains { $0.label.contains("Azotea") } })
            found("Balcón")
            source.libraryRevision?.bump()
            #expect(await mounted.until { mounted.elements.contains { $0.label.contains("Balcón") } }, "con la página a la vista")
            mounted.close()
            found("Cornisa")
            source.libraryRevision?.bump()
            await mounted.settle()
            #expect(root.search.library.songs.map(\.title) == ["Balcón"], "sin nadie mirando no se busca")
            let again = Mounted(PageView(page: root.page(for: root.navigation.current)).environment(root).environment(\.pageLayout, PageLayout(width: 1088)), size: CGSize(width: 1088, height: 700))
            defer { again.close() }
            #expect(await again.until { root.search.library.songs.map(\.title) == ["Cornisa"] }, "al volver")
        }

        /// Las capas tapadas siguen montadas: desactivadas, el tabulador no se para en lo que no se ve.
        @Test func aCoveredLayerIsDisabled() async {
            final class Seen { var isEnabled: Bool? }
            struct Probe: View {
                let seen: Seen
                @Environment(\.isEnabled) private var isEnabled
                var body: some View {
                    let _ = seen.isEnabled = isEnabled
                    Color.clear
                }
            }
            for isShown in [true, false] {
                let seen = Seen(), mounted = Mounted(Probe(seen: seen).modifier(SearchLayer(isShown: isShown, isTyping: false)))
                #expect(await mounted.until { seen.isEnabled != nil })
                #expect(seen.isEnabled == isShown)
                mounted.close()
            }
        }

        /// Tras Intro no se oía nada hasta ir a buscarlo.
        @Test func theAnswerOfTheCatalogIsAnnounced() async throws {
            var heard: [String] = []
            let original = Announcer.post
            Announcer.post = { heard.append($0) }
            defer { Announcer.post = original }
            source.resultsRoute = Self.results
            let (mounted, root) = await mount()
            defer { mounted.close() }
            root.search.setText("la")
            root.search.submit()
            await mounted.settle()
            #expect(!heard.contains { $0.contains("3") })
            let page = try #require(root.search.resultsPage)
            page.apply(PageState(content: .shelves(title: "la", [shelf(.cards)])))
            #expect(await mounted.until { heard.contains(L10n.searchCount.text("3")) })
            page.apply(PageState(content: .shelves(title: "la", [shelf(.cards), shelf(.cards)])))
            await mounted.settle()
            #expect(heard.filter { $0 == L10n.searchCount.text("3") || $0 == L10n.searchCount.text("6") }.count == 1, "una sola vez: \(heard)")
        }
    }
}
