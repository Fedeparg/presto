import Foundation
import LibrarySync
import Metrics
import MusicAPI
import PrestoUI
import Store

/// Lo que `LivePageSource` necesita de un cargador, sin saber qué receta lleva dentro.
@MainActor
protocol RouteLoading: AnyObject {
    func cachedState() -> PageState?
    func subscribe() -> AsyncStream<PageState>
    func prefetch()
    /// Trae a memoria lo guardado en el disco, sin esperarlo en el hilo principal. No pide nada a la red.
    func warm() async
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
    /// Lo que pide su receta ya no es lo mismo: se queda con lo que siga valiendo y pide el resto.
    func recipeChanged()
    /// La página del catálogo que está enseñando en lugar de la suya, que se ha quitado de la biblioteca.
    var shownInstead: Route? { get }
    /// Ha cambiado algo en la biblioteca local.
    func libraryChanged(_ changes: Set<LibraryChange>)
    /// La sincronización ha terminado y ya se ha avisado de todos sus cambios.
    func librarySettled()
    /// Lo ha cambiado el usuario: no espera a que acabe lo que ya se estuviera leyendo.
    func libraryEdited(_ changes: Set<LibraryChange>)
    /// Se ha añadido o quitado un videoclip desde Presto, o Apple ha contestado a eso.
    func videosEdited()
}

extension RouteLoading {
    var shownInstead: Route? { nil }
    func librarySettled() {}
    func videosEdited() {}
    func recipeChanged() {}
    var isAskingApple: Bool { isLoading }
    func libraryEdited(_ changes: Set<LibraryChange>) { libraryChanged(changes) }
}

/// Estado de una página y su ciclo «pintar lo guardado, revalidar con la red».
///
/// 1. La página se monta desde la caché en disco antes de que se pida (`warm`). Si nadie la ha adelantado, al pedirla
///    (síncrono): no sale vacía ni un instante.
/// 2. Si lo guardado es más viejo que `freshness` (o no hay nada), pide a la red en segundo plano.
/// 3. Quien esté suscrito recibe cada estado nuevo.
@MainActor
final class RouteLoader<Recipe: PageRecipe<PageContent>>: RouteLoading {
    private let name: String
    private let recipe: Recipe
    private let access: APIAccess
    private let cache: ResponseCache
    /// En las páginas que Apple hace con lo que hay en la biblioteca, dónde ver qué se ha quitado de ella.
    private let library: LibraryStore?
    /// Cómo se enseña lo que ha contestado Apple.
    private let present: (PageContent) -> PageContent
    /// En las páginas donde salen los videoclips de la biblioteca, lo que Presto ha hecho con ellos.
    private let videos: Videos?
    private let clock = ContinuousClock()
    /// La hora, para lo que solo se emite un rato.
    private let now: () -> Date

    /// Lo que ha contestado Apple. Lo que se enseña es `shown`.
    private var state: PageState?
    /// Lo último que se ha enseñado.
    private var latest: PageContent?
    /// De eso, lo que se ha visto en la biblioteca, y lo que estaba y ya no está.
    private var saved: Set<MediaCard.ID> = []
    private var removed: Set<MediaCard.ID> = []
    private var didReadCache = false
    private var warming: Task<Void, Never>?
    /// Alguien la va a abrir: después de leer la caché se pide a la red, si hace falta.
    private var isPrefetching = false
    private var freshUntil: ContinuousClock.Instant?
    /// La sincronización ha visto cambios después de pedirse lo que hay.
    private var isOutdated = false
    /// Se ha pedido otra vez mientras contestaba, y ha cambiado algo desde entonces: puede ser la respuesta de antes.
    private var mustRepeat = false
    private var task: Task<Void, Never>?
    /// La carga en marcha ya ha traído la página: solo falta lo que se añade después.
    private var isSettled = false
    private let subscribers = Broadcast<PageState>()

    init(
        name: String, recipe: Recipe, access: APIAccess, cache: ResponseCache, library: LibraryStore? = nil, videos: Videos? = nil, now: @escaping () -> Date = Date.init,
        present: @escaping (PageContent) -> PageContent = { $0 }
    ) {
        self.videos = videos
        self.now = now
        self.name = name
        self.present = present
        self.library = library
        self.recipe = recipe
        self.access = access
        self.cache = cache
    }

    var isBusy: Bool { isLoading || warming != nil || !subscribers.isIdle }
    var isLoading: Bool { task != nil }
    var isAskingApple: Bool { isLoading || isPrefetching }

    func cachedState() -> PageState? {
        readCacheIfNeeded()
        return shown
    }

    func subscribe() -> AsyncStream<PageState> {
        readCacheIfNeeded()
        let needsRefresh = isStale
        var first = shown
        first?.isRefreshing = needsRefresh || task != nil
        // Al reintentar tras un fallo, el aviso de error desaparece mientras se vuelve a pedir.
        if needsRefresh {
            first?.errorMessage = nil
            first?.errorFix = nil
        }
        let stream = subscribers.stream(startingWith: first)
        if needsRefresh { refresh() }
        return stream
    }

    func prefetch() {
        guard !isPrefetching else { return }
        isPrefetching = true
        Task { [weak self] in
            await self?.warm()
            guard let self, isPrefetching else { return }
            isPrefetching = false
            if isStale { refresh() }
        }
    }

    func warm() async {
        if let warming { return await warming.value }
        guard mustReadCache, let context = access.context else { return }
        let task = Task(priority: .userInitiated) { [recipe, cache, name] in
            let saved = await Self.readInBackground(recipe, context: context, cache: cache, name: name)
            warming = nil
            // Se ha pedido entretanto, o la cuenta es otra.
            guard !Task.isCancelled, mustReadCache, access.context == context else { return }
            adopt(saved)
        }
        warming = task
        await task.value
    }

    func reload() {
        readCacheIfNeeded()
        freshUntil = nil
        // Lo que se pide otra vez es la página: esperar a lo que solo se añade la dejaría como está.
        if isLoading, isSettled { stop() }
        if isLoading, isOutdated { mustRepeat = true }
        if let state { publish(PageState(content: state.content, isRefreshing: true, isPartial: state.isPartial)) }
        refresh()
    }

    func cancel() {
        stop()
        subscribers.finish()
    }

    private func stop() {
        warming?.cancel()
        warming = nil
        isPrefetching = false
        task?.cancel()
        task = nil
    }

    func invalidate() {
        stop()
        state = nil
        (saved, removed) = ([], [])
        freshUntil = nil
        isOutdated = false
        if !subscribers.isIdle { refresh() }
    }

    /// Lo que hay montado puede llevar una parte de antes. Se vuelve a montar con lo guardado, donde lo de antes ya
    /// no entra; la carga en marcha, que también era para antes, se deja.
    func recipeChanged() {
        stop()
        freshUntil = nil
        let hit = access.context.flatMap { RecipeRunner.cached(recipe, context: $0, cache: cache) }
        // Sin nada guardado, lo que se ve menos lo que ha cambiado: Inicio no se queda en blanco. Y si aún no se veía
        // nada, no hay qué enseñar, pero la carga que se ha dejado a medias hay que volver a empezarla.
        if let content = hit?.output ?? state?.content?.withoutConcerts {
            publish(PageState(content: content, isRefreshing: !subscribers.isIdle, isPartial: hit.map { !$0.isSettled } ?? false))
        } else if state != nil {
            publish(PageState(isRefreshing: !subscribers.isIdle))
        }
        if !subscribers.isIdle { refresh() }
    }

    // MARK: Biblioteca

    /// Con casi todo lo que sale de la API no tiene nada que ver. Una lectura inicial avisa docenas de veces:
    /// a Apple se le pregunta una sola, al acabar.
    func libraryChanged(_ changes: Set<LibraryChange>) {
        if notice(changes) { isOutdated = true }
    }

    func librarySettled() {
        if isOutdated, !subscribers.isIdle { refresh() }
    }

    /// Apple aún no lo sabe: preguntarle ahora traería lo de antes. Se le pregunta al volver a la página.
    func libraryEdited(_ changes: Set<LibraryChange>) { _ = notice(changes) }

    /// Lo que se ha quitado deja de verse, y lo que hay ya no vale para la próxima visita.
    private func notice(_ changes: Set<LibraryChange>) -> Bool {
        guard library != nil, state?.content != nil, !changes.isDisjoint(with: [.albums, .songs, .artists, .playlists, .pins]) else { return false }
        freshUntil = nil
        let before = latest
        findRemoved()
        if let shown, shown.content != before { subscribers.send(shown) }
        return true
    }

    /// Algo de la página que no esté en la biblioteca puede ser reciente y no haberse leído todavía. Solo
    /// cuenta lo que se ha visto en ella: eso no se vuelve a enseñar aunque Apple tarde en enterarse.
    private func findRemoved() {
        guard let library, case .grid(_, let cards) = state?.content, (try? library.isComplete(Set(LibraryKind.allCases))) == true else { return }
        for card in cards {
            guard let isSaved = try? library.contains(card) else { continue }
            if isSaved {
                saved.insert(card.id)
                removed.remove(card.id)
            } else if saved.contains(card.id) {
                removed.insert(card.id)
            }
        }
    }

    private var shown: PageState? {
        guard var state, var content = state.content else { return state }
        if !removed.isEmpty, case .grid(let title, let cards) = content { content = .grid(title: title, cards.filter { !removed.contains($0.id) }) }
        content = present(DisplayMapper.upcoming(DisplayMapper.onAir(content, at: now()), at: now()))
        // Con la página a medias, lo añadido puede estar en lo que falta.
        if let videos, let edits = videos.edits(), case .grid(let title, let cards) = content {
            content = .grid(title: title, edits.applied(to: cards, isWhole: videos.areAll && !state.isPartial))
        }
        latest = content
        state.content = content
        return state
    }

    func videosEdited() {
        guard videos != nil, state?.content != nil else { return }
        // Lo que hay es de antes: al volver a la página se pregunta otra vez.
        freshUntil = nil
        if let shown { subscribers.send(shown) }
    }

    // MARK: Caché

    private var isStale: Bool {
        guard state?.content != nil, let freshUntil else { return true }
        return clock.now >= freshUntil
    }

    private var mustReadCache: Bool { !didReadCache && state?.content == nil }

    private func readCacheIfNeeded() {
        guard mustReadCache, let context = access.context else { return }
        adopt(Self.read(recipe, context: context, cache: cache, name: name))
    }

    private struct Saved: Sendable {
        var hit: RecipeRunner.CacheHit<PageContent>?
        /// Lo de una versión anterior.
        var former: RecipeRunner.CacheHit<PageContent>?
    }

    @concurrent
    private static func readInBackground(_ recipe: Recipe, context: APIContext, cache: ResponseCache, name: String) async -> Saved {
        read(recipe, context: context, cache: cache, name: name)
    }

    private nonisolated static func read(_ recipe: Recipe, context: APIContext, cache: ResponseCache, name: String) -> Saved {
        let interval = Metrics.begin("page.fromCache", name)
        if let hit = RecipeRunner.cached(recipe, context: context, cache: cache) {
            interval.end(hit.isComplete ? "hit" : "partial")
            return Saved(hit: hit)
        }
        let former = recipe.former.flatMap { RecipeRunner.cached($0, context: context, cache: cache) }
        interval.end(former == nil ? "miss" : "former")
        return Saved(former: former)
    }

    private func adopt(_ saved: Saved) {
        didReadCache = true
        guard let hit = saved.hit else {
            // Lo de una versión anterior se enseña, pero siempre se vuelve a pedir.
            if let former = saved.former { state = PageState(content: former.output, isPartial: !former.isComplete) }
            findRemoved()
            return
        }
        state = PageState(content: hit.output, isPartial: !hit.isSettled)
        findRemoved()
        let remaining = recipe.freshness - .seconds(hit.age)
        // Lo guardado puede ser de antes de quitar algo de la biblioteca: se enseña, pero se vuelve a pedir.
        if library == nil, videos == nil, hit.isComplete, remaining > .zero { freshUntil = clock.now + remaining }
    }

    // MARK: Red

    private func refresh() {
        guard task == nil else { return }
        // Sale en el acto: con una tarea corriente esperaría a que el hilo principal acabara de pintar la página vacía.
        // Si acaba sin haber esperado a nada, `load` ya ha soltado la tarea y no hay que volver a guardarla.
        var isOver = false
        let started = Task.immediate { [weak self] in
            await self?.load()
            isOver = true
        }
        if !isOver { task = started }
    }

    private func load() async {
        (isOutdated, mustRepeat, isSettled) = (false, false, false)
        let interval = Metrics.begin("page.fromNetwork", name)
        // Si ya hay algo pintado, las páginas parciales no lo sustituyen: se cambia de una vez al final.
        let hadContent = state?.content != nil
        do {
            let ready = try await access.ready()
            let cache = cache
            let fetch = { (recipe: Recipe) in
                try await RecipeRunner.load(recipe, client: ready.client, context: ready.context, cache: cache, report: { @MainActor [weak self] partial in
                    guard !hadContent, !Task.isCancelled, self?.isSettled == false else { return }
                    self?.publish(PageState(content: partial, isRefreshing: true, isPartial: true))
                }, settled: { @MainActor [weak self] page in
                    guard let self, !Task.isCancelled else { return }
                    isSettled = true
                    publish(PageState(content: page.keepingConcerts(of: state?.content)))
                })
            }
            let content: PageContent?
            do {
                content = try await fetch(recipe)
            } catch let error as MusicAPIError where error.isRejectedRequest {
                // Son parámetros que Apple no documenta y puede cambiar: mejor la página de antes que un error.
                guard let former = recipe.former else { throw error }
                Metrics.event("page.formerRequest", name)
                content = try await fetch(former)
            }
            guard let content else { throw RecipeError.notFound }
            guard !Task.isCancelled else { return }
            // Si ha cambiado algo mientras contestaba, puede ser la respuesta de antes.
            if !isOutdated { freshUntil = clock.now + recipe.freshness }
            publish(PageState(content: content))
            interval.end("ok")
        } catch is CancellationError {
            interval.end("cancelled")
            return
        } catch {
            interval.end("error")
            // Ya hay otra carga en su lugar, o es de otra cuenta.
            guard !Task.isCancelled else { return }
            publish(PageState(content: state?.content?.withoutAwaitedConcerts, failure: error, isPartial: state?.isPartial == true))
        }
        task = nil
        if mustRepeat { refresh() }
    }

    private func publish(_ new: PageState) {
        state = new
        findRemoved()
        if let shown { subscribers.send(shown) }
    }
}

/// Qué tiene que ver una página con los videoclips de la biblioteca.
struct Videos {
    /// Es la suya: están todos. Si no, solo se quitan los que ya no están.
    var areAll: Bool
    var edits: @MainActor () -> LibraryVideos?
}

extension LibraryStore {
    /// Si está lo de la tarjeta. `nil` si no es algo de la biblioteca.
    func contains(_ card: MediaCard) throws -> Bool? {
        switch (card.route, card.playable) {
        case (.album(let id, library: true), _): try membership(ofAlbum: .init(id: id)) != nil
        case (.playlist(let id, library: true), _): try playlist(id: id) != nil
        case (.artist(let id, library: true), _): try !albums(ofArtist: id).isEmpty
        case (nil, .track(let row)) where row.id.hasPrefix(MusicID.song): try membership(ofSong: .init(id: row.id)) != nil
        default: nil
        }
    }
}
