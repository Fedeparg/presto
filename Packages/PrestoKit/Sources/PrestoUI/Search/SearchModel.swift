import Foundation
import Metrics
import Observation

/// Dónde se busca, como en Música: en todo el catálogo o solo en lo guardado.
enum SearchScope: String, CaseIterable {
    case appleMusic, library

    static let key = "searchScope"

    var title: L10n { self == .appleMusic ? .searchCatalog : .searchYourLibrary }
    var prompt: L10n { self == .appleMusic ? .searchPrompt : .searchLibraryPrompt }
}

/// El buscador de una ventana: lo escrito, lo que se ofrece en el panel mientras se escribe, los resultados y
/// la selección con el teclado. Escribir no toca la página: hasta que se busca, sigue debajo lo que hubiera.
/// Vive mientras la ventana, así que al volver atrás está todo igual.
@MainActor
@Observable
final class SearchModel {
    enum Mode: Equatable {
        /// Sin texto: las categorías.
        case landing
        /// Escrito y sin buscar: el panel ofrece lo encontrado en la biblioteca o las sugerencias del catálogo.
        case typing
        /// Resultados de un texto; la ruta es la de su página.
        case results(Route)
    }

    /// Algo elegible mientras se escribe.
    enum Item: Hashable {
        case suggestion(SearchSuggestion)
        case librarySong(TrackRow)
        case libraryCard(MediaCard)

        /// Lo que la identifica entre las demás, sin los datos que pueden cambiar.
        var id: String {
            switch self {
            case .suggestion(.term(let search, _)): "term:\(search)"
            case .suggestion(.item(let card)): "item:\(card.id)"
            case .librarySong(let track): "song:\(track.id)"
            case .libraryCard(let card): "card:\(card.id)"
            }
        }
    }

    /// Lo que hay de los resultados del catálogo.
    enum Catalog: Equatable {
        case loading
        case loaded([Shelf])
        case empty
        case failed(String)
    }

    enum Notice: Equatable {
        case nothing(String)
        case failed

        var text: String {
            switch self {
            case .nothing(let text): L10n.searchNoResults.text(text)
            case .failed: L10n.searchSuggestionsFailed.text
            }
        }
    }

    /// Cuántos elementos de cada tipo se piden a la biblioteca.
    static let libraryLimit = 20
    /// Cuántos enseña el panel: de la biblioteca, canciones y de cada otro tipo; del catálogo, textos y resultados.
    static let typingSongs = 4, typingCards = 2, typingTerms = 3, typingItems = 7
    /// Canciones de cada lista de los resultados antes de «Ver todo».
    static let resultSongs = 6

    private(set) var scope: SearchScope
    private(set) var text = ""
    private(set) var mode = Mode.landing
    /// Lo encontrado en la biblioteca de lo que hay escrito.
    private(set) var library = LibrarySearchContent()
    /// Y lo de los resultados, que siguen debajo mientras se escribe otra cosa.
    private(set) var resultsLibrary = LibrarySearchContent()
    /// De qué son los resultados.
    private(set) var resultsText = ""
    /// El panel de debajo del campo está abierto. Sin nada que enseñar todavía, no se ve (`panel`).
    private(set) var isPanelOpen = false
    /// Por qué no hay nada en el panel. Se queda hasta que contesten a lo siguiente: no parpadea con cada letra.
    private(set) var notice: Notice?
    /// Sube con cada respuesta a lo escrito, para decir cuánto hay cuando se deje de escribir.
    private(set) var answers = 0
    private(set) var suggestions: [SearchSuggestion] = []
    /// Se están esperando las sugerencias de lo que hay escrito.
    private(set) var isSuggesting = false
    /// Se está repitiendo la búsqueda (⌘R): lo que se sabía sigue valiendo hasta que contesten.
    private(set) var isRepeating = false
    private(set) var suggestionsFailed = false
    /// Posición en `items` de lo elegido con las flechas mientras se escribe.
    private(set) var selection: Int?
    /// Sube cada vez que hay que poner el cursor en el campo (⌘F).
    private(set) var focusRequest = 0
    /// La última petición de foco que el campo ha atendido.
    @ObservationIgnored var handledFocusRequest = 0
    /// El cursor está en el campo. Lo pone la vista.
    var isFieldFocused = false
    /// Hay algo que Escape puede quitar aquí: una selección o lo escrito.
    var hasSomethingToEscape: Bool { isPanelShown || selection != nil || resultsPage?.selection.isEmpty == false || !text.isEmpty }

    /// La página de los resultados: la del catálogo o, en la biblioteca, la de las canciones
    /// encontradas. También guarda el scroll y la canción seleccionada.
    private(set) var resultsPage: PageModel?
    /// Se ha cambiado de ámbito y VoiceOver aún no ha dicho qué hay en el nuevo.
    private var isScopeUnannounced = false

    @ObservationIgnored let source: (any SearchSource)?
    @ObservationIgnored private let pages: any PageSource
    /// Cómo se navega; lo pone la ventana.
    @ObservationIgnored var open: (Route) -> Void = { _ in }
    /// La página de categorías es del catálogo: la ventana la carga o la suelta según el ámbito.
    @ObservationIgnored var scopeChanged: () -> Void = {}
    @ObservationIgnored private let defaults: UserDefaults

    /// Lo escrito sin espacios sobrantes: es lo que se busca.
    @ObservationIgnored private var term = ""
    /// Cambia con cada búsqueda nueva: una respuesta de una generación anterior se descarta.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private(set) var suggestionTask: Task<Void, Never>?
    /// Cuántas veces había cambiado la biblioteca (`LibraryRevision`) al buscar en ella.
    @ObservationIgnored private var librarySearched: Int?

    /// - Parameter defaults: dónde se recuerda el ámbito. En las preferencias y no en el estado de
    ///   la ventana, que el sistema tira al salir si no se le pide restaurar ventanas.
    init(source: (any SearchSource)?, pages: any PageSource, defaults: UserDefaults = .standard) {
        self.source = source
        self.pages = pages
        self.defaults = defaults
        scope = defaults.string(forKey: SearchScope.key).flatMap(SearchScope.init) ?? .appleMusic
    }

    // MARK: Lo reciente

    var recents: RecentSearches? { source?.recents }

    /// Se abre una página. Cuenta si lleva a algo encontrado: lo de los menús, como «Ir al artista», no es lo que se buscaba.
    func noteOpened(_ route: Route, from page: PageModel) {
        guard let recents, let cards = found(in: page), let card = cards.first(where: { $0.route == route }) else { return }
        if let recent = RecentSearch(card, isLibrary: scope == .library) { recents.add(recent) }
    }

    func notePlayed(_ card: MediaCard, from page: PageModel) {
        guard let recents, let cards = found(in: page), cards.contains(where: { $0.id == card.id }) else { return }
        if let recent = RecentSearch(card, isLibrary: scope == .library) { recents.add(recent) }
    }

    func notePlayed(_ track: TrackRow, in route: Route) {
        guard route == library.songsRoute || route == resultsPage?.route || seeAll.contains(route) else { return }
        recents?.add(RecentSearch(track, isLibrary: scope == .library))
    }

    /// Lo encontrado que enseña esa página: la de Buscar, con sus resultados, o uno de sus «Ver todo». `nil` en cualquier otra.
    private func found(in page: PageModel) -> [MediaCard]? {
        if page.route == .search {
            let offered = items.compactMap(\.card)
            guard resultsPage != nil else { return offered }
            if scope == .library { return offered + libraryGroups.flatMap(\.cards) }
            return if case .loaded(let shelves) = catalog { offered + shelves.flatMap(\.items) } else { offered }
        }
        guard seeAll.contains(page.route) else { return nil }
        return switch page.shown {
        case .grid(_, let cards): cards
        case .shelves(_, let shelves): shelves.flatMap(\.items)
        default: []
        }
    }

    /// Las páginas con todo lo encontrado de cada tipo.
    private var seeAll: [Route] {
        if scope == .library { return [resultsLibrary.songsRoute, resultsLibrary.albumsRoute, resultsLibrary.artistsRoute, resultsLibrary.playlistsRoute].compactMap(\.self) }
        return if case .loaded(let shelves) = catalog { shelves.compactMap(\.seeAll) } else { [] }
    }

    // MARK: Ámbito

    /// Busca lo mismo en el otro sitio. Quien estaba viendo resultados sigue viendo resultados.
    func setScope(_ new: SearchScope) {
        guard new != scope else { return }
        let showedResults = if case .results = mode { true } else { false }
        scope = new
        defaults.set(new.rawValue, forKey: SearchScope.key)
        // Los que hubiera debajo eran del otro sitio.
        closeResults()
        notice = nil
        search()
        if showedResults { showResults() }
        isScopeUnannounced = true
        scopeChanged()
    }

    /// Sin cargar las categorías no hay nada que pedir a la red.
    var isLibraryOnly: Bool { source != nil && scope == .library }

    /// Lo que VoiceOver dice al cambiar de ámbito: cuál es y cuánto hay. `nil` hasta que se sepa.
    var scopeAnnouncement: String? {
        guard isScopeUnannounced else { return nil }
        guard mode != .landing else { return scope.title.text }
        guard let summary = resultSummary else { return nil }
        return "\(scope.title.text). \(summary)"
    }

    func scopeAnnounced() { isScopeUnannounced = false }

    /// Lo que ha contestado el catálogo a la página de resultados que se ve, para decirlo una sola vez. `nil` hasta
    /// que conteste, y también si no hay nada: eso ya se dice aparte.
    struct CatalogAnswer: Equatable {
        let route: Route
        let hasFailed: Bool
    }

    var catalogAnswer: CatalogAnswer? {
        guard scope == .appleMusic, case .results(let route) = mode else { return nil }
        switch catalog {
        case .loaded: return CatalogAnswer(route: route, hasFailed: false)
        case .failed: return CatalogAnswer(route: route, hasFailed: true)
        case .loading, .empty: return nil
        }
    }

    /// Cuánto hay, o qué ha fallado, dicho para VoiceOver. `nil` si aún no se sabe.
    var resultSummary: String? {
        if hasNoResults { return L10n.searchNoResults.text(mode == .typing ? text : resultsText) }
        let count: Int
        var hasMore = false
        switch (scope, mode) {
        case (.library, _):
            let library = mode == .typing ? library : resultsLibrary
            let counts = [library.songs.count, library.albums.count, library.artists.count, library.playlists.count]
            count = counts.reduce(0, +)
            hasMore = counts.contains { $0 >= Self.libraryLimit }
        case (.appleMusic, .results):
            switch catalog {
            case .loaded(let shelves): count = shelves.reduce(0) { $0 + $1.items.count }
            case .failed: return L10n.searchFailed.text
            case .loading, .empty: return nil
            }
        case (.appleMusic, _):
            if isSuggesting { return nil }
            if suggestionsFailed { return L10n.searchSuggestionsFailed.text }
            count = shownSuggestions.count
        }
        return (hasMore ? L10n.searchCountOrMore : .searchCount).text(count.formatted(.number.locale(L10n.locale)))
    }

    // MARK: Escribir

    /// Una pulsación. La biblioteca se busca aquí mismo, para que salga en el mismo fotograma que
    /// la letra; las sugerencias del catálogo llegan cuando lleguen.
    func setText(_ new: String) {
        guard new != text else { return }
        text = new
        let normalized = Self.normalized(new)
        // Un espacio de más no cambia la búsqueda.
        guard normalized != term else { return }
        term = normalized
        isScopeUnannounced = false
        search()
    }

    /// Busca `term` donde toque.
    private func search() {
        generation += 1
        suggestionTask?.cancel()
        suggestionTask = nil
        selection = nil
        suggestionsFailed = false
        guard !term.isEmpty, let source else {
            closeResults()
            mode = .landing
            isPanelOpen = false
            notice = nil
            library = LibrarySearchContent()
            suggestions = []
            isSuggesting = false
            return
        }
        let paint = Metrics.begin("search.paint")
        // Solo si cambian: de ellas cuelga más que el panel.
        if mode != .typing { mode = .typing }
        if !isPanelOpen { isPanelOpen = true }
        switch scope {
        case .library:
            if !suggestions.isEmpty { suggestions = [] }
            isSuggesting = false
            searchLibrary(in: source)
        case .appleMusic:
            if !library.isEmpty { library = LibrarySearchContent() }
            askForSuggestions(from: source)
        }
        AfterCommit.run { paint.end() }
    }

    private func searchLibrary(in source: any SearchSource) {
        librarySearched = pages.libraryRevision?.value
        let query = Metrics.begin("search.query")
        library = source.searchLibrary(term, limitPerKind: Self.libraryLimit)
        query.end()
        notice = library.isEmpty ? .nothing(text) : nil
        answers += 1
    }

    private func askForSuggestions(from source: any SearchSource, isRepeat: Bool = false) {
        // Las anteriores se quedan a la vista hasta que lleguen las nuevas: así no parpadea.
        isSuggesting = true
        isRepeating = isRepeat
        let generation = generation
        suggestionTask = Task { [weak self, term] in
            do {
                let found = try await source.suggestions(for: term, isRepeat: isRepeat)
                self?.receive(.success(found), generation: generation)
            } catch is CancellationError {
            } catch {
                self?.receive(.failure(error), generation: generation)
            }
        }
    }

    private func receive(_ result: Result<[SearchSuggestion], any Error>, generation: Int) {
        guard generation == self.generation, mode == .typing else { return }
        let selected = selectedItem
        switch result {
        case .success(let found):
            suggestions = found
            suggestionsFailed = false
            notice = found.isEmpty ? .nothing(text) : nil
        case .failure:
            suggestions = []
            suggestionsFailed = true
            notice = .failed
        }
        isSuggesting = false
        isRepeating = false
        answers += 1
        // La selección sigue a lo elegido, no a la posición.
        selection = selected.flatMap(position)
    }

    // MARK: Elegir

    /// Lo que enseña el panel: los textos, lo encontrado o, si no hay, por qué.
    struct Panel: Equatable {
        var terms: [Item] = []
        var found: [Item] = []
        var notice: Notice?
    }

    /// Hay algo que enseñar: antes de la primera respuesta, el panel todavía no sale.
    var isPanelShown: Bool { isPanelOpen && (notice != nil || !suggestions.isEmpty || !library.isEmpty) }

    var panel: Panel {
        if let notice { return Panel(notice: notice) }
        let terms = scope == .appleMusic ? shownTerms.map(Item.suggestion) : []
        return Panel(terms: terms, found: Array(items.dropFirst(terms.count)))
    }

    func openPanel() { if mode == .typing, !isPanelOpen { isPanelOpen = true } }

    func closePanel() {
        if isPanelOpen { isPanelOpen = false }
        if selection != nil { selection = nil }
    }

    private var shownTerms: [SearchSuggestion] { Array(suggestions.lazy.filter { if case .term = $0 { true } else { false } }.prefix(Self.typingTerms)) }
    /// Los textos primero, vengan como vengan.
    var shownSuggestions: [SearchSuggestion] {
        shownTerms + suggestions.lazy.filter { if case .item = $0 { true } else { false } }.prefix(Self.typingItems)
    }
    var typingLibrarySongs: [TrackRow] { Array(library.songs.prefix(Self.typingSongs)) }
    /// Las tarjetas de un tipo encontradas en la biblioteca.
    struct CardGroup {
        let id: String
        let kind: L10n
        let cards: [MediaCard]
        /// La página con todas.
        let route: Route?

        func seeAll(ifMoreThan shown: Int) -> Route? { cards.count > shown ? route : nil }
    }

    var libraryGroups: [CardGroup] {
        [
            CardGroup(id: "library.albums", kind: .albums, cards: resultsLibrary.albums, route: resultsLibrary.albumsRoute),
            CardGroup(id: "library.artists", kind: .artists, cards: resultsLibrary.artists, route: resultsLibrary.artistsRoute),
            CardGroup(id: "library.playlists", kind: .playlists, cards: resultsLibrary.playlists, route: resultsLibrary.playlistsRoute),
        ].filter { !$0.cards.isEmpty }
    }

    /// Lo elegible en el panel, en el orden en que lo recorren las flechas.
    var items: [Item] {
        switch scope {
        case .appleMusic: shownSuggestions.map(Item.suggestion)
        case .library: typingLibrarySongs.map(Item.librarySong) + [library.albums, library.artists, library.playlists].flatMap { $0.prefix(Self.typingCards) }.map(Item.libraryCard)
        }
    }

    var selectedItem: Item? {
        let items = items
        return selection.flatMap { items.indices.contains($0) ? items[$0] : nil }
    }

    /// Dónde está ahora algo que ya estaba elegido, aunque hayan cambiado sus datos.
    private func position(of item: Item) -> Int? { items.firstIndex { $0.id == item.id } }

    /// Con el ratón.
    func select(_ item: Item) { selection = position(of: item) }

    /// Flecha arriba o abajo desde el campo. Devuelve `false` si no hay nada que recorrer.
    @discardableResult
    func move(_ step: Int) -> Bool {
        switch mode {
        case .landing:
            return false
        case .typing:
            let count = items.count
            guard count > 0, isPanelOpen || step > 0 else { return false }
            openPanel()
            if let selection {
                // Subir desde el primero devuelve al campo.
                self.selection = selection + step < 0 ? nil : min(selection + step, count - 1)
            } else if step > 0 {
                selection = 0
            }
            return true
        case .results:
            return moveInResults(step)
        }
    }

    /// Flecha arriba o abajo en la lista de canciones de los resultados, que puede tener el teclado con otra cosa ya escrita.
    ///
    /// - Parameter extending: con ⇧: extiende lo elegido.
    @discardableResult
    func moveInResults(_ step: Int, extending: Bool = false) -> Bool {
        let count = songRows.count
        guard count > 0, let resultsPage else { return false }
        resultsPage.moveSelection(to: resultsPage.selection.cursor.map { min(max($0 + step, 0), count - 1) } ?? 0, extending: extending, in: songRows)
        return true
    }

    /// Intro: lo elegido o, sin nada elegido, los resultados de lo escrito.
    func submit() {
        switch mode {
        case .landing: break
        case .typing:
            if let selectedItem { activate(selectedItem) } else { showResults() }
        case .results: playInResults()
        }
    }

    /// Con varias elegidas, la primera que se pueda reproducir.
    func playInResults() {
        guard let resultsPage, let track = TrackKeys.played(resultsPage.selection, in: songRows), track.isPlayable else { return }
        notePlayed(track, in: resultsPage.route)
        pages.play(track, in: resultsPage.route)
    }

    /// ⌘A en los resultados: todas las canciones de su lista. Devuelve `false` si no hay lista.
    @discardableResult
    func selectAllSongs() -> Bool {
        guard let resultsPage, case let count = songRows.count, count > 0 else { return false }
        resultsPage.selectAll(count: count)
        return true
    }

    /// Clic o Intro sobre algo del panel. Se cierra al ir a otro sitio; si suena, sigue ahí, como cualquier lista.
    func activate(_ item: Item) {
        switch item {
        case .suggestion(.term(let search, _)):
            setText(search)
            showResults()
        case .suggestion(.item(let card)), .libraryCard(let card):
            if let recents, let recent = RecentSearch(card, isLibrary: scope == .library) { recents.add(recent) }
            if card.playsOnClick {
                pages.play(card)
            } else if let route = card.route {
                closePanel()
                open(route)
            }
        case .librarySong(let track):
            guard track.isPlayable, let route = library.songsRoute else { return }
            notePlayed(track, in: route)
            pages.play(track, in: route)
        }
    }

    /// Esc: primero cierra el panel; después suelta lo elegido en los resultados y borra el texto. Devuelve `false` si
    /// no había nada.
    @discardableResult
    func escape() -> Bool {
        if isPanelShown {
            closePanel()
        } else if let resultsPage, !resultsPage.selection.isEmpty {
            resultsPage.clearSelection()
        } else if !text.isEmpty {
            setText("")
        } else {
            return false
        }
        return true
    }

    func requestFocus() { focusRequest += 1 }

    /// Otra cuenta, o ninguna: lo escrito y lo encontrado eran de la anterior. Lo que se estuviera pidiendo
    /// se cancela y, si llega, se descarta.
    ///
    /// Se conserva el ámbito: es una preferencia de este Mac, como el tamaño del texto, y no dice nada de
    /// la cuenta. También el cursor, si estaba en el campo.
    func reset() {
        text = ""
        term = ""
        isScopeUnannounced = false
        isRepeating = false
        search()
    }

    // MARK: Resultados

    private func showResults() {
        guard !term.isEmpty, let route = scope == .library ? library.anyRoute : source?.results(for: term) else { return }
        suggestionTask?.cancel()
        suggestionTask = nil
        isSuggesting = false
        closePanel()
        closeResults()
        (resultsLibrary, resultsText) = (library, text)
        let page = PageModel(route: route, source: pages)
        // Lo de la biblioteca ya está en `library`: la página solo guarda el scroll y la selección.
        if scope == .appleMusic { page.activate(paint: nil) }
        resultsPage = page
        mode = .results(route)
    }

    /// ⌘R es para lo buscado, y no para las categorías de debajo.
    var reloadsItself: Bool { isLibraryOnly || source != nil && (isPanelOpen || resultsPage != nil) }

    /// Vuelve a buscar lo que se ve: lo del panel o, cerrado, los resultados. Se queda hasta que llegue lo nuevo.
    func reload() {
        guard mode != .landing, let source else { return }
        // Puede haber cambiado: lo elegido se busca por lo que es, no por su posición.
        let selected = selectedItem
        switch scope {
        case .library:
            let rows = songRows, chosen = resultsPage?.selection
            searchLibrary(in: source)
            selection = selected.flatMap(position)
            guard let resultsPage else { return }
            guard case .results(let route) = mode else {
                // Debajo del panel, los de antes.
                resultsLibrary = source.searchLibrary(Self.normalized(resultsText), limitPerKind: Self.libraryLimit)
                if let chosen { resultsPage.adopt(chosen, from: rows, to: songRows) }
                return
            }
            // Si ya no hay nada, la página se queda y lo dice.
            if let new = library.anyRoute, new != route { showResults() } else { resultsLibrary = library }
            if let chosen { self.resultsPage?.adopt(chosen, from: rows, to: songRows) }
        case .appleMusic where isPanelOpen:
            generation += 1
            suggestionTask?.cancel()
            askForSuggestions(from: source, isRepeat: true)
        case .appleMusic:
            resultsPage?.reload()
        }
    }

    /// Repite la búsqueda en la biblioteca si ha cambiado desde que se hizo. Lo elegido sigue elegido.
    func refreshLibrary() {
        guard scope == .library, mode != .landing, let now = pages.libraryRevision?.value, now != librarySearched else { return }
        reload()
    }

    private func closeResults() {
        guard let resultsPage else { return }
        resultsPage.deactivate()
        self.resultsPage = nil
        resultsLibrary = LibrarySearchContent()
        resultsText = ""
    }

    var catalog: Catalog {
        guard scope == .appleMusic, let state = resultsPage?.state else { return .loading }
        return Self.catalog(for: state)
    }

    static func catalog(for state: PageState) -> Catalog {
        switch state.content {
        case .shelves(_, let shelves): shelves.isEmpty ? .empty : .loaded(shelves)
        case .placeholder: .empty
        case nil: if let message = state.errorMessage, !state.isRefreshing { .failed(message) } else { .loading }
        default: .empty
        }
    }

    /// No hay nada donde se busca, y ya se sabe.
    var hasNoResults: Bool {
        switch (mode, scope) {
        case (.landing, _): false
        case (.typing, .library): library.isEmpty
        case (.typing, .appleMusic): (!isSuggesting || isRepeating) && !suggestionsFailed && suggestions.isEmpty
        case (.results, _): resultsAreEmpty
        }
    }

    /// Lo que se buscó no dio nada, se esté escribiendo otra cosa o no.
    var resultsAreEmpty: Bool { scope == .library ? resultsLibrary.isEmpty : catalog == .empty }

    /// Las canciones de los resultados, que se pintan como lista.
    var songRows: [TrackRow] {
        if scope == .library { return Array(resultsLibrary.songs.prefix(Self.resultSongs)) }
        guard case .loaded(let shelves) = catalog, let songs = shelves.first(where: { $0.id == Self.songsShelfID }) else { return [] }
        return Array(Self.tracks(in: songs).prefix(Self.resultSongs))
    }

    nonisolated static let songsShelfID = "songs"

    nonisolated static func tracks(in shelf: Shelf) -> [TrackRow] {
        shelf.items.compactMap { if case .track(let row) = $0.playable { row } else { nil } }
    }

    /// Sin espacios sobrantes: «  la   perla » y «la perla» son la misma búsqueda.
    static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
