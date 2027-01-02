import Foundation
import LibrarySync
import Metrics
import MusicAPI
import PrestoUI
import Store
import Synchronization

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
    /// One of its songs is on screen. Called with every row that appears.
    func songAppeared()
    /// Se ha añadido o quitado un videoclip desde Presto, o Apple ha contestado a eso.
    func videosEdited()
}

extension RouteLoading {
    var shownInstead: Route? { nil }
    func librarySettled() {}
    func videosEdited() {}
    func songAppeared() {}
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
    /// La lectura de lo guardado que va por su cuenta, hasta que se recoge aquí.
    private var reading: BackgroundRead<PageContent>?
    /// Se está leyendo sin que nadie lo haya pedido a la red.
    private var warming = 0
    private var freshUntil: ContinuousClock.Instant?
    /// La sincronización ha visto cambios después de pedirse lo que hay.
    private var isOutdated = false
    /// Se ha pedido otra vez mientras contestaba, y ha cambiado algo desde entonces: puede ser la respuesta de antes.
    private var mustRepeat = false
    private var task: Task<Void, Never>?
    /// Al empezar la carga en marcha ya había algo que enseñar: las páginas a medias no lo sustituyen.
    private var hadContent = false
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

    var isBusy: Bool { isLoading || warming > 0 || !subscribers.isIdle }
    var isLoading: Bool { task != nil }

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

    /// Lo guardado se lee fuera del hilo principal y, si hace falta, se pide a la red desde allí mismo: al abrir la app el hilo
    /// principal está montando la ventana, y volver a él entre una cosa y otra retrasaba la petición hasta que acababa.
    func prefetch() {
        guard task == nil else { return }
        let read = startReading()
        if read != nil || isStale { refresh(after: read) }
    }

    func warm() async {
        guard let read = startReading() else { return }
        warming += 1
        _ = await read.task.value
        warming -= 1
        collect(read)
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
        reading = nil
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

    /// Lo que solo cambia cuando Apple quiere puede valer de una vez para otra.
    private var canStayFresh: Bool { library == nil && videos == nil }

    private var mustReadCache: Bool { !didReadCache && state?.content == nil }

    private func readCacheIfNeeded() {
        guard mustReadCache, let context = access.context else { return }
        // Si ya está leído, falta recogerlo.
        if let reading, reading.saved != nil { collect(reading) }
        if mustReadCache { adopt(Self.read(recipe, context: context, cache: cache, name: name)) }
    }

    /// La lectura en marcha, o una nueva. `nil` si no hay nada que leer.
    private func startReading() -> BackgroundRead<PageContent>? {
        guard mustReadCache, let context = access.context else { return nil }
        if let reading, reading.context == context { return reading }
        let read = BackgroundRead(context: context) { [recipe, cache, name] in Self.read(recipe, context: context, cache: cache, name: name) }
        reading = read
        return read
    }

    /// Se queda con lo leído, si nadie lo ha leído entretanto y la cuenta es la misma.
    private func collect(_ read: BackgroundRead<PageContent>) {
        guard reading === read, let saved = read.saved else { return }
        reading = nil
        if mustReadCache, access.context == read.context { adopt(saved) }
    }

    private nonisolated static func read(_ recipe: Recipe, context: APIContext, cache: ResponseCache, name: String) -> SavedPage<PageContent> {
        let interval = Metrics.begin("page.fromCache", name)
        if let hit = RecipeRunner.cached(recipe, context: context, cache: cache) {
            interval.end(hit.isComplete ? "hit" : "partial")
            return SavedPage(hit: hit)
        }
        let former = recipe.former.flatMap { RecipeRunner.cached($0, context: context, cache: cache) }
        interval.end(former == nil ? "miss" : "former")
        return SavedPage(former: former)
    }

    private func adopt(_ saved: SavedPage<PageContent>) {
        didReadCache = true
        reading = nil
        defer { hadContent = state?.content != nil }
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
        if canStayFresh, hit.isComplete, remaining > .zero { freshUntil = clock.now + remaining }
    }

    // MARK: Red

    /// - Parameter read: lo guardado, que se está leyendo. Si resulta que es reciente, no se pide nada.
    private func refresh(after read: BackgroundRead<PageContent>? = nil) {
        guard task == nil else { return }
        // Sale en el acto: con una tarea corriente esperaría a que el hilo principal acabara de pintar la página vacía.
        // Si acaba sin haber esperado a nada, `load` ya ha soltado la tarea y no hay que volver a guardarla.
        var isOver = false
        let started = Task.immediate { [weak self] in
            await self?.load(after: read)
            isOver = true
        }
        if !isOver { task = started }
    }

    private func load(after read: BackgroundRead<PageContent>?) async {
        (isOutdated, mustRepeat, isSettled) = (false, false, false)
        hadContent = state?.content != nil
        let interval = NetworkInterval(name: name)
        do {
            let ready = try await access.ready()
            let cache = cache
            let fetch = { (recipe: Recipe, read: BackgroundRead<PageContent>?, freshness: Duration?) in
                try await Self.fetch(recipe, after: read, unlessNewerThan: freshness, ready: ready, cache: cache, interval: interval, report: { @MainActor [weak self] partial in
                    guard let self, !Task.isCancelled else { return }
                    if let read { collect(read) }
                    guard !hadContent, !isSettled else { return }
                    publish(PageState(content: partial, isRefreshing: true, isPartial: true))
                }, settled: { @MainActor [weak self] page in
                    guard let self, !Task.isCancelled else { return }
                    if let read { collect(read) }
                    isSettled = true
                    publish(PageState(content: page.keepingConcerts(of: state?.content)))
                })
            }
            let answer: Answer
            do {
                answer = try await fetch(recipe, read, canStayFresh ? recipe.freshness : nil)
            } catch let error as MusicAPIError where error.isRejectedRequest {
                // Son parámetros que Apple no documenta y puede cambiar: mejor la página de antes que un error.
                guard let former = recipe.former else { throw error }
                Metrics.event("page.formerRequest", name)
                answer = try await fetch(former, nil, nil)
            }
            guard !Task.isCancelled else { return }
            if let read { collect(read) }
            guard case .asked(let content) = answer else { return wasFresh() }
            guard let content else { throw RecipeError.notFound }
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
            if let read { collect(read) }
            publish(PageState(content: state?.content?.withoutAwaitedConcerts, failure: error, isPartial: state?.isPartial == true))
        }
        task = nil
        if mustRepeat { refresh() }
    }

    private enum Answer: Sendable {
        case asked(PageContent?)
        /// Lo guardado es reciente: no se ha pedido nada.
        case fresh
    }

    /// Espera a lo guardado y, si no es reciente, lo pide. Todo fuera del hilo principal.
    /// - Parameter freshness: cuánto vale lo guardado. `nil` si siempre hay que pedirlo.
    @concurrent
    private static func fetch(
        _ recipe: Recipe, after read: BackgroundRead<PageContent>?, unlessNewerThan freshness: Duration?, ready: APIAccess.Ready, cache: ResponseCache, interval: NetworkInterval,
        report: @Sendable (PageContent) async -> Void, settled: @Sendable (PageContent) async -> Void
    ) async throws -> Answer {
        if let read, let freshness, read.context == ready.context, let hit = await read.task.value.hit, hit.isComplete, freshness > .seconds(hit.age) { return .fresh }
        interval.begin()
        return .asked(try await RecipeRunner.load(recipe, client: ready.client, context: ready.context, cache: cache, report: report, settled: settled))
    }

    /// No ha hecho falta pedir nada. Si entretanto se ha pedido recargar, o ya ha caducado, ahora sí.
    private func wasFresh() {
        task = nil
        if isStale { return refresh() }
        // Quien haya llegado mientras tanto la ve como si se estuviera pidiendo.
        if let shown { subscribers.send(shown) }
    }

    private func publish(_ new: PageState) {
        state = new
        findRemoved()
        if let shown { subscribers.send(shown) }
    }
}

/// Lo que había guardado de una página.
private struct SavedPage<Output: Sendable>: Sendable {
    var hit: RecipeRunner.CacheHit<Output>?
    /// Lo de una versión anterior.
    var former: RecipeRunner.CacheHit<Output>?
}

/// Una lectura de lo guardado, fuera del hilo principal. El resultado se puede mirar sin esperar: el hilo principal, que puede
/// estar ocupado desde antes de que acabe, lo recoge cuando le hace falta en vez de volver a leerlo.
private final class BackgroundRead<Output: Sendable>: Sendable {
    let context: APIContext
    let task: Task<SavedPage<Output>, Never>
    private let result: Result

    private final class Result: Sendable { let saved = Mutex<SavedPage<Output>?>(nil) }

    /// Lo leído. `nil` si aún no ha acabado.
    var saved: SavedPage<Output>? { result.saved.withLock { $0 } }

    init(context: APIContext, _ read: @escaping @Sendable () -> SavedPage<Output>) {
        let result = Result()
        self.context = context
        self.result = result
        task = Task.detached(priority: .userInitiated) {
            let saved = read()
            result.saved.withLock { $0 = saved }
            return saved
        }
    }
}

/// Cuánto tarda la red en traer una página. Solo cuenta si se llega a pedir.
private final class NetworkInterval: Sendable {
    private let name: String
    private let running = Mutex<Metrics.Interval?>(nil)

    init(name: String) { self.name = name }

    /// Con la petición de antes, si Apple rechaza la primera, sigue siendo la misma medida.
    func begin() { running.withLock { if $0 == nil { $0 = Metrics.begin("page.fromNetwork", name) } } }
    func end(_ outcome: String) { running.withLock { $0 }?.end(outcome) }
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
