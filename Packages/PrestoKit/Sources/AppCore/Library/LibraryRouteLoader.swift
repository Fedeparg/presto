import Foundation
import LibrarySync
import Metrics
import PrestoUI
import Store

/// Página que sale de la biblioteca local.
///
/// 1. Lo justo para el primer fotograma se lee antes de que se pida, al abrir la app o al pasar el ratón (`warm`). Si
///    nadie lo ha adelantado, se lee al pedirlo, en el hilo principal: la página no sale vacía ni un instante.
/// 2. El resto, si lo hay, y las lecturas posteriores van fuera del hilo principal.
/// 3. Se vuelve a leer cuando la sincronización avisa de un cambio que le afecta.
///
/// Mientras lo que necesita no esté guardado (primera lectura de la biblioteca, un álbum cuyas
/// pistas no han llegado), hace de intermediario con el cargador de la API. Si lo que enseñaba se
/// quita de la biblioteca, con el de lo mismo en el catálogo.
@MainActor
final class LibraryRouteLoader: RouteLoading {
    private struct Subscriber {
        let continuation: AsyncStream<PageState>.Continuation
        /// Le pasa los estados de la API mientras no haya nada en la biblioteca.
        var forwarding: Task<Void, Never>?
    }

    private struct Removed {
        /// Dónde sigue estando. `nil` si no está en el catálogo o no se ha podido traer de él.
        var catalog: Route?
        /// Lo que se enseña entonces.
        let notice: PageState
    }

    private struct Reading: Sendable {
        let content: PageContent
        let catalog: Route?
        let album: PopularityFeed.Album?
    }

    /// Lo que sale de una lectura en segundo plano.
    private struct Outcome: Sendable {
        let reading: Reading?
        /// No está porque se ha quitado de la biblioteca.
        let isGone: Bool
    }

    /// Entre abrir una playlist y volver a comprobarla con Apple pasa al menos esto: ir y venir por el
    /// historial no pide nada.
    private static let playlistFreshness = Duration.seconds(30)

    private let name: String
    private let page: LibraryPage
    private let library: LibraryService
    private let popularity: PopularityFeed?
    /// El cargador de la API para una ruta, o para la de la propia página.
    private let makeFallback: @MainActor (Route?) -> any RouteLoading
    private var fallback: (any RouteLoading)?
    private let clock = ContinuousClock()

    /// Lo leído de la biblioteca. `nil` si aún no se puede enseñar desde ahí.
    private var state: PageState?
    /// `false` si `state` solo trae los primeros elementos.
    private var isWhole = false
    /// Algo ha cambiado después de leer `state` y nadie está mirando la página: se lee otra vez en cuanto haya un
    /// respiro, o al pedirla.
    private var isOutdated = false
    /// Dónde está en el catálogo lo que se leyó.
    private var catalog: Route?
    /// What the dots of an album need, as it was read.
    private var album: PopularityFeed.Album?
    /// Someone is looking at its songs, not only asking for them to play them.
    private var showsSongs = false
    /// Lo que enseñaba la página se ha quitado de la biblioteca.
    private var removed: Removed?
    private var reading: Task<Void, Never>?
    /// La lectura adelantada del primer fotograma.
    private var warming: Task<Void, Never>?
    /// Alguien la va a abrir: después de leerla se comprueba con Apple.
    private var isPrefetching = false
    /// Cambia con cada cambio de la biblioteca: lo que se estuviera adelantando es de antes.
    private var version = 0
    private var refreshing: Task<Void, Never>?
    private var mustReadAgain = false
    private var playlistCheckedAt: ContinuousClock.Instant?
    private var playlistChecks = 0
    /// Lo que ha pedido el usuario con ⌘R, mientras Apple contesta.
    private var reloading: Task<Void, Never>?
    /// Por qué no se ha podido la última vez que lo pidió.
    private var reloadError: String?
    private var subscribers: [Int: Subscriber] = [:]
    private var nextSubscriber = 0

    init(name: String, page: LibraryPage, library: LibraryService, popularity: PopularityFeed? = nil, fallback: @escaping @MainActor (Route?) -> any RouteLoading) {
        self.name = name
        self.page = page
        self.library = library
        self.popularity = popularity
        makeFallback = fallback
    }

    var isBusy: Bool { isLoading || warming != nil || !subscribers.isEmpty }
    var isLoading: Bool { reading != nil || reloading != nil || fallback?.isLoading == true }
    var isAskingApple: Bool { isPrefetching || playlistChecks > 0 || reloading != nil || fallback?.isLoading == true }

    func cachedState() -> PageState? {
        readFirstIfNeeded()
        return state ?? notice ?? currentFallback().cachedState()
    }

    var shownInstead: Route? { state == nil ? removed?.catalog : nil }

    func subscribe() -> AsyncStream<PageState> {
        readFirstIfNeeded()
        let id = nextSubscriber
        nextSubscriber += 1
        let (stream, continuation) = AsyncStream<PageState>.makeStream(bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = Subscriber(continuation: continuation)
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.subscribers.removeValue(forKey: id)?.forwarding?.cancel()
                if self.subscribers.isEmpty { self.showsSongs = false }
            }
        }
        // El aviso es de la visita en que se pidió: al volver a la página no sigue ahí.
        reloadError = nil
        updateState()
        if let album { popularity?.prepare(album) }
        if let state {
            continuation.yield(state)
            if !isWhole { readAll() }
            checkPlaylist()
        } else {
            forwardFallback(to: id)
        }
        return stream
    }

    func prefetch() {
        guard !isPrefetching else { return }
        isPrefetching = true
        Task { [weak self] in
            await self?.warm()
            guard let self else { return }
            isPrefetching = false
            if state != nil { checkPlaylist() } else if notice == nil { currentFallback().prefetch() }
        }
    }

    func warm() async {
        if let warming { return await warming.value }
        guard state == nil || isOutdated else { return }
        // La que ya estaba entera se lee entera.
        let wasWhole = state != nil && isWhole
        let task = Task(priority: .userInitiated) { [page, name, popularity = popularity?.reader, store = library.store, version] in
            let outcome = await Self.readInBackground(page, from: store, popularity, limit: wasWhole ? nil : page.firstLimit, name: name)
            warming = nil
            // Se ha pedido entretanto, o lo leído ya es de antes.
            guard !Task.isCancelled, self.version == version, state == nil || isOutdated else { return }
            if let first = outcome.reading { adopt(first, isWhole: wasWhole || page.firstLimit == nil) } else if isOutdated { publish(outcome) }
        }
        warming = task
        await task.value
        if state == nil, notice == nil { await currentFallback().warm() }
    }

    /// Lo que hay aquí ya es lo último guardado: recargar es preguntar a Apple si ha cambiado. Si es
    /// así, llega por `libraryChanged`; si no se puede preguntar, el estado lleva el error.
    func reload() {
        readFirstIfNeeded()
        guard state != nil else {
            if notice == nil { currentFallback().reload() }
            return
        }
        readAll()
        guard reloading == nil else { return }
        reloadError = nil
        reloading = Task { [weak self, library, id = page.playlistID] in
            var message: String?
            do {
                if let id { try await library.refreshPlaylist(id: id) } else { try await library.sync() }
            } catch is CancellationError {
            } catch {
                message = ErrorText.describe(error)
            }
            guard let self, !Task.isCancelled else { return }
            reloading = nil
            reloadError = message
            if page.playlistID != nil { playlistCheckedAt = message == nil ? clock.now : nil }
            updateState()
        }
        updateState()
    }

    func cancel() {
        reading?.cancel()
        reading = nil
        warming?.cancel()
        warming = nil
        refreshing?.cancel()
        refreshing = nil
        reloading?.cancel()
        reloading = nil
        dropFallback()
        subscribers.values.forEach { $0.continuation.finish() }
        subscribers = [:]
    }

    func invalidate() {
        if removed == nil { fallback?.invalidate() } else { dropFallback() }
        (removed, catalog, album) = (nil, nil, nil)
        playlistCheckedAt = nil
        version += 1
        refreshing?.cancel()
        refreshing = nil
        reading?.cancel()
        reading = nil
        state = nil
        isWhole = false
        isOutdated = false
        if !subscribers.isEmpty { readAll() }
    }

    func libraryChanged(_ changes: Set<LibraryChange>) {
        guard !page.dependsOn.isDisjoint(with: changes) else { return }
        version += 1
        if subscribers.isEmpty { outdate() } else { readAll() }
    }

    /// Lo ha cambiado el usuario. Una lectura en marcha puede ser de antes del cambio: se empieza otra.
    func libraryEdited(_ changes: Set<LibraryChange>) {
        guard !page.dependsOn.isDisjoint(with: changes) else { return }
        version += 1
        guard !subscribers.isEmpty else { return outdate() }
        reading?.cancel()
        reading = nil
        readAll()
    }

    /// El usuario acaba de mover estas canciones: se ven ya en su sitio, sin esperar a que se guarde ni a leerlo. Así, al
    /// soltarlas no vuelven un instante adonde estaban, y mover otra vez enseguida parte de lo que se ve.
    /// - Parameter shown: las que se veían. Si aquí hay otras, no se toca nada: ya se leerá.
    func moveTracks(at places: IndexSet, to destination: Int, of shown: [String]) {
        guard case .detail(let header, var tracks, let more) = state?.content, tracks.map(\.id).starts(with: shown),
              places.allSatisfy(tracks.indices.contains), (0...tracks.count).contains(destination) else { return }
        // Una lectura en marcha es de antes.
        reading?.cancel()
        reading = nil
        tracks.move(fromOffsets: places, toOffset: destination)
        show(newState(.detail(header, tracks: tracks.countingRepeats(), more: more)))
    }

    // MARK: Leer la biblioteca

    /// Nadie la está mirando. Las montadas pueden ser dos docenas y una sincronización avisa muchas veces: se lee cuando
    /// pasa un rato sin cambios, para tenerla en memoria al volver. Si no se había pedido, ya se leerá.
    private func outdate() {
        guard state != nil else { return }
        isOutdated = true
        refreshing?.cancel()
        refreshing = Task(priority: .utility) { [weak self, pause = Self.refreshPause] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            await self?.warm()
        }
    }

    private static let refreshPause = Duration.milliseconds(500)

    /// Lo del primer fotograma, si no está ya en memoria.
    private func readFirstIfNeeded() {
        guard state == nil || isOutdated else { return }
        let first = Self.read(page, from: library.store, popularity?.reader, limit: page.firstLimit, name: name)
        if let first { adopt(first, isWhole: page.firstLimit == nil) } else if isOutdated { publish(Outcome(reading: nil, isGone: (try? page.item?.isGone(from: library.store)) == true)) }
    }

    private func adopt(_ first: Reading, isWhole whole: Bool) {
        isOutdated = false
        isWhole = whole
        (catalog, removed) = (first.catalog, nil)
        adopt(first.album)
        state = newState(first.content)
        dropFallback()
    }

    /// Before the page is shown, so that the dots already known are in its first frame.
    private func adopt(_ new: PopularityFeed.Album?) {
        album = new
        guard let new, let popularity else { return }
        popularity.prepare(new)
        // Its rows were already on screen, brought by the API.
        if showsSongs { popularity.show(new) }
    }

    func songAppeared() {
        showsSongs = true
        if let album { popularity?.show(album) }
    }

    /// Lee la página entera en segundo plano y la publica. Los avisos que lleguen mientras tanto se
    /// resuelven con una sola lectura más.
    private func readAll() {
        guard reading == nil else {
            mustReadAgain = true
            return
        }
        // At once: the reading is not for the main thread, which has a page to draw first.
        reading = Task.immediate(priority: .userInitiated) { [weak self, page, name, popularity = popularity?.reader, store = library.store] in
            while true {
                self?.mustReadAgain = false
                let new = await Self.readInBackground(page, from: store, popularity, name: name)
                guard let self, !Task.isCancelled else { return }
                publish(new)
                if !mustReadAgain { break }
            }
            self?.reading = nil
        }
    }

    private func publish(_ outcome: Outcome) {
        isOutdated = false
        guard let new = outcome.reading else {
            // Se ha vaciado al cambiar de cuenta, falta por leer o ya no está. En este caso, preguntar a Apple
            // por algo recién borrado solo puede traer un error, o lo de antes si aún no se ha enterado.
            if let title = state?.content?.title, outcome.isGone {
                removed = Removed(catalog: catalog, notice: PageState(content: .placeholder(title: title, message: Strings.text("page.removed"), symbol: "minus.circle")))
            }
            (state, album) = (nil, nil)
            for id in Array(subscribers.keys) where subscribers[id]?.forwarding == nil { forwardFallback(to: id) }
            return
        }
        isWhole = true
        catalog = new.catalog
        adopt(new.album)
        show(newState(new.content))
    }

    private func newState(_ content: PageContent) -> PageState {
        PageState(content: content, isRefreshing: !isWhole || reloading != nil, errorMessage: reloading == nil ? reloadError : nil, isPartial: !isWhole)
    }

    /// Ha empezado o ha acabado una recarga: el contenido es el mismo.
    private func updateState() {
        if let content = state?.content { show(newState(content)) }
    }

    private func show(_ new: PageState) {
        guard new != state else { return }
        state = new
        removed = nil
        dropFallback()
        subscribers.values.forEach { $0.continuation.yield(new) }
    }

    @concurrent
    private static func readInBackground(_ page: LibraryPage, from store: LibraryStore, _ popularity: PopularityFeed.Reader?, limit: Int? = nil, name: String) async -> Outcome {
        let reading = read(page, from: store, popularity, limit: limit, name: name)
        return Outcome(reading: reading, isGone: reading == nil && (try? page.item?.isGone(from: store)) == true)
    }

    private nonisolated static func read(_ page: LibraryPage, from store: LibraryStore, _ popularity: PopularityFeed.Reader?, limit: Int?, name: String) -> Reading? {
        let interval = Metrics.begin("page.fromLibrary", name)
        let content = try? page.content(from: store, limit: limit)
        interval.end(content == nil ? "miss" : limit == nil ? "whole" : "first")
        guard let content else { return nil }
        let catalog = try? page.item?.catalogRoute(in: store)
        var album: PopularityFeed.Album?
        if case .album(let id, _) = catalog, case .detail(_, let tracks, _) = content { album = popularity?.read(tracks, of: id, in: store) }
        return Reading(content: content, catalog: catalog, album: album)
    }

    // MARK: Playlist

    /// La barra lateral se comprueba cada cinco minutos; las pistas de la playlist que se abre, ya. Si
    /// hay cambios, llegan por `libraryChanged`. Sin red se queda lo guardado.
    private func checkPlaylist() {
        guard let id = page.playlistID else { return }
        if let playlistCheckedAt, playlistCheckedAt.duration(to: clock.now) < Self.playlistFreshness { return }
        playlistCheckedAt = clock.now
        playlistChecks += 1
        Task { [weak self, library] in
            do { try await library.refreshPlaylist(id: id) } catch { self?.playlistCheckedAt = nil }
            self?.playlistChecks -= 1
        }
    }

    // MARK: API

    /// Que ya no está en la biblioteca, si no hay nada mejor que enseñar.
    private var notice: PageState? { removed?.catalog == nil ? removed?.notice : nil }

    private func currentFallback() -> any RouteLoading {
        if let fallback { return fallback }
        let loader = makeFallback(removed?.catalog)
        fallback = loader
        return loader
    }

    private func forwardFallback(to id: Int) {
        if let notice {
            subscribers[id]?.continuation.yield(notice)
            return
        }
        let states = currentFallback().subscribe()
        subscribers[id]?.forwarding = Task { [weak self] in
            for await incoming in states {
                guard let self, !Task.isCancelled, state == nil else { return }
                if removed != nil, incoming.content == nil, incoming.errorMessage != nil { return giveUpOnCatalog() }
                subscribers[id]?.continuation.yield(incoming)
            }
        }
    }

    /// Lo que se ha quitado de la biblioteca tampoco se puede enseñar desde el catálogo.
    private func giveUpOnCatalog() {
        removed?.catalog = nil
        dropFallback()
        for id in Array(subscribers.keys) { forwardFallback(to: id) }
    }

    private func dropFallback() {
        for id in Array(subscribers.keys) {
            subscribers[id]?.forwarding?.cancel()
            subscribers[id]?.forwarding = nil
        }
        fallback?.cancel()
        fallback = nil
    }
}
