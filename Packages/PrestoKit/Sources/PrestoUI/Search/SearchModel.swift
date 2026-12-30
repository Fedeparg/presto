import Metrics
import Observation

/// El buscador de una ventana: lo escrito, lo que se ofrece mientras se escribe, los resultados y
/// la selección con el teclado. Vive mientras la ventana, así que al volver atrás está todo igual.
@MainActor
@Observable
final class SearchModel {
    enum Mode: Equatable {
        /// Sin texto: las categorías.
        case landing
        /// Escribiendo: biblioteca y sugerencias.
        case typing
        /// Resultados de un texto; la ruta es la de los del catálogo.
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

    /// Canción de los resultados que se ha elegido con el teclado, para llevarla a la vista.
    struct SongSelection: Equatable {
        var isLibrary: Bool
        var index: Int
    }

    /// Cuántos elementos de cada tipo se piden a la biblioteca.
    static let libraryLimit = 20
    /// Cuántos se enseñan mientras se escribe.
    static let typingSongs = 5, typingCards = 3, typingSuggestions = 8
    /// Canciones de cada lista de los resultados antes de «Ver todo».
    static let resultSongs = 6

    private(set) var text = ""
    private(set) var mode = Mode.landing
    private(set) var library = LibrarySearchContent()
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
    var hasSomethingToEscape: Bool { selection != nil || songSelection != nil || !text.isEmpty }

    /// Resultados del catálogo. También guarda el scroll y la canción seleccionada.
    private(set) var catalogPage: PageModel?
    /// Las canciones de la biblioteca que hay en los resultados: su ruta y su selección.
    private(set) var libraryPage: PageModel?

    @ObservationIgnored let source: (any SearchSource)?
    @ObservationIgnored private let pages: any PageSource
    /// Cómo se navega; lo pone la ventana.
    @ObservationIgnored var open: (Route) -> Void = { _ in }

    /// Lo escrito sin espacios sobrantes: es lo que se busca.
    @ObservationIgnored private var term = ""
    /// Cambia con cada búsqueda nueva: una respuesta de una generación anterior se descarta.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private(set) var suggestionTask: Task<Void, Never>?

    init(source: (any SearchSource)?, pages: any PageSource) {
        self.source = source
        self.pages = pages
    }

    // MARK: Escribir

    /// Una pulsación. La biblioteca se busca aquí mismo, para que salga en el mismo fotograma que
    /// la letra; las sugerencias llegan cuando lleguen.
    func setText(_ new: String) {
        guard new != text else { return }
        text = new
        let normalized = Self.normalized(new)
        // Un espacio de más no cambia la búsqueda.
        guard normalized != term else { return }
        term = normalized
        generation += 1
        suggestionTask?.cancel()
        suggestionTask = nil
        closeResults()
        selection = nil
        suggestionsFailed = false
        guard !term.isEmpty, let source else {
            mode = .landing
            library = LibrarySearchContent()
            suggestions = []
            isSuggesting = false
            return
        }
        let paint = Metrics.begin("search.paint")
        let query = Metrics.begin("search.query")
        library = source.searchLibrary(term, limitPerKind: Self.libraryLimit)
        query.end()
        mode = .typing
        askForSuggestions(from: source)
        AfterCommit.run { paint.end() }
    }

    private func askForSuggestions(from source: any SearchSource, isRepeat: Bool = false) {
        // Las anteriores se quedan a la vista hasta que lleguen las nuevas: así no parpadea.
        isSuggesting = true
        isRepeating = isRepeat
        let generation = generation
        suggestionTask = Task { [weak self, term] in
            do {
                let found = try await source.suggestions(for: term)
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
        case .failure:
            suggestions = []
            suggestionsFailed = true
        }
        isSuggesting = false
        isRepeating = false
        // La selección sigue a lo elegido, no a la posición.
        selection = selected.flatMap(position)
    }

    // MARK: Elegir

    var shownSuggestions: [SearchSuggestion] { Array(suggestions.prefix(Self.typingSuggestions)) }
    var typingLibrarySongs: [TrackRow] { Array(library.songs.prefix(Self.typingSongs)) }
    /// Un grupo de tarjetas de la biblioteca, con el nombre de su tipo.
    struct CardGroup {
        let kind: L10n
        let cards: [MediaCard]
    }

    var typingLibraryCards: [CardGroup] {
        let groups: [(L10n, [MediaCard])] = [(.albums, library.albums), (.artists, library.artists), (.playlists, library.playlists)]
        return groups.compactMap { kind, cards in cards.isEmpty ? nil : CardGroup(kind: kind, cards: Array(cards.prefix(Self.typingCards))) }
    }

    /// Lo elegible mientras se escribe, en el orden en que recorren las flechas: las sugerencias y
    /// después la biblioteca.
    var items: [Item] {
        shownSuggestions.map(Item.suggestion) + typingLibrarySongs.map(Item.librarySong) + typingLibraryCards.flatMap(\.cards).map(Item.libraryCard)
    }

    var selectedItem: Item? {
        let items = items
        return selection.flatMap { items.indices.contains($0) ? items[$0] : nil }
    }

    /// Dónde está ahora algo que ya estaba elegido, aunque hayan cambiado sus datos.
    private func position(of item: Item) -> Int? { items.firstIndex { $0.id == item.id } }

    /// Flecha arriba o abajo. Devuelve `false` si no hay nada que recorrer.
    @discardableResult
    func move(_ step: Int) -> Bool {
        switch mode {
        case .landing:
            return false
        case .typing:
            let count = items.count
            guard count > 0 else { return false }
            if let selection {
                // Subir desde el primero devuelve al campo.
                self.selection = selection + step < 0 ? nil : min(selection + step, count - 1)
            } else if step > 0 {
                selection = 0
            }
            return true
        case .results:
            let count = librarySongRows.count + catalogSongRows.count
            guard count > 0 else { return false }
            let current = songSelection.map { $0.isLibrary ? $0.index : librarySongRows.count + $0.index }
            let next = current.map { min(max($0 + step, 0), count - 1) } ?? 0
            select(next < librarySongRows.count ? SongSelection(isLibrary: true, index: next) : SongSelection(isLibrary: false, index: next - librarySongRows.count))
            return true
        }
    }

    /// Intro: lo elegido o, sin nada elegido, los resultados de lo escrito.
    func submit() {
        switch mode {
        case .landing: break
        case .typing:
            if let selectedItem { activate(selectedItem) } else { showResults() }
        case .results:
            guard let songSelection else { return }
            let rows = songSelection.isLibrary ? librarySongRows : catalogSongRows
            let route = songSelection.isLibrary ? libraryPage?.route : catalogPage?.route
            guard let route, rows.indices.contains(songSelection.index), rows[songSelection.index].isPlayable else { return }
            pages.play(rows[songSelection.index], in: route)
        }
    }

    /// Clic o Intro sobre algo de la lista que se ve mientras se escribe.
    func activate(_ item: Item) {
        switch item {
        case .suggestion(.term(let search, _)):
            setText(search)
            showResults()
        case .suggestion(.item(let card)), .libraryCard(let card):
            if card.playsOnClick {
                pages.play(card)
            } else if let route = card.route {
                open(route)
            }
        case .librarySong(let track):
            if track.isPlayable, let route = library.songsRoute { pages.play(track, in: route) }
        }
    }

    /// Esc: primero suelta la selección; después borra el texto. Devuelve `false` si no había nada.
    @discardableResult
    func escape() -> Bool {
        if selection != nil {
            selection = nil
        } else if songSelection != nil {
            select(nil)
        } else if !text.isEmpty {
            setText("")
        } else {
            return false
        }
        return true
    }

    func requestFocus() { focusRequest += 1 }

    // MARK: Resultados

    private func showResults() {
        guard !term.isEmpty, let route = source?.results(for: term) else { return }
        suggestionTask?.cancel()
        suggestionTask = nil
        isSuggesting = false
        selection = nil
        let page = PageModel(route: route, source: pages)
        page.activate(paint: nil)
        catalogPage?.deactivate()
        catalogPage = page
        libraryPage = library.songsRoute.map { PageModel(route: $0, source: pages) }
        mode = .results(route)
    }

    /// Vuelve a buscar lo escrito, en la biblioteca y en Apple. Lo que se ve se queda hasta que
    /// llegue lo nuevo.
    func reload() {
        guard mode != .landing, let source else { return }
        // La biblioteca puede haber cambiado: lo elegido se busca por lo que es, no por su posición.
        let selected = selectedItem
        let selectedSong = libraryPage?.selectedTrack.flatMap { librarySongRows.indices.contains($0) ? librarySongRows[$0].id : nil }
        library = source.searchLibrary(term, limitPerKind: Self.libraryLimit)
        if mode == .typing {
            selection = selected.flatMap(position)
            generation += 1
            suggestionTask?.cancel()
            askForSuggestions(from: source, isRepeat: true)
        } else {
            defer { libraryPage?.selectedTrack = selectedSong.flatMap { id in librarySongRows.firstIndex { $0.id == id } } }
            if libraryPage?.route != library.songsRoute { libraryPage = library.songsRoute.map { PageModel(route: $0, source: pages) } }
            catalogPage?.reload()
        }
    }

    private func closeResults() {
        catalogPage?.deactivate()
        catalogPage = nil
        libraryPage = nil
    }

    var catalog: Catalog {
        guard let state = catalogPage?.state else { return .loading }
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

    /// Ni la biblioteca ni el catálogo tienen nada, y ya se sabe.
    var hasNoResults: Bool {
        guard library.isEmpty else { return false }
        return switch mode {
        case .landing: false
        case .typing: (!isSuggesting || isRepeating) && !suggestionsFailed && suggestions.isEmpty
        case .results: catalog == .empty
        }
    }

    var librarySongRows: [TrackRow] { Array(library.songs.prefix(Self.resultSongs)) }

    /// La fila de canciones de los resultados se pinta como lista.
    var catalogSongRows: [TrackRow] {
        guard case .loaded(let shelves) = catalog, let songs = shelves.first(where: { $0.id == Self.songsShelfID }) else { return [] }
        return Array(Self.tracks(in: songs).prefix(Self.resultSongs))
    }

    nonisolated static let songsShelfID = "songs"

    nonisolated static func tracks(in shelf: Shelf) -> [TrackRow] {
        shelf.items.compactMap { if case .track(let row) = $0.playable { row } else { nil } }
    }

    var songSelection: SongSelection? {
        if let index = libraryPage?.selectedTrack { return SongSelection(isLibrary: true, index: index) }
        return catalogPage?.selectedTrack.map { SongSelection(isLibrary: false, index: $0) }
    }

    /// Solo hay una canción seleccionada entre las dos listas.
    func select(_ selection: SongSelection?) {
        libraryPage?.selectedTrack = selection.flatMap { $0.isLibrary ? $0.index : nil }
        catalogPage?.selectedTrack = selection.flatMap { $0.isLibrary ? nil : $0.index }
    }

    /// Sin espacios sobrantes: «  la   perla » y «la perla» son la misma búsqueda.
    static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
