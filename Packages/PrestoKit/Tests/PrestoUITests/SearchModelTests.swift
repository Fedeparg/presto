import Foundation
import Testing
@testable import PrestoUI

/// Buscador de mentira: la biblioteca responde al momento y las sugerencias, cuando la prueba quiere.
@MainActor
private final class FakeSearch: SearchSource {
    struct Failed: Error {}

    private(set) var librarySearches: [String] = []
    private(set) var asked: [String] = []
    /// Las que pedían una respuesta nueva.
    private(set) var repeated: [String] = []
    private var pending: [String: CheckedContinuation<[SearchSuggestion], any Error>] = [:]
    var library: (String) -> LibrarySearchContent = { FakeSearch.content($0) }

    static func content(_ term: String, songs: Int = 2, albums: Int = 1) -> LibrarySearchContent {
        LibrarySearchContent(
            songs: (0..<songs).map { TrackRow(id: "l\($0)-\(term)", title: "Canción \($0)", artist: "Artista") },
            albums: (0..<albums).map { MediaCard(id: "a\($0)", title: "Álbum", route: .album(id: "a\($0)", library: true)) },
            songsRoute: songs == 0 ? nil : .shelf(id: "library-search:" + term, title: term),
            albumsRoute: albums == 0 ? nil : .shelf(id: "library-search-albums:" + term, title: term)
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

    func suggestions(for text: String, isRepeat: Bool) async throws -> [SearchSuggestion] {
        if isRepeat { repeated.append(text) }
        return try await suggestions(for: text)
    }

    private(set) var resultsAsked: [String] = []
    func results(for text: String) -> Route? {
        resultsAsked.append(text)
        return text.isEmpty ? nil : .shelf(id: "search:" + text, title: text)
    }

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
    let libraryRevision: LibraryRevision? = LibraryRevision()
    /// Las páginas a las que se ha suscrito alguien y las precargadas: lo que saldría a la red.
    private(set) var requested: [Route] = []

    func cachedState(for route: Route) -> PageState? { states[route] }
    func states(for route: Route) -> AsyncStream<PageState> {
        requested.append(route)
        return AsyncStream { $0.finish() }
    }
    func prefetch(_ route: Route) { requested.append(route) }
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

    init(_ scope: SearchScope = .appleMusic, defaults: UserDefaults = .temporary()) {
        defaults.set(scope.rawValue, forKey: SearchScope.key)
        model = SearchModel(source: search, pages: pages, defaults: defaults)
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
        #expect(search.librarySearches.isEmpty)
        #expect(terms(root.search) == ["uno"], "las sugerencias se quedan mientras llegan otras")
        await search.answer("la", ["dos"])
        #expect(search.asked == ["la", "la"] && terms(root.search) == ["dos"])
        #expect(search.repeated == ["la"], "⌘R no se conforma con lo que ya se sabía")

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
    @Test func theSelectionFollowsTheSongAfterAReload() throws {
        let fixture = Fixture(.library)
        fixture.search.library = { FakeSearch.content($0, songs: 4) }
        fixture.model.setText("la")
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
        fixture.model.escape()
        fixture.model.submit()
        fixture.model.move(1); fixture.model.move(1)
        let song = try #require(fixture.model.songRows.dropFirst().first).id
        shift()
        fixture.model.reload()
        #expect(fixture.model.resultsPage?.selectedTrack == 2 && fixture.model.songRows.dropFirst(2).first?.id == song)
        // Si ya no está, no queda elegida otra.
        fixture.search.library = { _ in LibrarySearchContent() }
        fixture.model.reload()
        #expect(fixture.model.resultsPage?.selectedTrack == nil)
    }
}

@MainActor
@Suite struct SearchTypingTests {
    @Test func theLibraryIsThereBeforeSetTextReturns() {
        let fixture = Fixture(.library)
        fixture.model.setText("la")
        #expect(fixture.model.mode == .typing)
        #expect(fixture.model.library.songs.first?.id == "l0-la")
        #expect(!fixture.model.isSuggesting)
    }

    @Test(arguments: SearchScope.allCases) func emptyTextGoesBackToTheStart(_ scope: SearchScope) async {
        let fixture = Fixture(scope)
        fixture.model.setText("   ")
        #expect(fixture.model.mode == .landing)
        fixture.model.setText("la")
        fixture.model.setText("")
        #expect(fixture.model.mode == .landing && fixture.model.library.isEmpty && fixture.model.suggestions.isEmpty && !fixture.model.isSuggesting)
        #expect(fixture.search.librarySearches == (scope == .library ? ["la"] : []))
    }

    @Test func extraSpacesAreTheSameSearch() async {
        let fixture = Fixture()
        fixture.model.setText("la")
        fixture.model.setText("la ")
        fixture.model.setText("  la  ")
        #expect(fixture.model.text == "  la  ")
        await fixture.search.answer("la", ["uno"])
        #expect(fixture.search.asked == ["la"])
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

    /// Al cambiar de cuenta: nada de lo anterior, tampoco lo que llegue después.
    @Test func resettingForgetsEverythingButTheScope() async {
        let fixture = Fixture(), model = fixture.model
        model.setText("la")
        await fixture.search.answer("la", ["la perla"])
        model.move(1)
        model.setText("la p")
        let asking = model.suggestionTask
        model.reset()
        #expect(model.text.isEmpty && model.mode == .landing && model.suggestions.isEmpty && model.selection == nil)
        #expect(!model.isSuggesting && asking?.isCancelled == true && model.suggestionTask == nil)
        await fixture.search.answer("la p", ["la perla"])
        #expect(model.suggestions.isEmpty && model.mode == .landing, "lo pedido antes ya no vale")
        // El mismo texto de antes se busca otra vez.
        model.setText("la p")
        await fixture.search.answer("la p", ["la primavera"])
        #expect(model.mode == .typing && terms(model) == ["la primavera"])

        let library = Fixture(.library).model
        library.setText("a")
        library.submit()
        library.reset()
        #expect(library.mode == .landing && library.library.isEmpty && library.resultsPage == nil && library.scope == .library)
    }

    @Test func previousSuggestionsStayWhileTheNextOnesArrive() async {
        let fixture = Fixture()
        fixture.model.setText("r")
        await fixture.search.answer("r", ["uno"])
        fixture.model.setText("ro")
        #expect(terms(fixture.model) == ["uno"] && fixture.model.isSuggesting)
    }

    @Test func aNetworkErrorIsNotAnEmptyResult() async {
        let fixture = Fixture()
        fixture.model.setText("la")
        await fixture.search.answer("la", with: .failure(FakeSearch.Failed()))
        #expect(fixture.model.suggestionsFailed && fixture.model.suggestions.isEmpty && !fixture.model.isSuggesting)
        #expect(!fixture.model.hasNoResults)
    }

    @Test func noResultsOnlyOnceTheCatalogHasAnswered() async {
        let fixture = Fixture()
        fixture.model.setText("zzz")
        #expect(!fixture.model.hasNoResults)
        await fixture.search.answer("zzz", [])
        #expect(fixture.model.hasNoResults)
    }

    @Test func typingShowsOnlyAFewOfEachKind() async {
        let library = Fixture(.library)
        library.search.library = { FakeSearch.content($0, songs: 20, albums: 20) }
        library.model.setText("la")
        #expect(library.model.items.count == SearchModel.typingSongs + SearchModel.typingCards)
        let catalog = Fixture()
        catalog.model.setText("la")
        let cards = (0..<12).map { SearchSuggestion.item(MediaCard(id: "\($0)", title: "\($0)")) }
        await catalog.search.answer("la", with: .success(cards + (0..<12).map { .term(search: "\($0)", display: "\($0)") }))
        #expect(catalog.model.panel.terms.count == SearchModel.typingTerms && catalog.model.panel.found.count == SearchModel.typingItems)
        #expect(catalog.model.items == catalog.model.panel.terms + catalog.model.panel.found, "las flechas van por lo que se ve")
    }
}

@MainActor
@Suite struct SearchKeyboardTests {
    /// Dos sugerencias.
    private func typed() async -> Fixture {
        let fixture = Fixture()
        fixture.model.setText("la")
        await fixture.search.answer("la", ["uno", "dos"])
        return fixture
    }

    /// Dos canciones y un álbum de la biblioteca.
    private func typedInLibrary() -> Fixture {
        let fixture = Fixture(.library)
        fixture.model.setText("la")
        return fixture
    }

    @Test func arrowsGoThroughTheSuggestions() async {
        let model = await typed().model
        model.move(1)
        #expect(model.selectedItem == .suggestion(.term(search: "uno", display: "uno")))
        for _ in 0..<5 { model.move(1) }
        #expect(model.selectedItem == .suggestion(.term(search: "dos", display: "dos")))
    }

    @Test func arrowsGoThroughTheLibraryAndBackToTheField() {
        let model = typedInLibrary().model
        model.move(-1)
        #expect(model.selection == nil)
        model.move(1)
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
        let library = typedInLibrary().model
        library.move(1)
        #expect(library.selectedTitle == "Canción 0, \(L10n.infoSong.text) · Artista")
    }

    @Test func arrowsDoNothingOnTheCategories() {
        #expect(!Fixture().model.move(1))
    }

    @Test func theSelectionFollowsItsItemWhenSuggestionsChange() async {
        let fixture = await typed()
        fixture.model.setText("las")
        fixture.model.move(1); fixture.model.move(1)
        let selected = fixture.model.selectedItem
        #expect(selected != nil)
        await fixture.search.answer("las", ["a", "b", "dos"])
        #expect(fixture.model.selectedItem == selected && fixture.model.selection == 2)
    }

    @Test func typingDropsTheSelection() async {
        let model = await typed().model
        model.move(1)
        model.setText("las")
        #expect(model.selection == nil)
    }

    @Test func escapeClosesThePanelThenDropsTheTextThenNothing() async {
        let model = await typed().model
        model.move(1)
        #expect(model.escape() && model.selection == nil && !model.isPanelShown && model.text == "la")
        // Las flechas lo vuelven a abrir, y escribir también.
        #expect(!model.move(-1) && !model.isPanelShown)
        #expect(model.move(1) && model.isPanelShown && model.selection == 0)
        model.escape()
        model.setText("las")
        #expect(model.isPanelShown)
        model.setText("la")
        model.escape()
        #expect(model.escape() && model.text.isEmpty && model.mode == .landing)
        #expect(!model.escape())
    }

    @Test func enterWithoutSelectionShowsTheResultsOfTheText() async {
        let model = await typed().model
        model.submit()
        #expect(model.mode == .results(.shelf(id: "search:la", title: "la")))
        #expect(model.resultsPage?.route == .shelf(id: "search:la", title: "la"))
    }

    @Test func enterOnASuggestedTextSearchesIt() async {
        let model = await typed().model
        model.move(1); model.move(1)
        model.submit()
        #expect(model.text == "dos" && model.mode == .results(.shelf(id: "search:dos", title: "dos")))
    }

    @Test func enterOnALibrarySongPlaysItInTheFoundSongs() {
        let fixture = typedInLibrary()
        fixture.model.move(1); fixture.model.move(1)
        fixture.model.submit()
        #expect(fixture.pages.played.map(\.id) == ["l1-la"])
        #expect(fixture.pages.played.first?.route == .shelf(id: "library-search:la", title: "la"))
        #expect(fixture.model.mode == .typing)
    }

    @Test func enterOnACardOpensItAndASongCardPlays() {
        let fixture = typedInLibrary()
        for _ in 0..<3 { fixture.model.move(1) }
        fixture.model.submit()
        #expect(fixture.opened.routes == [.album(id: "a0", library: true)])
        fixture.model.activate(.suggestion(.item(MediaCard(id: "s", title: "S", playable: .track(TrackRow(id: "s", title: "S", artist: "A"))))))
        #expect(fixture.pages.playedCards == ["s"])
    }
}

@MainActor
@Suite struct SearchResultsTests {
    private func results(_ scope: SearchScope = .appleMusic, songs: Int = 8, catalogSongs: Int = 3) -> Fixture {
        let fixture = Fixture(scope)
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

    @Test func arrowsAndEnterPlayTheSongsOfTheScope() {
        for (scope, count, route) in [(SearchScope.library, SearchModel.resultSongs, "library-search:la"), (.appleMusic, 3, "search:la")] {
            let fixture = results(scope), model = fixture.model
            #expect(model.songRows.count == count)
            model.move(1)
            #expect(model.resultsPage?.selectedTrack == 0)
            for _ in 0..<20 { model.move(1) }
            #expect(model.resultsPage?.selectedTrack == count - 1)
            model.submit()
            #expect(fixture.pages.played.last?.id == model.songRows.last?.id)
            #expect(fixture.pages.played.last?.route == .shelf(id: route, title: "la"))
        }
    }

    @Test func seeAllOnlyWhenThereIsMoreThanWhatIsShown() {
        let group = SearchModel.CardGroup(id: "a", kind: .albums, cards: [MediaCard(id: "1", title: "1"), MediaCard(id: "2", title: "2")], route: .libraryAlbums)
        #expect(group.seeAll(ifMoreThan: 2) == nil && group.seeAll(ifMoreThan: 1) == .libraryAlbums)
    }

    @Test func escapeInTheResultsDropsTheSongThenTheText() {
        let model = results().model
        // Las pruebas de VoiceOver, que van a la vez, escuchan en un sitio común.
        model.resultsPage?.say = { _ in }
        model.move(1)
        #expect(model.escape() && model.resultsPage?.selectedTrack == nil && model.text == "la")
        #expect(model.escape() && model.mode == .landing && model.resultsPage == nil)
    }

    /// La página no cambia hasta que se vuelve a buscar.
    @Test(arguments: SearchScope.allCases) func typingLeavesTheResultsWhereTheyWere(_ scope: SearchScope) {
        let fixture = results(scope), model = fixture.model
        let page = model.resultsPage, songs = model.songRows, groups = model.libraryGroups.map(\.id)
        model.setText("las")
        #expect(model.mode == .typing && page != nil && model.resultsPage === page)
        #expect(model.songRows == songs && model.libraryGroups.map(\.id) == groups && model.resultsText == "la")
        // Sus teclas siguen siendo suyas aunque haya otra cosa escrita.
        model.closePanel()
        #expect(model.moveInResults(1) && page?.selectedTrack == 0)
        model.playInResults()
        #expect(fixture.pages.played.last?.id == songs.first?.id)
        // ⌘R, con la biblioteca cambiada: cada uno, lo suyo.
        model.reload()
        #expect(model.resultsPage === page && model.songRows == songs)
        model.setText("")
        #expect(model.mode == .landing && model.resultsPage == nil)
    }

    /// Los del otro sitio no se quedan debajo.
    @Test func changingTheScopeWhileTypingLeavesTheResults() {
        let model = results().model
        model.setText("las")
        model.setScope(.library)
        #expect(model.mode == .typing && model.resultsPage == nil && model.isPanelShown)
    }

    @Test func openingOrSearchingClosesThePanelAndPlayingDoesNot() {
        let fixture = Fixture(.library), model = fixture.model
        model.setText("la")
        model.move(1)
        model.submit()
        #expect(model.isPanelShown && fixture.pages.played.count == 1)
        model.activate(.libraryCard(MediaCard(id: "a", title: "A", route: .album(id: "a", library: true))))
        #expect(!model.isPanelShown && model.text == "la")
        model.openPanel()
        #expect(model.isPanelShown)
        model.submit()
        #expect(!model.isPanelShown && model.resultsPage != nil)
        model.openPanel()
        #expect(!model.isPanelShown, "con lo escrito ya buscado no ofrece nada")
    }

    /// «No hay resultados» no se quita y se pone con cada letra.
    @Test func theNoticeStaysUntilTheNextAnswer() async {
        let fixture = Fixture(), model = fixture.model
        model.setText("zz")
        #expect(!model.isPanelShown, "sin saber nada no sale vacío")
        await fixture.search.answer("zz", [])
        #expect(model.panel == .init(notice: .nothing("zz")) && model.isPanelShown)
        model.setText("zzz")
        #expect(model.panel.notice == .nothing("zz"))
        await fixture.search.answer("zzz", with: .failure(FakeSearch.Failed()))
        #expect(model.panel.notice == .failed)
        model.setText("z")
        await fixture.search.answer("z", ["zeta"])
        #expect(model.panel.notice == nil && model.panel.terms.count == 1)
    }

    @Test func anEmptyCatalogIsNoResults() {
        let fixture = Fixture()
        fixture.pages.states[.shelf(id: "search:zzz", title: "zzz")] = PageState(content: .placeholder(title: "zzz", message: ""))
        fixture.model.setText("zzz")
        fixture.model.submit()
        #expect(fixture.model.hasNoResults)
    }

    @Test func aSongThatCannotBePlayedIsNotPlayed() {
        let fixture = Fixture(.library)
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
@Suite struct SearchScopeTests {
    /// Todo lo que se puede hacer en la biblioteca, sin que nada salga a la red.
    @Test func theLibraryNeverAsksTheNetwork() async {
        let search = FakeSearch(), pages = FakePages()
        let root = RootModel(source: pages, initialRoute: .search, search: search, isDebugPanelVisible: false, defaults: .temporary())
        root.search.setScope(.library)
        root.start()
        root.reloadPage()
        for text in ["l", "la", "las"] { root.search.setText(text) }
        root.reloadPage()
        root.search.move(1)
        root.search.escape()
        root.search.submit()
        root.reloadPage()
        root.search.move(1)
        root.search.submit()
        root.search.setText("")
        root.open(.album(id: "1", library: true))
        root.showSearch()
        root.prefetcher.hover(.search, isInside: true)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(search.asked.isEmpty && search.resultsAsked.isEmpty)
        #expect(pages.requested == [.album(id: "1", library: true)] && pages.reloads.isEmpty)
        #expect(!pages.played.isEmpty)
        // Al volver a Apple Music, las categorías se piden.
        root.search.setScope(.appleMusic)
        #expect(pages.requested.last == .search)
        root.stop()
    }

    @Test func appleMusicDoesNotLookInTheLibrary() async {
        let fixture = Fixture()
        fixture.model.setText("la")
        await fixture.search.answer("la", ["uno"])
        fixture.model.submit()
        #expect(fixture.search.librarySearches.isEmpty && fixture.model.library.isEmpty)
        #expect(fixture.pages.requested == [.shelf(id: "search:la", title: "la")])
    }

    @Test func changingItSearchesTheSameTextInTheOther() async {
        let fixture = Fixture(), model = fixture.model
        model.setText("la")
        await fixture.search.answer("la", ["uno"])
        model.setScope(.library)
        #expect(model.text == "la" && model.mode == .typing && model.library.songs.first?.id == "l0-la")
        #expect(model.suggestions.isEmpty && !model.isSuggesting)
        model.setScope(.appleMusic)
        #expect(model.library.isEmpty && model.isSuggesting)
        await fixture.search.answer("la", ["dos"])
        #expect(terms(model) == ["dos"])
    }

    /// Una respuesta del catálogo que llega ya en la biblioteca no pinta nada.
    @Test func aLateAnswerDoesNotShowUpInTheLibrary() async {
        let fixture = Fixture()
        fixture.model.setText("la")
        await Task.yield()
        fixture.model.setScope(.library)
        await fixture.search.answer("la", ["tarde"])
        #expect(fixture.model.suggestions.isEmpty)
    }

    @Test func changingItInTheResultsKeepsShowingResults() {
        let fixture = Fixture(), model = fixture.model
        fixture.catalog("la", songs: 3)
        model.setText("la")
        model.submit()
        model.setScope(.library)
        #expect(model.mode == .results(.shelf(id: "library-search:la", title: "la")) && model.songRows.first?.id == "l0-la")
        model.setScope(.appleMusic)
        #expect(model.mode == .results(.shelf(id: "search:la", title: "la")) && model.songRows.first?.id == "c0")
    }

    @Test func resultsWithoutSongsUseTheRouteOfWhatThereIs() {
        let fixture = Fixture(.library)
        fixture.search.library = { FakeSearch.content($0, songs: 0) }
        fixture.model.setText("la")
        fixture.model.submit()
        #expect(fixture.model.mode == .results(.shelf(id: "library-search-albums:la", title: "la")) && !fixture.model.hasNoResults)
        #expect(!fixture.model.move(1))
    }

    @Test func nothingInTheLibraryIsKnownAtOnce() {
        let fixture = Fixture(.library)
        fixture.search.library = { _ in LibrarySearchContent() }
        fixture.model.setText("zzz")
        #expect(fixture.model.hasNoResults)
    }

    @Test func itIsRemembered() {
        let defaults = UserDefaults.temporary()
        func model() -> SearchModel { SearchModel(source: FakeSearch(), pages: FakePages(), defaults: defaults) }
        #expect(model().scope == .appleMusic)
        model().setScope(.library)
        #expect(model().scope == .library)
        defaults.set("otra cosa", forKey: SearchScope.key)
        #expect(model().scope == .appleMusic)
    }

    @Test func reloadingTheLibraryFollowsTheChosenSong() {
        let fixture = Fixture(.library), model = fixture.model
        model.setText("la")
        model.submit()
        model.move(1); model.move(1)
        fixture.search.library = { term in
            var content = FakeSearch.content(term, songs: 3)
            content.songs.swapAt(1, 2)
            return content
        }
        model.reload()
        #expect(model.songRows.count == 3 && model.resultsPage?.selectedTrack == 2)
    }

    /// Lo encontrado es una foto de cuando se buscó: se repite si la biblioteca ha cambiado, y solo entonces.
    @Test(arguments: [false, true]) func theLibraryIsSearchedAgainWhenItChanges(_ showsResults: Bool) {
        let fixture = Fixture(.library), model = fixture.model
        model.setText("la")
        if showsResults { model.submit() }
        model.move(1); model.move(1)
        model.refreshLibrary()
        #expect(fixture.search.librarySearches == ["la"], "nada ha cambiado")
        fixture.search.library = { term in
            var content = FakeSearch.content(term, songs: 3)
            content.songs.swapAt(1, 2)
            return content
        }
        fixture.pages.libraryRevision?.bump()
        model.refreshLibrary()
        #expect(fixture.search.librarySearches == ["la", "la"] && model.library.songs.count == 3)
        #expect((showsResults ? model.resultsPage?.selectedTrack : model.selection) == 2, "la elegida sigue elegida")
        model.refreshLibrary()
        #expect(fixture.search.librarySearches.count == 2)
    }

    @Test func aChangeInTheLibraryDoesNotTouchTheCatalogNorTheLanding() {
        let catalog = Fixture(), landing = Fixture(.library)
        catalog.model.setText("la")
        for fixture in [catalog, landing] {
            fixture.pages.libraryRevision?.bump()
            fixture.model.refreshLibrary()
            #expect(fixture.search.librarySearches.isEmpty)
        }
        #expect(catalog.search.repeated.isEmpty)
    }

    /// Tras Intro, el catálogo tarda lo que tarde la red: hay que decir cuándo contesta, y qué.
    @Test func theCatalogsAnswerIsKnownOnce() throws {
        let fixture = Fixture(), model = fixture.model
        model.setText("la")
        model.submit()
        #expect(model.catalogAnswer == nil && model.resultSummary == nil, "aún no ha contestado")
        let page = try #require(model.resultsPage), shelf = Shelf(id: "albums", title: "Álbumes", items: [MediaCard(id: "1", title: "Uno")])
        page.apply(PageState(errorMessage: "Sin conexión"))
        #expect(model.catalogAnswer == .init(route: page.route, hasFailed: true) && model.resultSummary == L10n.searchFailed.text)
        page.apply(PageState(content: .shelves(title: "la", [shelf]), isRefreshing: true))
        let answer = model.catalogAnswer
        #expect(answer == .init(route: page.route, hasFailed: false) && model.resultSummary == L10n.searchCount.text("1"))
        page.apply(PageState(content: .shelves(title: "la", [shelf, shelf])))
        #expect(model.catalogAnswer == answer, "que lleguen más no se vuelve a decir")
    }

    @Test func theAnnouncementSaysWhereAndHowMany() async {
        let fixture = Fixture(), model = fixture.model
        let library = SearchScope.library.title.text, catalog = SearchScope.appleMusic.title.text
        #expect(model.scopeAnnouncement == nil)
        model.setScope(.library)
        #expect(model.scopeAnnouncement == library)
        model.scopeAnnounced()
        model.setText("la")
        #expect(model.scopeAnnouncement == nil, "solo al cambiar de ámbito, no con cada letra")
        model.setScope(.appleMusic)
        #expect(model.scopeAnnouncement == nil, "hasta que lleguen las sugerencias no se sabe cuántas hay")
        await fixture.search.answer("la", ["uno", "dos"])
        #expect(model.scopeAnnouncement == "\(catalog). \(L10n.searchCount.text("2"))")
        fixture.search.library = { FakeSearch.content($0, songs: SearchModel.libraryLimit) }
        model.setScope(.library)
        #expect(model.scopeAnnouncement == "\(library). \(L10n.searchCountOrMore.text("21"))")
        model.setScope(.appleMusic)
        await fixture.search.answer("la", with: .failure(FakeSearch.Failed()))
        #expect(model.scopeAnnouncement == "\(catalog). \(L10n.searchSuggestionsFailed.text)")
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
