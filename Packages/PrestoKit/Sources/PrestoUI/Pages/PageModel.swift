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
    /// El usuario ha pedido actualizarla y aún no hay respuesta.
    private(set) var isReloading = false
    /// Posición, en la lista, de la canción seleccionada.
    var selectedTrack: Int?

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
    }

    // MARK: Ciclo de vida

    /// La página pasa a ser la visible: se suscribe a la fuente. `paint` mide hasta que haya contenido pintado.
    /// Sin `subscribes` no pide nada: la de Buscar, mientras se busca en la biblioteca.
    func activate(paint interval: Metrics.Interval?, subscribes: Bool = true) {
        paint?.end("abandoned")
        paint = interval
        if state.content == nil, let cached = source.cachedState(for: route), cached.content != nil {
            state = cached
            contentVersion += 1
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
        guard state.content != nil, subscription == nil else { return }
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
        if contentChanged { selectedTrack = relocatedSelection(in: merged.content) }
        state = merged
        if contentChanged { contentVersion += 1 }
    }

    /// Si la lista cambia, la selección sigue a la canción, no a la fila.
    private func relocatedSelection(in content: PageContent?) -> Int? {
        guard let selectedTrack, let old = state.content?.tracks, old.indices.contains(selectedTrack) else { return nil }
        let id = old[selectedTrack].id
        let new = content?.tracks ?? []
        if new.indices.contains(selectedTrack), new[selectedTrack].id == id { return selectedTrack }
        return new.firstIndex { $0.id == id }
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
        case .placeholder: 0
        }
    }

    var tracks: [TrackRow] {
        switch self {
        case .tracks(_, let tracks), .detail(_, let tracks, _): tracks
        // En los resultados de una búsqueda, las canciones van en lista.
        case .shelves(_, let shelves): shelves.first { $0.id == SearchModel.songsShelfID }.map(SearchModel.tracks) ?? []
        case .artist(let header, _): header.highlights?.songs ?? []
        default: []
        }
    }
}
