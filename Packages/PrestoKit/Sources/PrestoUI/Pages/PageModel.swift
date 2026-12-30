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
    /// Posición, en la lista, de la canción seleccionada.
    var selectedTrack: Int?
    /// Sube cada vez que la página se vuelve a visitar desde el principio con su vista ya creada:
    /// los scrolls vuelven arriba al verlo cambiar.
    private(set) var restartCount = 0

    /// Posiciones de scroll. No se observan: solo se leen al volver a crear la vista.
    @ObservationIgnored var scrollOffset: CGFloat = 0
    @ObservationIgnored var shelfOffsets: [String: CGFloat] = [:]
    /// Ancho visible de la página, para avanzar las filas de pantalla en pantalla.
    @ObservationIgnored var viewportWidth: CGFloat = 1000

    @ObservationIgnored private let source: any PageSource
    @ObservationIgnored private var subscription: Task<Void, Never>?
    @ObservationIgnored private var paint: Metrics.Interval?
    /// De dónde ha salido el contenido, para distinguirlo en las medidas.
    @ObservationIgnored private var origin: PaintOrigin
    /// La vista del contenido está creada, se vea o no.
    @ObservationIgnored private(set) var isContentMounted = false

    enum PaintOrigin: String {
        /// La vista seguía creada, oculta: solo ha habido que enseñarla.
        case live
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
    func activate(paint interval: Metrics.Interval?) {
        paint?.end("abandoned")
        paint = interval
        if state.content == nil, let cached = source.cachedState(for: route), cached.content != nil {
            state = cached
            contentVersion += 1
            origin = .cache
        }
        // La vista ya existe: no va a «aparecer», así que la medida acaba con el próximo pintado.
        if isContentMounted, state.content != nil {
            AfterCommit.run { [self] in
                paint?.end(PaintOrigin.live.rawValue)
                paint = nil
                PaintMonitor.shared.painted(.content)
            }
        }
        subscribe()
    }

    /// Nueva visita a una sección cuya vista sigue creada: como recién abierta.
    func restart() {
        scrollOffset = 0
        shelfOffsets = [:]
        selectedTrack = nil
        restartCount += 1
    }

    func deactivate() {
        subscription?.cancel()
        subscription = nil
        paint?.end("abandoned")
        paint = nil
        if state.content != nil { origin = .retained }
    }

    func retry() {
        state.errorMessage = nil
        subscribe()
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

    func contentDisappeared() { isContentMounted = false }

    func contentAppeared() {
        isContentMounted = true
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
    /// - Mientras la fuente sigue cargando, una lista más corta que la visible se ignora:
    ///   al volver a una página completa, la recarga empieza otra vez por los primeros elementos.
    func merged(with incoming: PageState) -> PageState {
        guard let content else { return incoming }
        guard let newContent = incoming.content,
              !(incoming.isRefreshing && newContent.elementCount < content.elementCount)
        else {
            return PageState(content: content, isRefreshing: incoming.isRefreshing, errorMessage: incoming.errorMessage)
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
        case .placeholder: 0
        }
    }

    var tracks: [TrackRow] {
        switch self {
        case .tracks(_, let tracks), .detail(_, let tracks, _): tracks
        default: []
        }
    }
}

extension PageModel: Identifiable {}
