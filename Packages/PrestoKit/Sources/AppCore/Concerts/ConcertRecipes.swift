import Foundation
import MusicAPI
import PrestoUI
import Store
import Synchronization

/// Lo que se busca ahora, para quien monta las páginas: las recetas trabajan fuera del hilo principal.
final class ConcertSearchBox: Sendable {
    private let value = Mutex<ConcertSearch?>(nil)

    var current: ConcertSearch? {
        get { value.withLock { $0 } }
        set { value.withLock { $0 = newValue } }
    }
}

extension RawRequest {
    /// Donde se guardan los conciertos de un sitio. Está dentro de lo de la cuenta: se borra también con ella.
    static let concertsPrefix = accountPrefix + "~concerts/"
    static func concertsPrefix(_ search: ConcertSearch) -> String { concertsPrefix + search.id }

    /// La clave no lleva el sitio ni nada que salga de él: con un geohash de cuatro caracteres, un resumen se
    /// deshace probándolos todos. Lleva un identificador al azar, que cambia cada vez que cambia el sitio. Es también
    /// lo que se apunta en las medidas.
    init(concertsNear search: ConcertSearch, context: APIContext) {
        let request = APIRequest.homeConcerts(zone: search.zone.code).resolved(storefront: context.storefront, language: context.language)
        let key = request.setting(APIParameter.zone, to: nil).setting("timezone", to: nil).cacheKey
        self.init(cacheKey: Self.concertsPrefix(search) + key) { try await $0.data(for: request.updatingTimeZone()) }
    }
}

extension ConcertSearch {
    /// Whether it is one of the concerts kept for this place.
    func hasSaved(concert id: String, context: APIContext, in cache: ResponseCache) -> Bool {
        guard let saved = try? cache.response(forKey: RawRequest(concertsNear: self, context: context).cacheKey),
              let row = try? APIRequest.homeConcerts(zone: zone.code).decode(saved.body).data.first else { return false }
        return row.concerts.contains { $0.id == id }
    }
}

extension PageContent {
    /// Lo demás de Inicio. En la lista de los conciertos no queda nada.
    var withoutConcerts: PageContent {
        guard case .shelves(let title, let shelves) = self else { return .grid(title: title, []) }
        return .shelves(title: title, shelves.filter { $0.style != .concerts })
    }

    /// Sin el hueco de los que se esperaban, cuando ya no van a llegar.
    var withoutAwaitedConcerts: PageContent {
        guard case .shelves(let title, let shelves) = self else { return self }
        return .shelves(title: title, shelves.filter { !$0.isLoading })
    }

    /// Mientras no llegan los conciertos nuevos, los que se estén viendo, y si no se ve ninguno, tampoco su hueco: lo
    /// que hay delante no se mueve. Nunca son de otra zona: al cambiarla se quitan (`RouteLoader.recipeChanged`).
    func keepingConcerts(of old: PageContent?) -> PageContent {
        guard case .shelves(let title, var shelves) = self, case .shelves(_, let others) = old,
              let index = shelves.firstIndex(where: { $0.style == .concerts && $0.isLoading }) else { return self }
        if let row = others.first(where: { $0.style == .concerts }) { shelves[index] = row } else { shelves.remove(at: index) }
        return .shelves(title: title, shelves)
    }
}

/// Inicio: lo que recomienda Apple y, si se sabe dónde buscarlos, los conciertos.
///
/// Son dos peticiones. La de los conciertos tarda un segundo y puede fallar: la portada no la espera nunca, ni la
/// primera vez ni al actualizarla, y sin ella sale igual. Mientras llega, la fila ya ocupa su sitio.
struct HomeRecipe: PageRecipe {
    var main = ListRecipe<Recommendation, [Recommendation]>(first: .home(), formerFirst: .recommendations(), freshness: Recipes.homeFreshness) { $0 }
    let search: @Sendable () -> ConcertSearch?
    let title: String

    private static let concertsStep = -1

    struct Progress: Sendable {
        var main: ListRecipe<Recommendation, [Recommendation]>.Progress
        /// Se mira una vez, al empezar: una carga no puede mezclar dos sitios.
        let search: ConcertSearch?
        var row: ConcertRow?
        var isDone = false
    }

    var freshness: Duration { main.freshness }
    var former: Self? { main.former.map { HomeRecipe(main: $0, search: search, title: title) } }

    func start() -> Progress { Progress(main: main.start(), search: search()) }

    func pendingSteps(after progress: Progress, context: APIContext) -> [RecipeStep] {
        var steps = main.pendingSteps(after: progress.main, context: context)
        if !progress.isDone, let search = progress.search {
            steps.append(RecipeStep(id: Self.concertsStep, request: RawRequest(concertsNear: search, context: context), isOptional: true))
        }
        return steps
    }

    func isSettled(_ progress: Progress, context: APIContext) -> Bool { main.isSettled(progress.main, context: context) }

    func absorb(_ body: Data, step: Int, into progress: inout Progress) throws {
        guard step == Self.concertsStep else { return try main.absorb(body, step: step, into: &progress.main) }
        guard let search = progress.search else { throw RecipeError.unexpectedStep }
        progress.row = try APIRequest.homeConcerts(zone: search.zone.code).decode(body).data.first
        progress.isDone = true
    }

    func skip(_ step: Int, in progress: inout Progress) {
        if step == Self.concertsStep { progress.isDone = true } else { main.skip(step, in: &progress.main) }
    }

    func output(from progress: Progress) -> PageContent? {
        let concerts = progress.search != nil && !progress.isDone ? DisplayMapper.awaitedConcerts : progress.row.flatMap(DisplayMapper.shelf)
        return main.output(from: progress.main).map { DisplayMapper.home($0, concerts: concerts, title: title) }
    }
}

/// «Ver todo» de los conciertos. Apple da los mismos que en la fila, así que es la misma respuesta.
struct ConcertListRecipe: PageRecipe {
    let search: @Sendable () -> ConcertSearch?
    let title: String

    struct Progress: Sendable {
        let search: ConcertSearch?
        var row: ConcertRow?
        var isDone = false
    }

    var freshness: Duration { Recipes.homeFreshness }

    func start() -> Progress { Progress(search: search()) }

    func pendingSteps(after progress: Progress, context: APIContext) -> [RecipeStep] {
        guard !progress.isDone, let search = progress.search else { return [] }
        return [RecipeStep(id: 0, request: RawRequest(concertsNear: search, context: context))]
    }

    func absorb(_ body: Data, step: Int, into progress: inout Progress) throws {
        guard let search = progress.search else { throw RecipeError.unexpectedStep }
        progress.row = try APIRequest.homeConcerts(zone: search.zone.code).decode(body).data.first
        progress.isDone = true
    }

    func output(from progress: Progress) -> PageContent? {
        // Sin sitio donde buscarlos no hay nada que pedir: la lista está vacía.
        guard progress.isDone || progress.search == nil else { return nil }
        return .grid(title: title, (progress.row?.concerts ?? []).map(DisplayMapper.card))
    }
}
