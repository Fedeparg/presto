import CoreGraphics
import Foundation
import Metrics
import Observation

/// Una página abierta: su estado, la suscripción a la fuente de datos y lo que hay
/// que recordar para volver a ella tal como estaba.
@MainActor
@Observable
final class PageModel {
    let route: Route
    private(set) var state: PageState
    /// Lo que se pinta: el contenido de `state`, con su lista en el orden y con el filtro que haya pedido el
    /// usuario. Sin pedir nada es el mismo. De aquí salen también lo que se elige, lo que suena y a qué fila se va.
    private(set) var shown: PageContent?
    /// Las reproducciones de sus canciones, si se saben.
    var songPlays: PlayCounts? { source.plays }
    /// Cambia cada vez que cambia lo que se pinta; más barato de comparar que el contenido.
    private(set) var contentVersion = 0
    /// Es una playlist del usuario y se puede cambiar el orden de sus canciones. Se mira al cambiar la lista y no al
    /// pintarla.
    private var isReorderable = false
    /// Ordenada o filtrada, no: el sitio en el que se suelta algo no sería el suyo en la playlist.
    var canReorderTracks: Bool { isReorderable && request.isPlain }
    /// El orden y lo escrito en el campo de la página.
    private(set) var request = ListRequest()
    let abilities: ListAbilities
    /// Con qué se hizo lo que se pinta, que mientras se ordena no es lo último que se ha pedido, y si faltaba parte.
    @ObservationIgnored private var shownAs = (request: ListRequest(), isPartial: false)
    /// What is seen is only the beginning of the list, straight from the library.
    @ObservationIgnored private var showsFirstRows = false
    /// Cómo se ve la lista, si no es como viene.
    var arrangement: ListArrangement? {
        shownAs.request.isPlain ? nil : ListArrangement(request: shownAs.request, natural: abilities.natural, isWhole: !shownAs.isPartial, facts: index?.facts ?? SongFacts())
    }
    /// Cuántas veces se ha vuelto a colocar la lista porque lo ha pedido el usuario: entonces la página enseña lo
    /// elegido o, si no hay nada, el principio.
    private(set) var arrangements = 0
    /// El cursor está en ese campo.
    var isFilterFocused = false
    /// El usuario ha pedido actualizarla y aún no hay respuesta.
    private(set) var isReloading = false
    /// Las filas elegidas de la lista de canciones. Se cambia con los gestos de más abajo.
    private(set) var selection = TrackSelection() {
        didSet { if hasSelection == selection.isEmpty { hasSelection.toggle() } }
    }
    /// Hay alguna elegida. Aparte para que la página lo mire sin rehacerse en cada clic.
    private(set) var hasSelection = false
    /// Lo elegido al soltar el contenido, con la lista de entonces: al volver puede haber cambiado.
    @ObservationIgnored private var released: (selection: TrackSelection, tracks: [TrackRow.ID])?
    /// ⌘A was pressed with part of the list still to come.
    @ObservationIgnored private var choosesAll = false
    /// Cómo se le dice a VoiceOver qué página ha llegado y qué se elige en ella. Las pruebas que no lo miran lo callan.
    @ObservationIgnored var say: (String) -> Void = { Announcer.postPage($0) }

    /// Posiciones de scroll. No se observan: solo se leen al volver a crear la vista.
    @ObservationIgnored var scrollOffset: CGFloat = 0
    @ObservationIgnored var shelfOffsets: [String: CGFloat] = [:]
    /// Goes up when it has to be seen from the beginning again without being built again.
    private(set) var rewinds = 0

    @ObservationIgnored private let source: any PageSource
    @ObservationIgnored let memory: ListSortMemory
    @ObservationIgnored private let lists: ListShelf
    /// La lista de `state`, con lo que ya se ha calculado para ordenarla.
    @ObservationIgnored private var index: ListIndex?
    /// Ordenando o filtrando fuera del hilo principal. Mientras tanto se ve lo de antes.
    @ObservationIgnored private(set) var listing: Task<Void, Never>?
    /// Ya se ve, y se espera por si lo que no llega con las canciones (`SongFacts`) la cambia.
    @ObservationIgnored private(set) var refining: Task<Void, Never>?
    @ObservationIgnored private var subscription: Task<Void, Never>?
    @ObservationIgnored private var paint: Metrics.Interval?
    /// Qué hacer cuando lo que enseña ya esté en la pantalla. Se olvida al hacerlo.
    @ObservationIgnored var whenPainted: (() -> Void)?
    /// No es la primera del historial: se puede volver. No cambia mientras exista.
    @ObservationIgnored var hasPageBehind = false
    /// De dónde ha salido el contenido, para distinguirlo en las medidas.
    @ObservationIgnored private var origin: PaintOrigin
    /// Ya estaba en el historial: se llega con «Atrás» o «Adelante».
    @ObservationIgnored private var isReturn = false

    enum PaintOrigin: String {
        /// La página seguía en memoria (volver atrás).
        case retained
        /// La fuente la tenía en caché.
        case cache
        /// No había nada: se ha pintado un esqueleto y se ha esperado a los datos.
        case waited
    }

    /// - Parameter defaults: dónde se recuerda el orden de las secciones. `nil`: en ningún sitio.
    init(route: Route, source: any PageSource, defaults: UserDefaults? = .standard, lists: ListShelf = ListShelf()) {
        self.route = route
        self.lists = lists
        self.source = source
        memory = ListSortMemory(defaults: defaults)
        abilities = ListAbilities(route)
        let cached = source.cachedState(for: route)
        state = cached ?? PageState(isRefreshing: true)
        origin = cached?.content == nil ? .waited : .cache
        request.sort = memory.sort(for: abilities)
        relist()
        if shown == nil, state.content != nil { wait = .brief }
        checkReordering()
    }

    /// También si se enciende o se apaga la edición con la página delante.
    func checkReordering() {
        guard case .playlist(_, library: true) = route, state.content != nil else { return }
        let can = source.canEditLibrary && source.canReorderTracks(in: route)
        if can != isReorderable { isReorderable = can }
    }

    // MARK: Ciclo de vida

    /// La página pasa a ser la visible: se suscribe a la fuente. `paint` mide hasta que haya contenido pintado.
    /// Sin `subscribes` no pide nada: la de Buscar, mientras se busca en la biblioteca.
    func activate(paint interval: Metrics.Interval?, isReturn: Bool = false, subscribes: Bool = true) {
        paint?.end("abandoned", label: paintLabel("abandoned"))
        (paint, self.isReturn) = (interval, isReturn)
        if state.content == nil, let cached = source.cachedState(for: route), cached.content != nil {
            state = cached
            relist()
            checkReordering()
            origin = .cache
        } else if subscribes, state.content != nil, let cached = source.cachedState(for: route), cached.content != nil {
            // It may have changed while the page was not seen: its first frame is already the new one.
            apply(cached)
        }
        if subscribes { subscribe() }
    }

    func deactivate() {
        subscription?.cancel()
        subscription = nil
        isReloading = false
        paint?.end("abandoned", label: paintLabel("abandoned"))
        paint = nil
        if state.content != nil { origin = .retained }
    }

    /// Whether all there is to forget is where it was scrolled to: shelves and grids. A list of songs has what was
    /// chosen in it, and a header what was unfolded.
    var canStartOver: Bool {
        guard route.canBeHeld, state.errorMessage == nil, !request.isFiltering else { return false }
        return switch shown {
        case .shelves, .grid: true
        default: false
        }
    }

    /// Leaves it as if it had just been opened. `false` if it has to be built again for that.
    func startOver() -> Bool {
        guard canStartOver else { return false }
        scrollOffset = 0
        shelfOffsets = [:]
        rewinds += 1
        return true
    }

    /// Vuelve a pedirla, por reciente que sea lo que hay. Lo que se ve sigue ahí hasta que llegue lo nuevo.
    func reload() {
        (state.errorMessage, state.errorFix) = (nil, nil)
        isReloading = true
        subscribe()
        source.reload(route)
    }

    /// Suelta el contenido de una página lejana del historial para no gastar memoria.
    func releaseContent() {
        guard state.content != nil, subscription == nil else { return }
        // Las posiciones no dicen nada sin su lista.
        if released == nil, !selection.isEmpty, let shown { released = (selection, shown.tracks.map(\.id)) }
        state = PageState(isRefreshing: true)
        relist()
        origin = .waited
    }

    private func subscribe() {
        subscription?.cancel()
        let states = source.states(for: route)
        subscription = Task { [weak self] in
            for await incoming in states {
                guard !Task.isCancelled else { return }
                self?.apply(incoming)
            }
        }
    }

    func apply(_ incoming: PageState) {
        if !incoming.isRefreshing { isReloading = false }
        let merged = state.merged(with: incoming)
        guard merged != state else { return }
        let contentChanged = merged.content != state.content
        state = merged
        // Or it was all there is, and it is all here already.
        if !contentChanged, listing == nil { (shownAs.isPartial, showsFirstRows) = (state.isPartial, showsFirstRows && state.isPartial) }
        // O se esperaba a que llegara entera.
        if contentChanged || (shown == nil && listing == nil) { relist() } else if released != nil, let shown { recover(in: shown) }
        if contentChanged { checkReordering() }
    }

    // MARK: Ordenar y filtrar

    /// Pulsar la cabecera de una columna, o un criterio del menú.
    func press(_ field: ListSort.Field) { sort(by: abilities.sort(afterPressing: field, from: request.sort)) }

    /// `nil`: el orden de la página.
    func sort(by sort: ListSort?) {
        let sort = abilities.normalized(sort)
        guard sort != request.sort else { return }
        request.sort = sort
        memory.remember(sort, for: abilities)
        relist(isNewRequest: true)
    }

    func filter(_ text: String) {
        guard text != request.filter else { return }
        let old = request
        request.filter = text
        // Un espacio al final no cambia nada.
        if old.isFiltering || request.isFiltering { relist(isNewRequest: true) }
    }

    /// Vuelve a hacer lo que se pinta. Lo que cabe de sobra en un fotograma, en el acto; una lista larga, fuera
    /// del hilo principal, y hasta que llega se sigue viendo la de antes. Sin ninguna antes, el esqueleto: no se
    /// enseña en un orden que no es el pedido, ni las cien primeras por el título puestas por el artista, que
    /// saltarían al llegar las demás.
    private func relist(isNewRequest: Bool = false) {
        listing?.cancel()
        listing = nil
        refining?.cancel()
        refining = nil
        guard let content = state.content else {
            index = nil
            return show(nil)
        }
        guard !request.isPlain else { return show(content, isNewRequest: isNewRequest) }
        if shown == nil || showsFirstRows, request.sort != nil, state.isPartial, state.errorMessage == nil { return showFirstRows(isNewRequest: isNewRequest) }
        var index = (index?.content == content ? index : lists.index(of: content, for: route)) ?? ListIndex(content, natural: abilities.natural)
        let facts = request.sort?.field.facts.map { source.songFacts($0, of: content.tracks) }, orders = source.savedOrder(of: route)
        if !request.isFiltering, let known = lists.list(of: content, by: request.sort, for: route) {
            self.index = index
            show(known, isNewRequest: isNewRequest)
            if let facts { refine(index, with: facts) }
            return
        }
        if let facts {
            listing = Task { [request, orders] in
                var known: SongFacts?
                for await facts in facts {
                    known = facts
                    break
                }
                let (list, index) = await Self.list(index.with(known ?? index.facts), request, orders)
                guard !Task.isCancelled else { return }
                keep(list, index)
                listing = nil
                show(list, isNewRequest: isNewRequest)
                refine(index, with: facts)
            }
            return
        }
        if content.elementCount <= ListIndex.inlineLimit {
            let result = index.list(request)
            keep(result, index)
            return show(result, isNewRequest: isNewRequest)
        }
        if shown == nil { showFirstRows() }
        // At once: it is not the main thread that does it, and it would only wait for it to finish drawing.
        listing = Task.immediate { [request, index, orders] in
            let (list, index) = await Self.list(index, request, orders)
            guard !Task.isCancelled else { return }
            keep(list, index)
            listing = nil
            show(list, isNewRequest: isNewRequest)
        }
    }

    /// Until the whole list is in the order it was left in, its beginning, which the library has ready.
    private func showFirstRows(isNewRequest: Bool = false) {
        guard let sort = request.sort, !request.isFiltering, let first = source.firstRows(of: route, by: sort) else { return }
        show(first, isNewRequest: isNewRequest)
        showsFirstRows = true
        shownAs.isPartial = true
    }

    private func refine(_ index: ListIndex, with facts: AsyncStream<SongFacts>) {
        refining = Task { [request, orders = source.savedOrder(of: route)] in
            for await facts in facts where facts != self.index?.facts {
                let (list, index) = await Self.list(index.with(facts), request, orders)
                guard !Task.isCancelled else { return }
                keep(list, index)
                show(list)
            }
        }
    }

    private func keep(_ list: PageContent, _ index: ListIndex) {
        self.index = index
        if abilities.memory != nil, !request.isFiltering, !state.isPartial, let sort = request.sort { lists.keep(list, by: sort, index: index, for: route) }
    }

    @concurrent
    private static func list(_ index: ListIndex, _ request: ListRequest, _ orders: SavedOrderStore?) async -> (PageContent, ListIndex) {
        let interval = Metrics.begin("page.list", "\(index.content.elementCount)")
        defer { interval.end() }
        var index = index
        if let orders, let sort = request.sort, !request.isFiltering { return (await index.list(by: sort, savedIn: orders), index) }
        let list = index.list(request)
        return (list, index)
    }

    /// Si la lista cambia, la selección sigue a las canciones, no a las filas.
    private func show(_ new: PageContent?, isNewRequest: Bool = false) {
        shownAs = (request, state.isPartial)
        showsFirstRows = false
        // Another order keeps what was chosen; looking for something in the list, only what is found.
        defer { if !state.isPartial || (isNewRequest && request.isFiltering) || new == nil { choosesAll = false } }
        guard new != shown else { return }
        if released != nil {
            if let new { recover(in: new) }
        } else if choosesAll, !request.isFiltering, let new {
            selection.selectAll(count: new.tracks.count)
        } else if !selection.isEmpty, let new {
            adopt(selection, from: shown?.tracks ?? [], to: new.tracks)
        }
        shown = new
        if new != nil { contentVersion += 1 }
        guard isNewRequest else { return }
        arrangements += 1
        // El teclado sigue en el campo: sin esto no se sabría si hay algo debajo.
        if request.isFiltering, let new { say(L10n.findResults.text(new.foundCount.formatted(.number.locale(L10n.locale)))) }
    }

    // MARK: Selección

    /// La fila que manda cuando hace falta una sola: la última tocada si sigue elegida y, si no, la
    /// primera de las elegidas.
    var selectedTrack: Int? { selection.focused }

    /// Los gestos sobre una fila, también los que dejan lo elegido como estaba: con cada uno, la lista recupera el
    /// teclado, que puede estar en el campo de buscar.
    private(set) var touches = 0

    /// Un clic en una fila: solo, con ⌘ o con ⇧.
    func click(_ row: Int, _ kind: TrackClick = .plain) { click(row, kind, naming: nil) }

    private func click(_ row: Int, _ kind: TrackClick, naming track: TrackRow?) {
        touches += 1
        change(naming: track) {
            switch kind {
            case .plain: $0.select(row)
            case .toggle: $0.toggle(row)
            case .extend: $0.extend(to: row)
            }
        }
    }

    /// Una flecha: la selección pasa a esa fila o, con ⇧, se extiende hasta ella. Sin nada elegido no hay
    /// qué extender: ⇧↑ elige la última y no la lista entera.
    ///
    /// El cursor de VoiceOver no va detrás, que el teclado lo tiene la lista entera: se dice adónde se ha llegado.
    ///
    /// - Parameter tracks: la lista, si no es la que enseña la página.
    func moveSelection(to row: Int, extending: Bool, in tracks: [TrackRow]? = nil) {
        let tracks = tracks ?? shown?.tracks ?? []
        click(row, extending && !selection.isEmpty ? .extend : .plain, naming: tracks.indices.contains(row) ? tracks[row] : nil)
    }

    /// ⌘A. La página no siempre sabe cuántas filas tiene su lista: lo dice quien la pinta.
    ///
    /// With only part of the list here, what comes next is chosen too: ⌘A is for the whole of it.
    func selectAll(count: Int) {
        change { $0.selectAll(count: count) }
        choosesAll = shownAs.isPartial && count == shown?.tracks.count
    }

    /// Escape.
    func clearSelection() { change { $0.clear() } }

    /// ⇧⌘A. `false` if nothing was chosen.
    func deselectAll() -> Bool {
        guard !selection.isEmpty else { return false }
        clearSelection()
        return true
    }

    /// La selección que había sobre `old`, puesta sobre `new`: la lista ha cambiado o es otra página
    /// con las mismas canciones. No se anuncia: no la ha cambiado el usuario.
    func adopt(_ selection: TrackSelection, from old: [TrackRow], to new: [TrackRow]) {
        let relocated = selection.relocated(from: old.map(\.id), to: new.map(\.id))
        if relocated != self.selection { self.selection = relocated }
    }

    /// Al volver a una página soltada, lo elegido entonces, puesto sobre la lista de ahora. Mientras siga
    /// llegando se vuelve a buscar: las primeras filas pueden venir antes que las elegidas.
    private func recover(in content: PageContent) {
        guard let released else { return }
        let relocated = released.selection.relocated(from: released.tracks, to: content.tracks.map(\.id))
        if relocated != selection { selection = relocated }
        if !state.isRefreshing { self.released = nil }
    }

    /// Cambia la selección por un gesto del usuario. Si queda igual no avisa a nadie: el segundo clic
    /// de un doble clic no repinta las filas.
    private func change(naming track: TrackRow? = nil, _ edit: (inout TrackSelection) -> Void) {
        var new = selection
        edit(&new)
        choosesAll = false
        guard new != selection else { return }
        released = nil
        let old = selection.count
        selection = new
        let said = [track.map(TrackSpeech.label), SelectionSpeech.announcement(from: old, to: new.count)].compactMap(\.self)
        if !said.isEmpty { say(said.joined(separator: ". ")) }
    }

    // MARK: Medidas

    /// Lo que se veía ya no está, y con ello lo que tenía el cursor de VoiceOver: se dice dónde se está. Buscar no
    /// lo necesita, que lleva el teclado a su campo.
    /// - Parameter isHeld: su vista seguía montada y solo se ha enseñado.
    func contentAppeared(isHeld: Bool = false) {
        if route != .search, let title = shown?.title, !title.isEmpty { say(title) }
        AfterCommit.run { [self] in
            paint?.end(origin.rawValue, label: paintLabel(isHeld ? "held" : "built"))
            paint = nil
            PaintMonitor.shared.painted(.content)
            finishPainting()
        }
    }

    /// Un error también es una página terminada, aunque no cuenta como contenido pintado.
    func errorAppeared() {
        say([L10n.loadFailed.text, state.errorMessage].compactMap(\.self).joined(separator: ". "))
        paint?.end("failed", label: paintLabel("failed"))
        paint = nil
        AfterCommit.run { [self] in
            PaintMonitor.shared.painted(.content)
            finishPainting()
        }
    }

    /// What the system log says about it: "album new, built, cache". "held" means its view was still mounted.
    func paintLabel(_ view: String) -> String { "\(route.kindName) \(isReturn ? "return" : "new"), \(view), \(origin.rawValue)\(Self.isRead ? ", read by accessibility" : "")" }

    /// SwiftUI then keeps the whole VoiceOver tree, and opening a page takes more than twice as long. Only logged.
    static var isRead = false

    private func finishPainting() {
        whenPainted?()
        whenPainted = nil
    }

    /// What there is to do while nothing can be shown yet.
    enum Wait {
        /// Its list is on this Mac and is being put in order: it takes a moment, and a placeholder would only flash and delay it.
        case brief
        case placeholder
        /// Seen for long enough to notice it go: it fades. Before that, fading it would only cover a page that is already finished.
        case long
    }

    private(set) var wait = Wait.placeholder
    private static let briefWait = Duration.milliseconds(150), longWait = Duration.milliseconds(400)

    /// Called while nothing is shown, and again when the kind of wait changes.
    func keepWaiting() async {
        let next: Wait, time: Duration
        switch wait {
        case .brief: (next, time) = (.placeholder, Self.briefWait)
        case .placeholder: (next, time) = (.long, Self.longWait)
        case .long: return
        }
        try? await Task.sleep(for: time)
        if !Task.isCancelled, shown == nil { wait = next }
    }

    func skeletonAppeared() {
        AfterCommit.run { PaintMonitor.shared.painted(.skeleton) }
    }
}

extension PageState {
    /// Estado que hay que pintar cuando llega `incoming` y ya se está pintando `self`.
    ///
    /// - Un estado sin contenido no borra lo que ya se ve.
    /// - Una lista a medio llegar y más corta que la visible se ignora: al volver a una página
    ///   completa, la carga empieza otra vez por los primeros elementos. Si está entera y es más
    ///   corta, es que se ha quitado algo, aunque se esté recargando.
    func merged(with incoming: PageState) -> PageState {
        guard let content else { return incoming }
        guard let newContent = incoming.content,
              !(incoming.isPartial && newContent.elementCount < content.elementCount)
        else {
            return PageState(content: content, isRefreshing: incoming.isRefreshing, errorMessage: incoming.errorMessage, errorFix: incoming.errorFix, isPartial: isPartial)
        }
        return incoming
    }
}

extension PageContent {
    /// Lo que queda de la lista al buscar en ella; las estanterías de debajo no cuentan.
    var foundCount: Int { if case .detail(_, let tracks, _) = self { tracks.count } else { elementCount } }

    var elementCount: Int {
        switch self {
        case .shelves(_, let shelves): shelves.reduce(0) { $0 + $1.items.count }
        case .grid(_, let cards): cards.count
        case .tracks(_, let tracks): tracks.count
        case .detail(_, let tracks, let more): tracks.count + more.reduce(0) { $0 + $1.items.count }
        case .artist(let header, let shelves): shelves.reduce(header.highlights?.songs.count ?? 0) { $0 + $1.items.count }
        case .libraryArtist(let artist): artist.albums.reduce(0) { $0 + 1 + $1.tracks.count }
        case .concert, .placeholder: 0
        }
    }

    var tracks: [TrackRow] {
        switch self {
        case .tracks(_, let tracks), .detail(_, let tracks, _): tracks
        // En los resultados de una búsqueda, las canciones van en lista.
        case .shelves(_, let shelves): shelves.first { $0.id == SearchModel.songsShelfID }.map(SearchModel.tracks) ?? []
        case .artist(let header, _): header.highlights?.songs ?? []
        case .libraryArtist(let artist): artist.tracks
        default: []
        }
    }
}
