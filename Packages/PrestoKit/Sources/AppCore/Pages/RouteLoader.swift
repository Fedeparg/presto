import Foundation
import LibrarySync
import Metrics
import PrestoUI
import Store

/// Lo que `LivePageSource` necesita de un cargador, sin saber qué receta lleva dentro.
@MainActor
protocol RouteLoading: AnyObject {
    func cachedState() -> PageState?
    func subscribe() -> AsyncStream<PageState>
    func prefetch()
    /// Vuelve a pedirlo aunque lo que hay sea reciente. Se sigue viendo hasta que llegue lo nuevo.
    func reload()
    /// Tiene a alguien escuchando o una carga en marcha: no se puede soltar.
    var isBusy: Bool { get }
    /// Hay una carga de red en marcha.
    var isLoading: Bool { get }
    /// Tiene alguna petición a Apple en marcha. Leer la biblioteca local no cuenta.
    var isAskingApple: Bool { get }
    func cancel()
    /// Lo que hay es de otra cuenta: lo olvida y, si alguien está mirando, lo vuelve a pedir.
    func invalidate()
    /// Ha cambiado algo en la biblioteca local.
    func libraryChanged(_ changes: Set<LibraryChange>)
    /// Lo ha cambiado el usuario: tiene que verse ya, sin esperar a una lectura en segundo plano.
    func libraryEdited(_ changes: Set<LibraryChange>)
}

extension RouteLoading {
    var isAskingApple: Bool { isLoading }
    func libraryEdited(_ changes: Set<LibraryChange>) { libraryChanged(changes) }
}

/// Estado de una página y su ciclo «pintar lo guardado, revalidar con la red».
///
/// 1. La primera vez que se le pregunta, monta la página desde la caché en disco (síncrono).
/// 2. Si lo guardado es más viejo que `freshness` (o no hay nada), pide a la red en segundo plano.
/// 3. Quien esté suscrito recibe cada estado nuevo.
@MainActor
final class RouteLoader<Recipe: PageRecipe<PageContent>>: RouteLoading {
    private let name: String
    private let recipe: Recipe
    private let access: APIAccess
    private let cache: ResponseCache
    private let clock = ContinuousClock()

    private var state: PageState?
    private var didReadCache = false
    private var freshUntil: ContinuousClock.Instant?
    private var task: Task<Void, Never>?
    private var subscribers: [Int: AsyncStream<PageState>.Continuation] = [:]
    private var nextSubscriber = 0

    init(name: String, recipe: Recipe, access: APIAccess, cache: ResponseCache) {
        self.name = name
        self.recipe = recipe
        self.access = access
        self.cache = cache
    }

    var isBusy: Bool { isLoading || !subscribers.isEmpty }
    var isLoading: Bool { task != nil }

    func cachedState() -> PageState? {
        readCacheIfNeeded()
        return state
    }

    func subscribe() -> AsyncStream<PageState> {
        readCacheIfNeeded()
        let id = nextSubscriber
        nextSubscriber += 1
        let (stream, continuation) = AsyncStream<PageState>.makeStream(bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.subscribers[id] = nil }
        }
        let needsRefresh = isStale
        if let state {
            // Al reintentar tras un fallo, el aviso de error desaparece mientras se vuelve a pedir.
            continuation.yield(PageState(content: state.content, isRefreshing: needsRefresh || task != nil, errorMessage: needsRefresh ? nil : state.errorMessage, errorFix: needsRefresh ? nil : state.errorFix))
        }
        if needsRefresh { refresh() }
        return stream
    }

    func prefetch() {
        readCacheIfNeeded()
        if isStale { refresh() }
    }

    func reload() {
        readCacheIfNeeded()
        freshUntil = nil
        if let state { publish(PageState(content: state.content, isRefreshing: true)) }
        refresh()
    }

    func cancel() {
        task?.cancel()
        task = nil
        subscribers.values.forEach { $0.finish() }
        subscribers = [:]
    }

    func invalidate() {
        task?.cancel()
        task = nil
        state = nil
        freshUntil = nil
        if !subscribers.isEmpty { refresh() }
    }

    /// Lo que sale de la API no depende de la biblioteca local.
    func libraryChanged(_ changes: Set<LibraryChange>) {}

    // MARK: Caché

    private var isStale: Bool {
        guard state?.content != nil, let freshUntil else { return true }
        return clock.now >= freshUntil
    }

    private func readCacheIfNeeded() {
        guard !didReadCache, state?.content == nil, let context = access.context else { return }
        didReadCache = true
        let interval = Metrics.begin("page.fromCache", name)
        guard let hit = RecipeRunner.cached(recipe, context: context, cache: cache) else {
            interval.end("miss")
            return
        }
        interval.end(hit.isComplete ? "hit" : "partial")
        // A medias no es la página: quien la quiera entera (la cola) tiene que esperar a la red.
        state = PageState(content: hit.output, isRefreshing: !hit.isComplete)
        let remaining = recipe.freshness - .seconds(hit.age)
        if hit.isComplete, remaining > .zero { freshUntil = clock.now + remaining }
    }

    // MARK: Red

    private func refresh() {
        guard task == nil else { return }
        task = Task { [weak self] in await self?.load() }
    }

    private func load() async {
        let interval = Metrics.begin("page.fromNetwork", name)
        // Si ya hay algo pintado, las páginas parciales no lo sustituyen: se cambia de una vez al final.
        let hadContent = state?.content != nil
        do {
            let ready = try await access.ready()
            let content = try await RecipeRunner.load(recipe, client: ready.client, context: ready.context, cache: cache) { @MainActor [weak self] partial in
                guard !hadContent, !Task.isCancelled else { return }
                self?.publish(PageState(content: partial, isRefreshing: true))
            }
            guard let content else { throw RecipeError.notFound }
            guard !Task.isCancelled else { return }
            freshUntil = clock.now + recipe.freshness
            publish(PageState(content: content))
            interval.end("ok")
        } catch is CancellationError {
            interval.end("cancelled")
            return
        } catch {
            interval.end("error")
            // Ya hay otra carga en su lugar, o es de otra cuenta.
            guard !Task.isCancelled else { return }
            publish(PageState(content: state?.content, failure: error))
        }
        task = nil
    }

    private func publish(_ new: PageState) {
        state = new
        subscribers.values.forEach { $0.yield(new) }
    }
}
