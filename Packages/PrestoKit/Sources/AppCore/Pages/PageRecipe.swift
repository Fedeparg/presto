import Foundation
import MusicAPI
import PrestoUI
import Store

/// Una petición que le falta a una receta. `id` la identifica dentro de la receta.
struct RecipeStep: Sendable {
    let id: Int
    let request: RawRequest
    /// Si falla, la página sigue adelante sin él (`PageRecipe.skip`).
    var isOptional = false
    /// Apple contesta con un 404 cuando la lista está vacía: se toma como una lista sin nada.
    var canBeEmpty = false
    /// Whether the answer stays in the cache. Asked once it has arrived, away from the main thread. `nil`: always.
    var isSaved: (@Sendable (ResponseCache) -> Bool)?
}

enum RecipeError: Error { case notFound, unexpectedStep }

/// Cómo se monta algo que se ve en pantalla a partir de una o varias respuestas de la API.
///
/// La receta no sabe de dónde salen los bytes. La misma sirve para montar la página
/// desde la caché (de forma síncrona, para el primer fotograma) y desde la red.
protocol PageRecipe<Output>: Sendable {
    associatedtype Progress: Sendable
    associatedtype Output: Sendable

    /// Cuánto tiempo se da por buena la última respuesta sin volver a pedirla.
    var freshness: Duration { get }
    /// La misma página como se pedía antes. Lo que dejó guardado una versión anterior sirve para el primer
    /// fotograma, mientras llega lo de ahora, y si Apple deja de admitir la petición de ahora se hace esta.
    var former: Self? { get }
    func start() -> Progress
    /// Peticiones que se pueden hacer ya, a la vez. Vacío cuando no falta nada.
    func pendingSteps(after progress: Progress, context: APIContext) -> [RecipeStep]
    func absorb(_ body: Data, step: Int, into progress: inout Progress) throws
    /// Da por perdido un paso opcional que ha fallado: no se vuelve a pedir en esta carga.
    func skip(_ step: Int, in progress: inout Progress)
    /// Lo que falta no es la página: se puede dar por cargada y añadirlo cuando llegue.
    func isSettled(_ progress: Progress, context: APIContext) -> Bool
    /// Lo que se puede enseñar con lo que hay. `nil` si todavía no hay nada que enseñar.
    func output(from progress: Progress) -> Output?
}

extension PageRecipe {
    var former: Self? { nil }
    func skip(_ step: Int, in progress: inout Progress) {}
    func isSettled(_ progress: Progress, context: APIContext) -> Bool { pendingSteps(after: progress, context: context).isEmpty }
}

/// Lista paginada de un solo tipo de respuesta: álbumes, canciones, añadidos recientemente.
///
/// Si Apple dice el total, las páginas que faltan se piden a la vez; si no, de una en una.
struct ListRecipe<Element: Decodable & Sendable, Output: Sendable>: PageRecipe {
    let first: APIRequest<Page<Element>>
    /// La petición que se hacía antes en su lugar.
    var formerFirst: APIRequest<Page<Element>>?
    var maximumItems = 5000
    let freshness: Duration
    let render: @Sendable ([Element]) -> Output

    struct Progress: Sendable {
        var pages: [Int: Page<Element>] = [:]
        var requests: [Int: APIRequest<Page<Element>>] = [:]
    }

    var former: Self? { formerFirst.map { ListRecipe(first: $0, maximumItems: maximumItems, freshness: freshness, render: render) } }

    func start() -> Progress { Progress() }

    func pendingSteps(after progress: Progress, context: APIContext) -> [RecipeStep] {
        guard let head = progress.pages[0] else { return [RecipeStep(id: 0, request: RawRequest(first, context: context))] }
        if let pageCount = offsetPageCount(head) {
            return (1..<max(pageCount, 1)).compactMap { index in
                guard progress.pages[index] == nil, let request = request(for: index, in: progress) else { return nil }
                return RecipeStep(id: index, request: RawRequest(request, context: context))
            }
        }
        let loaded = contiguousPages(progress)
        let count = loaded.reduce(0) { $0 + $1.data.count }
        guard count < maximumItems, let request = request(for: loaded.count, in: progress) else { return [] }
        return [RecipeStep(id: loaded.count, request: RawRequest(request, context: context))]
    }

    func absorb(_ body: Data, step: Int, into progress: inout Progress) throws {
        guard let request = request(for: step, in: progress) else { throw RecipeError.unexpectedStep }
        progress.requests[step] = request
        progress.pages[step] = try request.decode(body)
    }

    func output(from progress: Progress) -> Output? {
        let pages = contiguousPages(progress)
        guard !pages.isEmpty else { return nil }
        return render(Array(pages.flatMap(\.data).prefix(maximumItems)))
    }

    /// Número de páginas cuando se pueden pedir por posición: hace falta el total y que haya más de una.
    private func offsetPageCount(_ head: Page<Element>) -> Int? {
        guard let total = head.total, let size = pageSize(head) else { return nil }
        return (min(total, maximumItems) + size - 1) / size
    }

    /// Cuántas posiciones ocupa cada página. Lo dice Apple en `next`; si no, son los elementos que han llegado,
    /// contando los que no se han podido leer: sin ellos, las páginas siguientes se pisarían.
    private func pageSize(_ head: Page<Element>) -> Int? {
        guard head.next != nil, !head.data.isEmpty else { return nil }
        if let offset = first.following(head.next)?["offset"].flatMap({ Int($0) }), offset > 0 { return offset }
        return head.data.count + head.droppedCount
    }

    private func request(for step: Int, in progress: Progress) -> APIRequest<Page<Element>>? {
        if step == 0 { return first }
        guard let head = progress.pages[0] else { return nil }
        if offsetPageCount(head) != nil, let size = pageSize(head) {
            // Si Apple da menos de lo pedido, se pide eso: con el tamaño de antes se repetirían elementos.
            let page = first["limit"].flatMap { Int($0) } == size ? first : first.setting("limit", to: String(size))
            return page.at(offset: step * size)
        }
        guard let previous = progress.requests[step - 1], let page = progress.pages[step - 1] else { return nil }
        return previous.next(after: page)
    }

    /// Páginas seguidas desde la primera. Una página suelta más adelante no se enseña hasta
    /// que llegan las anteriores, para que los elementos no cambien de sitio.
    private func contiguousPages(_ progress: Progress) -> [Page<Element>] {
        var pages: [Page<Element>] = []
        while let page = progress.pages[pages.count] { pages.append(page) }
        return pages
    }
}

/// Álbum o playlist: una cabecera que trae dentro las primeras canciones, y el resto
/// de canciones siguiendo el `next` de esa relación. También sirve para las salas editoriales y
/// «Ver todo» de Inicio, donde lo que se pagina es su contenido.
struct CollectionRecipe<Head: Decodable & Sendable>: PageRecipe {
    let head: APIRequest<Page<Head>>
    /// The request that was made before in its place.
    var formerHead: APIRequest<Page<Head>>?
    var maximumTracks = 5000
    /// Elementos por página a partir de la segunda. Sin él decide Apple.
    var pageSize: Int?
    let freshness: Duration
    /// Canciones que vienen dentro de la cabecera.
    let embeddedTracks: @Sendable (Head) -> Page<Resource>?
    let render: @Sendable (Head, [Resource]) -> PageContent

    struct Progress: Sendable {
        var head: Head?
        /// `pages[0]` es la que viene dentro de la cabecera.
        var pages: [Page<Resource>] = []
        /// `requests[i]` es la petición que trajo `pages[i + 1]`.
        var requests: [APIRequest<Page<Resource>>] = []
    }

    var former: Self? {
        formerHead.map { CollectionRecipe(head: $0, maximumTracks: maximumTracks, pageSize: pageSize, freshness: freshness, embeddedTracks: embeddedTracks, render: render) }
    }

    func start() -> Progress { Progress() }

    func pendingSteps(after progress: Progress, context: APIContext) -> [RecipeStep] {
        guard progress.head != nil else { return [RecipeStep(id: 0, request: RawRequest(head, context: context))] }
        let count = progress.pages.reduce(0) { $0 + $1.data.count }
        guard count < maximumTracks, let request = nextRequest(in: progress) else { return [] }
        return [RecipeStep(id: progress.pages.count, request: RawRequest(request, context: context))]
    }

    func absorb(_ body: Data, step: Int, into progress: inout Progress) throws {
        if step == 0 {
            guard let first = try head.decode(body).data.first else { throw RecipeError.notFound }
            progress.head = first
            progress.pages = embeddedTracks(first).map { [$0] } ?? []
            progress.requests = []
            return
        }
        guard step == progress.pages.count, let request = nextRequest(in: progress) else { throw RecipeError.unexpectedStep }
        progress.pages.append(try request.decode(body))
        progress.requests.append(request)
    }

    func output(from progress: Progress) -> PageContent? {
        guard let head = progress.head else { return nil }
        let content = render(head, Array(progress.pages.flatMap(\.data).prefix(maximumTracks)))
        // Con otra página por pedir, la lista está a medias.
        guard case .detail(var header, let tracks, let more) = content, nextRequest(in: progress) != nil else { return content }
        header.hasAllTracks = false
        return .detail(header, tracks: tracks, more: more)
    }

    private func nextRequest(in progress: Progress) -> APIRequest<Page<Resource>>? {
        guard let last = progress.pages.last else { return nil }
        if let previous = progress.requests.last { return previous.next(after: last) }
        // Conserva los campos pedidos en la cabecera; `next` no los trae.
        return head.next(within: last, limit: pageSize)
    }
}

/// Página que no pide nada: secciones que todavía no existen.
struct StaticRecipe: PageRecipe {
    let content: PageContent
    var freshness: Duration { .seconds(86_400) }

    func start() -> Bool { true }
    func pendingSteps(after progress: Bool, context: APIContext) -> [RecipeStep] { [] }
    func absorb(_ body: Data, step: Int, into progress: inout Bool) throws { throw RecipeError.unexpectedStep }
    func output(from progress: Bool) -> PageContent? { content }
}

/// Playlists de la barra lateral: el contenido de la carpeta raíz y, dentro, el de cada carpeta.
struct SidebarRecipe: PageRecipe {
    static let root = "p.playlistsroot"
    var maximumFolders = 200
    var freshness: Duration { .seconds(120) }

    struct Progress: Sendable {
        /// Carpetas descubiertas, por orden; la raíz es la primera. La posición es su número de paso.
        var folders: [String] = [SidebarRecipe.root]
        var pages: [String: [Page<Resource>]] = [:]
        var requests: [String: [APIRequest<Page<Resource>>]] = [:]
    }

    /// Cada carpeta puede traer varias páginas: el paso es `carpeta * 1000 + página`.
    private static let pagesPerFolder = 1000

    func start() -> Progress { Progress() }

    func pendingSteps(after progress: Progress, context: APIContext) -> [RecipeStep] {
        progress.folders.enumerated().compactMap { index, folder in
            guard let request = nextRequest(for: folder, in: progress) else { return nil }
            let page = progress.pages[folder]?.count ?? 0
            guard page < Self.pagesPerFolder else { return nil }
            return RecipeStep(id: index * Self.pagesPerFolder + page, request: RawRequest(request, context: context), canBeEmpty: index > 0)
        }
    }

    func absorb(_ body: Data, step: Int, into progress: inout Progress) throws {
        let index = step / Self.pagesPerFolder
        guard progress.folders.indices.contains(index) else { throw RecipeError.unexpectedStep }
        let folder = progress.folders[index]
        guard step % Self.pagesPerFolder == progress.pages[folder]?.count ?? 0, let request = nextRequest(for: folder, in: progress) else { throw RecipeError.unexpectedStep }
        let page = try request.decode(body)
        progress.pages[folder, default: []].append(page)
        progress.requests[folder, default: []].append(request)
        for case .playlistFolder(let child) in page.data where !progress.folders.contains(child.id) && progress.folders.count < maximumFolders {
            progress.folders.append(child.id)
        }
    }

    func output(from progress: Progress) -> [SidebarPlaylist]? {
        guard progress.pages[Self.root] != nil else { return nil }
        return DisplayMapper.sidebar(folder: Self.root, pages: progress.pages.mapValues { $0.flatMap(\.data) })
    }

    private func nextRequest(for folder: String, in progress: Progress) -> APIRequest<Page<Resource>>? {
        guard let pages = progress.pages[folder], let last = pages.last else { return .libraryPlaylistFolderChildren(id: folder, limit: 100) }
        return progress.requests[folder]?.last?.next(after: last)
    }
}
