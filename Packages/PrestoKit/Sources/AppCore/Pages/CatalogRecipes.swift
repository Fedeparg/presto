import Foundation
import MusicAPI
import PrestoUI
import Store

// Recetas de las páginas de catálogo.

/// Página que cabe en una sola respuesta.
struct SingleRecipe<Response: Decodable & Sendable>: PageRecipe {
    let request: APIRequest<Response>
    let freshness: Duration
    /// Lanza `RecipeError.notFound` si la respuesta no trae lo que se pedía.
    let render: @Sendable (Response) throws -> PageContent
    /// Whether the answer may stay in the cache (`RecipeStep.isSaved`).
    var isSaved: (@Sendable (APIContext, ResponseCache) -> Bool)?

    func start() -> PageContent? { nil }

    func pendingSteps(after progress: PageContent?, context: APIContext) -> [RecipeStep] {
        guard progress == nil else { return [] }
        var step = RecipeStep(id: 0, request: RawRequest(request, context: context))
        if let isSaved { step.isSaved = { cache in isSaved(context, cache) } }
        return [step]
    }

    func absorb(_ body: Data, step: Int, into progress: inout PageContent?) throws {
        progress = try render(try request.decode(body))
    }

    func output(from progress: PageContent?) -> PageContent? { progress }
}

/// Radio: la página editorial y, a la vez, lo que depende de la cuenta. Si esto último falla
/// (sin permiso o sin suscripción), la página se enseña igual.
struct RadioRecipe: PageRecipe {
    let freshness: Duration
    let title: String

    private enum Step { static let page = 0, recent = 1, personal = 2 }

    struct Progress: Sendable {
        var page: EditorialPage?
        var recent: [Station]?
        var personal: [Station]?
    }

    private var recentRequest: APIRequest<Page<Station>> { .recentRadioStations(limit: 30) }

    func start() -> Progress { Progress() }

    func pendingSteps(after progress: Progress, context: APIContext) -> [RecipeStep] {
        var steps: [RecipeStep] = []
        if progress.page == nil { steps.append(RecipeStep(id: Step.page, request: RawRequest(.editorialRadio, context: context))) }
        if progress.recent == nil { steps.append(RecipeStep(id: Step.recent, request: RawRequest(recentRequest, context: context), isOptional: true)) }
        if progress.personal == nil { steps.append(RecipeStep(id: Step.personal, request: RawRequest(.personalStation, context: context), isOptional: true)) }
        return steps
    }

    func absorb(_ body: Data, step: Int, into progress: inout Progress) throws {
        switch step {
        case Step.page:
            guard let page = try APIRequest.editorialRadio.decode(body).data.first else { throw RecipeError.notFound }
            progress.page = page
        case Step.recent: progress.recent = try recentRequest.decode(body).data
        case Step.personal: progress.personal = try APIRequest.personalStation.decode(body).data
        default: throw RecipeError.unexpectedStep
        }
    }

    func skip(_ step: Int, in progress: inout Progress) {
        if step == Step.recent { progress.recent = [] }
        if step == Step.personal { progress.personal = [] }
    }

    func output(from progress: Progress) -> PageContent? {
        guard let page = progress.page else { return nil }
        return DisplayMapper.radio(page, recent: progress.recent ?? [], personal: progress.personal ?? [], title: title)
    }
}

/// Página de un artista. Uno de la biblioteca se busca antes en el catálogo, que es donde
/// están su foto y su discografía.
struct ArtistRecipe: PageRecipe {
    let id: String
    let isLibrary: Bool
    let freshness: Duration

    struct Progress: Sendable {
        var catalogID: String?
        var artist: Artist?
    }

    func start() -> Progress { Progress(catalogID: isLibrary ? nil : id) }

    func pendingSteps(after progress: Progress, context: APIContext) -> [RecipeStep] {
        guard let catalogID = progress.catalogID else { return [RecipeStep(id: 0, request: RawRequest(.libraryArtistCatalog(id: id), context: context))] }
        guard progress.artist == nil else { return [] }
        return [RecipeStep(id: 1, request: RawRequest(.catalogArtistPage(id: catalogID), context: context))]
    }

    func absorb(_ body: Data, step: Int, into progress: inout Progress) throws {
        // Las dos respuestas tienen la misma forma.
        guard let artist = try MusicAPIDecoder.decode(Page<Artist>.self, from: body).data.first else { throw RecipeError.notFound }
        if step == 0 { progress.catalogID = artist.id } else { progress.artist = artist }
    }

    func output(from progress: Progress) -> PageContent? { progress.artist.map(DisplayMapper.artist) }
}

/// Todos los resultados de búsqueda de un tipo, siguiendo el `next` de esa sección.
struct SearchTypeRecipe: PageRecipe {
    let type: ResourceType
    let first: APIRequest<SearchResults>
    var maximumItems = 200
    let freshness: Duration
    let render: @Sendable ([Resource]) -> PageContent

    struct Progress: Sendable {
        var items: [Resource] = []
        /// Petición y respuesta de la última página recibida.
        var last: (request: APIRequest<SearchResults>, results: SearchResults)?
        var pageCount = 0
    }

    func start() -> Progress { Progress() }

    func pendingSteps(after progress: Progress, context: APIContext) -> [RecipeStep] {
        guard let request = nextRequest(in: progress) else { return [] }
        return [RecipeStep(id: progress.pageCount, request: RawRequest(request, context: context))]
    }

    func absorb(_ body: Data, step: Int, into progress: inout Progress) throws {
        guard step == progress.pageCount, let request = nextRequest(in: progress) else { throw RecipeError.unexpectedStep }
        let results = try request.decode(body)
        progress.items += results[type]?.data ?? []
        progress.last = (request, results)
        progress.pageCount += 1
    }

    func output(from progress: Progress) -> PageContent? {
        progress.last == nil ? nil : render(Array(progress.items.prefix(maximumItems)))
    }

    private func nextRequest(in progress: Progress) -> APIRequest<SearchResults>? {
        guard let last = progress.last else { return first }
        guard progress.items.count < maximumItems else { return nil }
        return last.request.next(of: type, after: last.results)
    }
}
