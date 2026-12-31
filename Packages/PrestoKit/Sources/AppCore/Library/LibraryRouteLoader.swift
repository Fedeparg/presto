import Foundation
import LibrarySync
import Metrics
import PrestoUI
import Store

/// Página que sale de la biblioteca local.
///
/// 1. La primera vez que se le pregunta lee de SQLite lo justo para el primer fotograma (síncrono).
/// 2. El resto, si lo hay, y las lecturas posteriores van fuera del hilo principal.
/// 3. Se vuelve a leer cuando la sincronización avisa de un cambio que le afecta.
///
/// Mientras lo que necesita no esté guardado (primera lectura de la biblioteca, un álbum cuyas
/// pistas no han llegado), hace de intermediario con el cargador de la API.
@MainActor
final class LibraryRouteLoader: RouteLoading {
    private struct Subscriber {
        let continuation: AsyncStream<PageState>.Continuation
        /// Le pasa los estados de la API mientras no haya nada en la biblioteca.
        var forwarding: Task<Void, Never>?
    }

    /// Entre abrir una playlist y volver a comprobarla con Apple pasa al menos esto: ir y venir por el
    /// historial no pide nada.
    private static let playlistFreshness = Duration.seconds(30)

    private let name: String
    private let page: LibraryPage
    private let library: LibraryService
    private let makeFallback: @MainActor () -> any RouteLoading
    private var fallback: (any RouteLoading)?
    private let clock = ContinuousClock()

    /// Lo leído de la biblioteca. `nil` si aún no se puede enseñar desde ahí.
    private var state: PageState?
    /// `false` si `state` solo trae los primeros elementos.
    private var isWhole = false
    /// El usuario ha cambiado algo después de leer `state` y nadie está mirando la página: se lee al pedirla.
    private var isOutdated = false
    private var reading: Task<Void, Never>?
    private var mustReadAgain = false
    private var playlistCheckedAt: ContinuousClock.Instant?
    /// Lo que ha pedido el usuario con ⌘R, mientras Apple contesta.
    private var reloading: Task<Void, Never>?
    /// Por qué no se ha podido la última vez que lo pidió.
    private var reloadError: String?
    private var subscribers: [Int: Subscriber] = [:]
    private var nextSubscriber = 0

    init(name: String, page: LibraryPage, library: LibraryService, fallback: @escaping @MainActor () -> any RouteLoading) {
        self.name = name
        self.page = page
        self.library = library
        makeFallback = fallback
    }

    var isBusy: Bool { isLoading || !subscribers.isEmpty }
    var isLoading: Bool { reading != nil || reloading != nil || fallback?.isLoading == true }

    func cachedState() -> PageState? {
        readFirstIfNeeded()
        return state ?? currentFallback().cachedState()
    }

    func subscribe() -> AsyncStream<PageState> {
        readFirstIfNeeded()
        let id = nextSubscriber
        nextSubscriber += 1
        let (stream, continuation) = AsyncStream<PageState>.makeStream(bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = Subscriber(continuation: continuation)
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.subscribers.removeValue(forKey: id)?.forwarding?.cancel() }
        }
        // El aviso es de la visita en que se pidió: al volver a la página no sigue ahí.
        reloadError = nil
        updateState()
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
        readFirstIfNeeded()
        if state == nil { currentFallback().prefetch() } else { checkPlaylist() }
    }

    /// Lo que hay aquí ya es lo último guardado: recargar es preguntar a Apple si ha cambiado. Si es
    /// así, llega por `libraryChanged`; si no se puede preguntar, el estado lleva el error.
    func reload() {
        readFirstIfNeeded()
        guard state != nil else { return currentFallback().reload() }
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
        reloading?.cancel()
        reloading = nil
        dropFallback()
        subscribers.values.forEach { $0.continuation.finish() }
        subscribers = [:]
    }

    func invalidate() {
        fallback?.invalidate()
        playlistCheckedAt = nil
        reading?.cancel()
        reading = nil
        state = nil
        isWhole = false
        isOutdated = false
        if !subscribers.isEmpty { readAll() }
    }

    func libraryChanged(_ changes: Set<LibraryChange>) {
        guard !page.dependsOn.isDisjoint(with: changes) else { return }
        // Si nadie lo ha pedido todavía o nadie espera, ya se leerá cuando haga falta.
        if state != nil || !subscribers.isEmpty { readAll() }
    }

    /// Si alguien la está mirando, se lee en el acto, en el hilo principal: con unas 3.000 canciones son unos
    /// 10 ms. Las demás esperan a que se pidan: pueden ser dos docenas.
    func libraryEdited(_ changes: Set<LibraryChange>) {
        guard !page.dependsOn.isDisjoint(with: changes), state != nil || !subscribers.isEmpty else { return }
        // Una lectura en marcha puede ser de antes del cambio.
        reading?.cancel()
        reading = nil
        guard !subscribers.isEmpty else { return isOutdated = true }
        readNow()
        if state != nil, !isWhole { readAll() }
    }

    // MARK: Leer la biblioteca

    /// Vuelve a leer lo mismo que ya había, sin salir del hilo principal.
    private func readNow() {
        publish(Self.read(page, from: library.store, limit: isWhole ? nil : page.firstLimit, name: name), isWhole: isWhole || page.firstLimit == nil)
    }

    private func readFirstIfNeeded() {
        if isOutdated { readNow() }
        guard state == nil else { return }
        guard let content = Self.read(page, from: library.store, limit: page.firstLimit, name: name) else { return }
        isWhole = page.firstLimit == nil
        state = newState(content)
        dropFallback()
    }

    /// Lee la página entera en segundo plano y la publica. Los avisos que lleguen mientras tanto se
    /// resuelven con una sola lectura más.
    private func readAll() {
        guard reading == nil else {
            mustReadAgain = true
            return
        }
        reading = Task { [weak self, page, name, store = library.store] in
            while true {
                self?.mustReadAgain = false
                let content = await Self.readInBackground(page, from: store, name: name)
                guard let self, !Task.isCancelled else { return }
                publish(content)
                if !mustReadAgain { break }
            }
            self?.reading = nil
        }
    }

    private func publish(_ content: PageContent?, isWhole whole: Bool = true) {
        isOutdated = false
        guard let content else {
            // Ya no está en la biblioteca, o se ha vaciado al cambiar de cuenta: lo que diga la API.
            state = nil
            for id in Array(subscribers.keys) where subscribers[id]?.forwarding == nil { forwardFallback(to: id) }
            return
        }
        isWhole = whole
        show(newState(content))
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
        dropFallback()
        subscribers.values.forEach { $0.continuation.yield(new) }
    }

    @concurrent
    private static func readInBackground(_ page: LibraryPage, from store: LibraryStore, name: String) async -> PageContent? {
        read(page, from: store, limit: nil, name: name)
    }

    private nonisolated static func read(_ page: LibraryPage, from store: LibraryStore, limit: Int?, name: String) -> PageContent? {
        let interval = Metrics.begin("page.fromLibrary", name)
        let content = try? page.content(from: store, limit: limit)
        interval.end(content == nil ? "miss" : limit == nil ? "whole" : "first")
        return content
    }

    // MARK: Playlist

    /// La barra lateral se comprueba cada cinco minutos; las pistas de la playlist que se abre, ya. Si
    /// hay cambios, llegan por `libraryChanged`. Sin red se queda lo guardado.
    private func checkPlaylist() {
        guard let id = page.playlistID else { return }
        if let playlistCheckedAt, playlistCheckedAt.duration(to: clock.now) < Self.playlistFreshness { return }
        playlistCheckedAt = clock.now
        Task { [weak self, library] in
            do { try await library.refreshPlaylist(id: id) } catch { self?.playlistCheckedAt = nil }
        }
    }

    // MARK: API

    private func currentFallback() -> any RouteLoading {
        if let fallback { return fallback }
        let loader = makeFallback()
        fallback = loader
        return loader
    }

    private func forwardFallback(to id: Int) {
        let states = currentFallback().subscribe()
        subscribers[id]?.forwarding = Task { [weak self] in
            for await incoming in states {
                guard let self, !Task.isCancelled, state == nil else { return }
                subscribers[id]?.continuation.yield(incoming)
            }
        }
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
