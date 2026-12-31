import CoreGraphics
import Metrics
import Observation

/// Una página abierta: su estado, la suscripción a la fuente de datos y lo que hay
/// que recordar para volver a ella tal como estaba.
@MainActor
@Observable
final class PageModel {
    let route: Route
    private(set) var state: PageState
    /// Cambia cada vez que cambia el contenido; más barato de comparar que el contenido.
    private(set) var contentVersion = 0
    /// Es una playlist del usuario y se puede cambiar el orden de sus canciones. Se mira al cambiar la lista y no al
    /// pintarla.
    private(set) var canReorderTracks = false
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
    /// Cómo se le dice a VoiceOver cuántas hay elegidas. Las pruebas que no lo miran lo callan.
    @ObservationIgnored var say: (String) -> Void = { Announcer.post($0) }

    /// Posiciones de scroll. No se observan: solo se leen al volver a crear la vista.
    @ObservationIgnored var scrollOffset: CGFloat = 0
    @ObservationIgnored var shelfOffsets: [String: CGFloat] = [:]

    @ObservationIgnored private let source: any PageSource
    @ObservationIgnored private var subscription: Task<Void, Never>?
    @ObservationIgnored private var paint: Metrics.Interval?
    /// De dónde ha salido el contenido, para distinguirlo en las medidas.
    @ObservationIgnored private var origin: PaintOrigin

    enum PaintOrigin: String {
        /// La página seguía en memoria (volver atrás).
        case retained
        /// La fuente la tenía en caché.
        case cache
        /// No había nada: se ha pintado un esqueleto y se ha esperado a los datos.
        case waited
    }

    init(route: Route, source: any PageSource) {
        self.route = route
        self.source = source
        let cached = source.cachedState(for: route)
        state = cached ?? PageState(isRefreshing: true)
        origin = cached?.content == nil ? .waited : .cache
        checkReordering()
    }

    /// También si se enciende o se apaga la edición con la página delante.
    func checkReordering() {
        guard case .playlist(_, library: true) = route, state.content != nil else { return }
        let can = source.canEditLibrary && source.canReorderTracks(in: route)
        if can != canReorderTracks { canReorderTracks = can }
    }

    // MARK: Ciclo de vida

    /// La página pasa a ser la visible: se suscribe a la fuente. `paint` mide hasta que haya contenido pintado.
    /// Sin `subscribes` no pide nada: la de Buscar, mientras se busca en la biblioteca.
    func activate(paint interval: Metrics.Interval?, subscribes: Bool = true) {
        paint?.end("abandoned")
        paint = interval
        if state.content == nil, let cached = source.cachedState(for: route), cached.content != nil {
            recover(in: cached)
            state = cached
            contentVersion += 1
            checkReordering()
            origin = .cache
        }
        if subscribes { subscribe() }
    }

    func deactivate() {
        subscription?.cancel()
        subscription = nil
        isReloading = false
        paint?.end("abandoned")
        paint = nil
        if state.content != nil { origin = .retained }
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
        guard let content = state.content, subscription == nil else { return }
        // Las posiciones no dicen nada sin su lista.
        if released == nil, !selection.isEmpty { released = (selection, content.tracks.map(\.id)) }
        state = PageState(isRefreshing: true)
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
        // Si la lista cambia, la selección sigue a las canciones, no a las filas.
        if released != nil { recover(in: merged) } else if contentChanged, !selection.isEmpty { adopt(selection, from: state.content?.tracks ?? [], to: merged.content?.tracks ?? []) }
        state = merged
        if contentChanged {
            contentVersion += 1
            checkReordering()
        }
    }

    // MARK: Selección

    /// La fila que manda cuando hace falta una sola: la última tocada si sigue elegida y, si no, la
    /// primera de las elegidas.
    var selectedTrack: Int? { selection.focused }

    /// Un clic en una fila: solo, con ⌘ o con ⇧.
    func click(_ row: Int, _ kind: TrackClick = .plain) {
        change {
            switch kind {
            case .plain: $0.select(row)
            case .toggle: $0.toggle(row)
            case .extend: $0.extend(to: row)
            }
        }
    }

    /// Una flecha: la selección pasa a esa fila o, con ⇧, se extiende hasta ella. Sin nada elegido no hay
    /// qué extender: ⇧↑ elige la última y no la lista entera.
    func moveSelection(to row: Int, extending: Bool) { click(row, extending && !selection.isEmpty ? .extend : .plain) }

    /// ⌘A. La página no siempre sabe cuántas filas tiene su lista: lo dice quien la pinta.
    func selectAll(count: Int) { change { $0.selectAll(count: count) } }

    /// Escape.
    func clearSelection() { change { $0.clear() } }

    /// La selección que había sobre `old`, puesta sobre `new`: la lista ha cambiado o es otra página
    /// con las mismas canciones. No se anuncia: no la ha cambiado el usuario.
    func adopt(_ selection: TrackSelection, from old: [TrackRow], to new: [TrackRow]) {
        let relocated = selection.relocated(from: old.map(\.id), to: new.map(\.id))
        if relocated != self.selection { self.selection = relocated }
    }

    /// Al volver a una página soltada, lo elegido entonces, puesto sobre la lista de ahora. Mientras siga
    /// llegando se vuelve a buscar: las primeras filas pueden venir antes que las elegidas.
    private func recover(in new: PageState) {
        guard let released, let content = new.content else { return }
        let relocated = released.selection.relocated(from: released.tracks, to: content.tracks.map(\.id))
        if relocated != selection { selection = relocated }
        if !new.isRefreshing { self.released = nil }
    }

    /// Cambia la selección por un gesto del usuario. Si queda igual no avisa a nadie: el segundo clic
    /// de un doble clic no repinta las filas.
    private func change(_ edit: (inout TrackSelection) -> Void) {
        var new = selection
        edit(&new)
        guard new != selection else { return }
        released = nil
        let old = selection.count
        selection = new
        if let text = SelectionSpeech.announcement(from: old, to: new.count) { say(text) }
    }

    // MARK: Medidas

    func contentAppeared() {
        AfterCommit.run { [self] in
            paint?.end(origin.rawValue)
            paint = nil
            PaintMonitor.shared.painted(.content)
        }
    }

    /// Un error también es una página terminada, aunque no cuenta como contenido pintado.
    func errorAppeared() {
        paint?.end("failed")
        paint = nil
        AfterCommit.run { PaintMonitor.shared.painted(.content) }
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
    var elementCount: Int {
        switch self {
        case .shelves(_, let shelves): shelves.reduce(0) { $0 + $1.items.count }
        case .grid(_, let cards): cards.count
        case .tracks(_, let tracks): tracks.count
        case .detail(_, let tracks, let more): tracks.count + more.reduce(0) { $0 + $1.items.count }
        case .artist(let header, let shelves): shelves.reduce(header.highlights?.songs.count ?? 0) { $0 + $1.items.count }
        case .libraryArtist(let artist): artist.albums.reduce(0) { $0 + 1 + $1.tracks.count }
        case .placeholder: 0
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
