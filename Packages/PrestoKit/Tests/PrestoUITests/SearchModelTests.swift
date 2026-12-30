import Foundation
import Testing
@testable import PrestoUI

/// Buscador de mentira: la biblioteca responde al momento y las sugerencias, cuando la prueba quiere.
@MainActor
private final class FakeSearch: SearchSource {
    struct Failed: Error {}

    private(set) var librarySearches: [String] = []
    private(set) var asked: [String] = []
    private var pending: [String: CheckedContinuation<[SearchSuggestion], any Error>] = [:]
    var library: (String) -> LibrarySearchContent = { FakeSearch.content($0) }

    static func content(_ term: String, songs: Int = 2, albums: Int = 1) -> LibrarySearchContent {
        LibrarySearchContent(
            songs: (0..<songs).map { TrackRow(id: "l\($0)-\(term)", title: "Canción \($0)", artist: "Artista") },
            albums: (0..<albums).map { MediaCard(id: "a\($0)", title: "Álbum", route: .album(id: "a\($0)", library: true)) },
            songsRoute: songs == 0 ? nil : .shelf(id: "library-search:" + term, title: term)
        )
    }

    func searchLibrary(_ text: String, limitPerKind: Int) -> LibrarySearchContent {
        librarySearches.append(text)
        return library(text)
    }

    /// No respeta la cancelación a propósito: así se comprueba que el modelo descarta lo viejo.
    func suggestions(for text: String) async throws -> [SearchSuggestion] {
        asked.append(text)
        return try await withCheckedThrowingContinuation { pending[text] = $0 }
    }

    func results(for text: String) -> Route? { text.isEmpty ? nil : .shelf(id: "search:" + text, title: text) }

    func answer(_ text: String, with result: Result<[SearchSuggestion], any Error>) async {
        for _ in 0..<1000 where pending[text] == nil { await Task.yield() }
        pending.removeValue(forKey: text)?.resume(with: result)
        for _ in 0..<20 { await Task.yield() }
    }

    func answer(_ text: String, _ terms: [String]) async {
        await answer(text, with: .success(terms.map { .term(search: $0, display: $0) }))
    }
}

@MainActor
private final class FakePages: PageSource {
    var states: [Route: PageState] = [:]
    private(set) var played: [(id: String, route: Route)] = []
    private(set) var playedCards: [String] = []
    private(set) var reloads: [Route] = []

    func cachedState(for route: Route) -> PageState? { states[route] }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func reload(_ route: Route) { reloads.append(route) }
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) { played.append((track.id, route)) }
    func play(_ card: MediaCard) { playedCards.append(card.id) }
}

@MainActor
private struct Fixture {
    let search = FakeSearch()
    let pages = FakePages()
    let model: SearchModel
    let opened = Opened()

    final class Opened { var routes: [Route] = [] }

    init() {
        model = SearchModel(source: search, pages: pages)
        model.open = { [opened] in opened.routes.append($0) }
    }

    /// Los resultados del catálogo de `term`, con `songs` canciones y una fila de álbumes.
    func catalog(_ term: String, songs: Int) {
        let cards = (0..<songs).map { index in
            MediaCard(id: "c\(index)", title: "C\(index)", playable: .track(TrackRow(id: "c\(index)", title: "C\(index)", artist: "A")))
        }
        pages.states[.shelf(id: "search:" + term, title: term)] = PageState(content: .shelves(title: term, [
            Shelf(id: "songs", title: "Songs", items: cards),
            Shelf(id: "albums", title: "Albums", items: [MediaCard(id: "z", title: "Z", route: .album(id: "z", library: false))]),
        ]))
    }
}

@MainActor
private func terms(_ model: SearchModel) -> [String] {
    model.suggestions.compactMap { if case .term(let term, _) = $0 { term } else { nil } }
}

@MainActor
@Suite struct SearchReloadTests {
    /// ⌘R en Buscar: lo que se ve, no la página de categorías que hay debajo.
    @Test func reloadsWhatIsOnScreen() async {
        let search = FakeSearch(), pages = FakePages()
        pages.states[.search] = PageState(content: .shelves(title: "Buscar", []))
        let root = RootModel(source: pages, initialRoute: .search, search: search, isDebugPanelVisible: false)
        root.start()
        root.reloadPage()
        #expect(pages.reloads == [.search])

        root.search.setText("la")
        await search.answer("la", ["uno"])
        root.reloadPage()
        #expect(pages.reloads == [.search])
        #expect(search.librarySearches == ["la", "la"])
        #expect(terms(root.search) == ["uno"], "las sugerencias se quedan mientras llegan otras")
        await search.answer("la", ["dos"])
        #expect(search.asked == ["la", "la"] && terms(root.search) == ["dos"])

        root.search.submit()
        root.reloadPage()
        #expect(pages.reloads == [.search, .shelf(id: "search:la", title: "la")])
        #expect(root.search.mode == .results(.shelf(id: "search:la", title: "la")))
        root.stop()
    }

    /// Repetir una búsqueda sin resultados no quita el mensaje para volver a ponerlo (y a decirlo).
    @Test func noResultsStaysWhileAskingAgain() async {
        let fixture = Fixture()
        fixture.search.library = { _ in LibrarySearchContent() }
        fixture.model.setText("xyz")
        #expect(!fixture.model.hasNoResults)
        await fixture.search.answer("xyz", [])
        #expect(fixture.model.hasNoResults)
        fixture.model.reload()
        #expect(fixture.model.isSuggesting && fixture.model.hasNoResults)
        await fixture.search.answer("xyz", ["ahora sí"])
        #expect(!fixture.model.hasNoResults)
        // Otra búsqueda empieza de cero.
        fixture.model.setText("xyzz")
        #expect(!fixture.model.hasNoResults)
    }

    /// La biblioteca ha cambiado entre medias: sigue elegida la misma canción, en su sitio nuevo.
    @Test func theSelectionFollowsTheSongAfterAReload() async {
        let fixture = Fixture()
        fixture.search.library = { FakeSearch.content($0, songs: 4) }
        fixture.model.setText("la")
        await fixture.search.answer("la", [])
        fixture.model.move(1); fixture.model.move(1)
        let typed = fixture.model.selectedItem?.id
        func shift() {
            fixture.search.library = { term in
                var content = FakeSearch.content(term, songs: 4)
                content.songs.insert(TrackRow(id: "nueva", title: "Nueva", artist: "A"), at: 0)
                return content
            }
        }
        shift()
        fixture.model.reload()
        #expect(typed != nil && fixture.model.selectedItem?.id == typed && fixture.model.selection == 2)

        fixture.search.library = { FakeSearch.content($0, songs: 4) }
        fixture.model.reload()
        await fixture.search.answer("la", [])
        fixture.model.escape()
        fixture.model.submit()
        fixture.model.move(1); fixture.model.move(1)
        let song = fixture.model.librarySongRows[1].id
        shift()
        fixture.model.reload()
        #expect(fixture.model.songSelection == .init(isLibrary: true, index: 2) && fixture.model.librarySongRows[2].id == song)
        // Si ya no está, no queda elegida otra.
        fixture.search.library = { _ in LibrarySearchContent() }
        fixture.model.reload()
        #expect(fixture.model.songSelection == nil)
    }
}

@MainActor
@Suite struct SearchTypingTests {
    @Test func theLibraryIsThereBeforeSetTextReturns() {
        let fixture = Fixture()
        fixture.model.setText("la")
        #expect(fixture.model.mode == .typing)
        #expect(fixture.model.library.songs.first?.id == "l0-la")
        #expect(fixture.model.isSuggesting)
    }

    @Test func emptyTextGoesBackToTheCategoriesAndAsksNothing() async {
        let fixture = Fixture()
        fixture.model.setText("   ")
        #expect(fixture.model.mode == .landing)
        fixture.model.setText("la")
        fixture.model.setText("")
        #expect(fixture.model.mode == .landing && fixture.model.library.isEmpty && fixture.model.suggestions.isEmpty && !fixture.model.isSuggesting)
        #expect(fixture.search.librarySearches == ["la"])
    }

    @Test func extraSpacesAreTheSameSearch() async {
        let fixture = Fixture()
        fixture.model.setText("la")
        fixture.model.setText("la ")
        fixture.model.setText("  la  ")
        #expect(fixture.search.librarySearches == ["la"])
        #expect(fixture.model.text == "  la  ")
        await fixture.search.answer("la", ["uno"])
        #expect(terms(fixture.model) == ["uno"])
    }

    @Test func oldAnswersAreDiscarded() async {
        let fixture = Fixture()
        fixture.model.setText("r")
        await Task.yield()
        fixture.model.setText("ro")
        await fixture.search.answer("ro", ["nueva"])
        await fixture.search.answer("r", ["vieja"])
        #expect(terms(fixture.model) == ["nueva"])
        #expect(!fixture.model.isSuggesting)
    }

    @Test func anOldFailureDoesNotHideTheNewAnswer() async {
        let fixture = Fixture()
        fixture.model.setText("r")
        await Task.yield()
        fixture.model.setText("ro")
        await fixture.search.answer("ro", ["nueva"])
        await fixture.search.answer("r", with: .failure(FakeSearch.Failed()))
        #expect(!fixture.model.suggestionsFailed && terms(fixture.model) == ["nueva"])
    }

    @Test func previousSuggestionsStayWhileTheNextOnesArrive() async {
        let fixture = Fixture()
        fixture.model.setText("r")
        await fixture.search.answer("r", ["uno"])
        fixture.model.setText("ro")
        #expect(terms(fixture.model) == ["uno"] && fixture.model.isSuggesting)
    }

    @Test func aNetworkErrorKeepsTheLibrary() async {
        let fixture = Fixture()
        fixture.model.setText("la")
        await fixture.search.answer("la", with: .failure(FakeSearch.Failed()))
        #expect(fixture.model.suggestionsFailed && fixture.model.suggestions.isEmpty && !fixture.model.isSuggesting)
        #expect(!fixture.model.library.isEmpty && !fixture.model.hasNoResults)
    }

    @Test func noResultsOnlyOnceTheCatalogHasAnswered() async {
        let fixture = Fixture()
        fixture.search.library = { _ in LibrarySearchContent() }
        fixture.model.setText("zzz")
        #expect(!fixture.model.hasNoResults)
        await fixture.search.answer("zzz", [])
        #expect(fixture.model.hasNoResults)
    }

    @Test func typingShowsOnlyAFewOfEachKind() async {
        let fixture = Fixture()
        fixture.search.library = { FakeSearch.content($0, songs: 20, albums: 20) }
        fixture.model.setText("la")
        await fixture.search.answer("la", (0..<12).map(String.init))
        #expect(fixture.model.items.count == SearchModel.typingSuggestions + SearchModel.typingSongs + SearchModel.typingCards)
    }
}

@MainActor
@Suite struct SearchKeyboardTests {
    /// Dos sugerencias, dos canciones y un álbum de la biblioteca.
    private func typed() async -> Fixture {
        let fixture = Fixture()
        fixture.model.setText("la")
        await fixture.search.answer("la", ["uno", "dos"])
        return fixture
    }

    @Test func arrowsGoThroughSuggestionsThenLibraryAndBackToTheField() async {
        let model = await typed().model
        model.move(-1)
        #expect(model.selection == nil)
        model.move(1)
        #expect(model.selectedItem == .suggestion(.term(search: "uno", display: "uno")))
        model.move(1); model.move(1)
        guard case .librarySong(let song)? = model.selectedItem else { Issue.record("no es una canción"); return }
        #expect(song.id == "l0-la")
        for _ in 0..<10 { model.move(1) }
        #expect(model.selection == model.items.count - 1)
        for _ in 0..<10 { model.move(-1) }
        #expect(model.selection == nil)
    }

    @Test func theChosenRowHasATitleToAnnounce() async {
        let model = await typed().model
        #expect(model.selectedTitle == nil)
        model.move(1)
        #expect(model.selectedTitle == "uno")
        model.move(1); model.move(1)
        #expect(model.selectedTitle == "Canción 0, Artista")
    }

    @Test func arrowsDoNothingOnTheCategories() {
        #expect(!Fixture().model.move(1))
    }

    @Test func theSelectionFollowsItsItemWhenSuggestionsChange() async {
        let fixture = await typed()
        fixture.model.setText("las")
        fixture.model.move(1); fixture.model.move(1); fixture.model.move(1)
        let selected = fixture.model.selectedItem
        #expect(selected != nil)
        await fixture.search.answer("las", ["a", "b", "c"])
        // La biblioteca es la de «las»: la canción elegida sigue siendo la misma.
        #expect(fixture.model.selectedItem == selected)
    }

    @Test func typingDropsTheSelection() async {
        let model = await typed().model
        model.move(1)
        model.setText("las")
        #expect(model.selection == nil)
    }

    @Test func escapeDropsTheSelectionThenTheTextThenNothing() async {
        let model = await typed().model
        model.move(1)
        #expect(model.escape() && model.selection == nil && model.text == "la")
        #expect(model.escape() && model.text.isEmpty && model.mode == .landing)
        #expect(!model.escape())
    }

    @Test func enterWithoutSelectionShowsTheResultsOfTheText() async {
        let model = await typed().model
        model.submit()
        #expect(model.mode == .results(.shelf(id: "search:la", title: "la")))
        #expect(model.catalogPage != nil && model.libraryPage?.route == .shelf(id: "library-search:la", title: "la"))
    }

    @Test func enterOnASuggestedTextSearchesIt() async {
        let model = await typed().model
        model.move(1); model.move(1)
        model.submit()
        #expect(model.text == "dos" && model.mode == .results(.shelf(id: "search:dos", title: "dos")))
        #expect(model.library.songs.first?.id == "l0-dos")
    }

    @Test func enterOnALibrarySongPlaysItInTheFoundSongs() async {
        let fixture = await typed()
        fixture.model.move(1); fixture.model.move(1); fixture.model.move(1); fixture.model.move(1)
        fixture.model.submit()
        #expect(fixture.pages.played.map(\.id) == ["l1-la"])
        #expect(fixture.pages.played.first?.route == .shelf(id: "library-search:la", title: "la"))
        #expect(fixture.model.mode == .typing)
    }

    @Test func enterOnACardOpensItAndASongCardPlays() async {
        let fixture = await typed()
        for _ in 0..<5 { fixture.model.move(1) }
        fixture.model.submit()
        #expect(fixture.opened.routes == [.album(id: "a0", library: true)])
        fixture.model.activate(.suggestion(.item(MediaCard(id: "s", title: "S", playable: .track(TrackRow(id: "s", title: "S", artist: "A"))))))
        #expect(fixture.pages.playedCards == ["s"])
    }
}

@MainActor
@Suite struct SearchResultsTests {
    private func results(songs: Int = 8, catalogSongs: Int = 3) -> Fixture {
        let fixture = Fixture()
        fixture.search.library = { FakeSearch.content($0, songs: songs) }
        fixture.catalog("la", songs: catalogSongs)
        fixture.model.setText("la")
        fixture.model.submit()
        return fixture
    }

    @Test func theCatalogStateComesFromThePage() {
        let shelf = Shelf(id: "albums", title: "A", items: [MediaCard(id: "1", title: "1")])
        #expect(SearchModel.catalog(for: PageState(isRefreshing: true)) == .loading)
        #expect(SearchModel.catalog(for: PageState(content: .shelves(title: "x", [shelf]), isRefreshing: true)) == .loaded([shelf]))
        #expect(SearchModel.catalog(for: PageState(content: .placeholder(title: "x", message: "nada"))) == .empty)
        #expect(SearchModel.catalog(for: PageState(content: .shelves(title: "x", []))) == .empty)
        #expect(SearchModel.catalog(for: PageState(errorMessage: "sin red")) == .failed("sin red"))
        // Con algo guardado, un fallo al actualizar no lo quita.
        #expect(SearchModel.catalog(for: PageState(content: .shelves(title: "x", [shelf]), errorMessage: "sin red")) == .loaded([shelf]))
    }

    @Test func arrowsGoFromTheLibrarySongsToTheCatalogOnes() {
        let fixture = results()
        let model = fixture.model
        #expect(model.librarySongRows.count == SearchModel.resultSongs && model.catalogSongRows.count == 3)
        model.move(1)
        #expect(model.songSelection == .init(isLibrary: true, index: 0))
        for _ in 0..<SearchModel.resultSongs { model.move(1) }
        #expect(model.songSelection == .init(isLibrary: false, index: 0))
        #expect(model.libraryPage?.selectedTrack == nil)
        model.submit()
        #expect(fixture.pages.played.last?.id == "c0" && fixture.pages.played.last?.route == .shelf(id: "search:la", title: "la"))
        model.move(-1)
        model.submit()
        #expect(fixture.pages.played.last?.route == .shelf(id: "library-search:la", title: "la"))
    }

    @Test func escapeInTheResultsDropsTheSongThenTheText() {
        let model = results().model
        model.move(1)
        #expect(model.escape() && model.songSelection == nil && model.text == "la")
        #expect(model.escape() && model.mode == .landing && model.catalogPage == nil)
    }

    @Test func typingLeavesTheResults() {
        let model = results().model
        model.setText("las")
        #expect(model.mode == .typing && model.catalogPage == nil && model.libraryPage == nil)
    }

    @Test func emptyCatalogAndLibraryIsNoResults() {
        let fixture = Fixture()
        fixture.search.library = { _ in LibrarySearchContent() }
        fixture.pages.states[.shelf(id: "search:zzz", title: "zzz")] = PageState(content: .placeholder(title: "zzz", message: ""))
        fixture.model.setText("zzz")
        fixture.model.submit()
        #expect(fixture.model.hasNoResults)
    }

    @Test func aSongThatCannotBePlayedIsNotPlayed() {
        let fixture = Fixture()
        fixture.search.library = { term in
            LibrarySearchContent(songs: [TrackRow(id: "x", title: "X", artist: "A", isPlayable: false)], songsRoute: .librarySongs)
        }
        fixture.model.setText("x")
        fixture.model.submit()
        fixture.model.move(1)
        fixture.model.submit()
        #expect(fixture.pages.played.isEmpty)
    }
}

@MainActor
@Suite struct SearchNavigationTests {
    @Test func commandFGoesToSearchFromAnywhereAndAsksForTheCursor() {
        let root = RootModel(source: FakePages(), initialRoute: .home, search: FakeSearch(), isDebugPanelVisible: false)
        root.showSearch()
        #expect(root.navigation.current.route == .search && root.search.focusRequest == 1)
        root.open(.album(id: "1", library: false))
        root.showSearch()
        #expect(root.navigation.current.route == .search && !root.navigation.canGoBack && root.search.focusRequest == 2)
        root.showSearch()
        #expect(root.search.focusRequest == 3)
    }

    @Test func openingFromTheSearchNavigates() {
        let root = RootModel(source: FakePages(), initialRoute: .search, search: FakeSearch(), isDebugPanelVisible: false)
        root.search.activate(.libraryCard(MediaCard(id: "a", title: "A", route: .album(id: "a", library: true))))
        #expect(root.navigation.current.route == .album(id: "a", library: true) && root.navigation.canGoBack)
    }
}
