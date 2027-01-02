import Foundation
import HTTPTestSupport
import MusicAPI
import PrestoUI
import Store
import Synchronization
import Testing
@testable import AppCore

extension SwitchSetting {
    /// Uno que no se puede mover y que no guarda nada.
    static func fixed(_ isOn: Bool) -> SwitchSetting { SwitchSetting(key: "presto.tests.fixed", lock: .variable("PRUEBA", isOn: isOn)) }
}

// MARK: Servidor de mentira

typealias Gate = HTTPTestSupport.Gate

/// El servidor de mentira común, mirando lo recibido por sus URL.
final class StubServer: StubHTTPServer, @unchecked Sendable {
    typealias Reply = StubReply

    /// El manejador recibe la URL y cuántas peticiones a la misma ruta hubo antes.
    convenience init(_ handler: @escaping @Sendable (URL, Int) -> Reply) {
        self.init(id: UUID().uuidString, answering: { request, previous in handler(request.url!, previous) })
    }

    var received: [URL] { requestsReceived.compactMap(\.url) }
    /// Método de cada petición recibida.
    var methods: [String] { requestsReceived.map { $0.httpMethod ?? "GET" } }
    func count(path: String) -> Int { received.count { $0.path == path } }
    /// Todas las de esa ruta han terminado, contestadas o descartadas.
    func hasSettled(_ path: String) -> Bool { settledCount(path: path) == count(path: path) }
}

struct FakeTokens: DeveloperTokenProviding, UserTokenProviding {
    func developerToken(replacing rejected: String?) async throws -> String { "app" }
    func userToken(developerToken: String, forceRefresh: Bool) async throws -> String { "user" }
}

func makeClient(_ server: StubServer, context: APIContext? = testContext) -> MusicAPIClient {
    MusicAPIClient(
        developerTokens: FakeTokens(), userTokens: FakeTokens(),
        storefront: context?.storefront, language: context?.language,
        session: server.session,
        retryPolicy: RetryPolicy(rateLimitRetries: 0, transientRetries: 0, baseDelay: 0.01, maximumDelay: 0.05)
    )
}

let testContext = APIContext(storefront: "es", language: "en-GB")

// MARK: Respuestas de ejemplo (inventadas)

enum Sample {
    static func page(_ data: [[String: Any]], next: String? = nil, total: Int? = nil) -> [String: Any] {
        var page: [String: Any] = ["data": data]
        if let next { page["next"] = next }
        if let total { page["meta"] = ["total": total] }
        return page
    }

    static func artwork(_ name: String = "a") -> [String: Any] {
        ["width": 1200, "height": 1200, "url": "https://example.com/\(name)/{w}x{h}bb.jpg", "bgColor": "102030"]
    }

    static func album(_ id: String, name: String? = nil, library: Bool = true, extra: [String: Any] = [:], relationships: [String: Any]? = nil) -> [String: Any] {
        var attributes: [String: Any] = ["name": name ?? "Álbum \(id)", "artistName": "Artista Inventado", "artwork": artwork(id), "genreNames": ["Pop", "Music"], "releaseDate": "2020-03-04", "trackCount": 2, "playParams": ["id": id, "kind": "album"]]
        attributes.merge(extra) { $1 }
        var resource: [String: Any] = ["id": id, "type": library ? "library-albums" : "albums", "attributes": attributes]
        if let relationships { resource["relationships"] = relationships }
        return resource
    }

    static func song(_ id: String, name: String? = nil, number: Int = 1, library: Bool = true, playable: Bool = true, duration: Int = 180_000, explicit: Bool = false) -> [String: Any] {
        var attributes: [String: Any] = ["name": name ?? "Canción \(id)", "artistName": "Artista Inventado", "albumName": "Álbum Inventado", "artwork": artwork(id), "trackNumber": number, "durationInMillis": duration, "genreNames": ["Pop"]]
        if playable { attributes["playParams"] = ["id": id, "kind": "song"] }
        if explicit { attributes["contentRating"] = "explicit" }
        return ["id": id, "type": library ? "library-songs" : "songs", "attributes": attributes]
    }

    static func playlist(_ id: String, name: String? = nil, relationships: [String: Any]? = nil) -> [String: Any] {
        var resource: [String: Any] = ["id": id, "type": "library-playlists", "attributes": ["name": name ?? "Playlist \(id)", "canEdit": true, "playParams": ["id": id, "kind": "playlist", "isLibrary": true]]]
        if let relationships { resource["relationships"] = relationships }
        return resource
    }

    static func folder(_ id: String, name: String) -> [String: Any] {
        ["id": id, "type": "library-playlist-folders", "attributes": ["name": name]]
    }

    static func station(_ id: String) -> [String: Any] {
        ["id": id, "type": "stations", "attributes": ["name": "Emisora \(id)", "isLive": false, "playParams": ["id": id, "kind": "radioStation"]]]
    }

    static func recommendation(_ id: String, title: String, display: String = "MusicCoverShelf", seeAll: Bool = false, contents: [[String: Any]]) -> [String: Any] {
        [
            "id": id, "type": "personal-recommendation",
            "attributes": ["title": ["stringForDisplay": title], "display": ["kind": display], "hasSeeAll": seeAll, "kind": "music-recommendations", "resourceTypes": ["albums"]],
            "relationships": ["contents": ["data": contents]],
        ]
    }

    static var storefront: [String: Any] {
        page([["id": "es", "type": "storefronts", "attributes": ["name": "España", "defaultLanguageTag": "es-ES", "supportedLanguageTags": ["es-ES", "en-GB", "ca"]]]])
    }

    static var home: [String: Any] {
        page([
        recommendation("rec-1", title: "Top Picks", display: "MusicNotesHeroShelf", contents: [album("100", library: false), album("101", library: false)]),
        recommendation("rec-2", title: "Recently Played", seeAll: true, contents: [album("102", library: false), station("ra.1")]),
        recommendation("rec-3", title: "Vacía", contents: []),
    ])
    }

    static func data(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }

    static func decode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
        try MusicAPIDecoder.decode(type, from: data(object))
    }
}

// MARK: Ayudas

/// Recoge valores de un flujo hasta que uno cumple la condición o vence el plazo (el de `eventually`).
func collect<T: Sendable>(_ stream: AsyncStream<T>, turns: Int = 500, until done: @escaping @Sendable (T) -> Bool) async -> [T] {
    let task = Task {
        var all: [T] = []
        for await value in stream {
            all.append(value)
            if done(value) { break }
        }
        return all
    }
    let watchdog = Task {
        for _ in 0..<turns where !Task.isCancelled { await turn() }
        task.cancel()
    }
    let result = await task.value
    watchdog.cancel()
    return result
}

/// Espera a que se cumpla algo que ocurre en segundo plano (p. ej. que la caché termine de guardar).
///
/// El plazo son vueltas y no segundos, y solo está para no quedarse colgado. Cada una pasa por las mismas colas que lo que
/// se espera (ver `turn`): con el Mac ocupado tardan más las dos cosas a la vez. Con el Mac libre, unos cinco segundos.
func eventually(turns: Int = 500, _ condition: @Sendable () async -> Bool) async -> Bool {
    for _ in 0..<turns {
        if await condition() { return true }
        await turn()
    }
    return await condition()
}

/// Como `eventually`, para lo que solo se puede mirar desde el hilo principal.
@MainActor
func eventuallyOnMain(turns: Int = 500, _ condition: () -> Bool) async -> Bool {
    for _ in 0..<turns {
        if condition() { return true }
        await turn()
    }
    return condition()
}

/// Deja correr lo que ya está en marcha, para cuando lo que se comprueba es que no pasa nada. Antes hay que haber
/// visto el hecho que podría provocarlo (una petición, una respuesta entregada): un plazo a secas no prueba nada.
func drain() async {
    for _ in 0..<20 { await turn() }
}

/// Una vuelta por el hilo principal, que se reparten todas las pruebas a la vez, y por la cola de lo menos urgente, detrás
/// de la sincronización.
func turn() async {
    try? await Task.sleep(for: .milliseconds(10))
    await withCheckedContinuation { turn in DispatchQueue.main.async { turn.resume() } }
    // Sin esperar a la tarea, que le subiría la prioridad.
    await withCheckedContinuation { turn in Task.detached(priority: .background) { turn.resume() } }
}

extension PageContent {
    var cardTitles: [String] {
        switch self {
        case .grid(_, let cards): cards.map(\.title)
        case .shelves(_, let shelves): shelves.flatMap { $0.items.map(\.title) }
        default: []
        }
    }

    var trackTitles: [String] {
        switch self {
        case .tracks(_, let rows), .detail(_, let rows, _): rows.map(\.title)
        default: []
        }
    }
}

@MainActor
func makeAccess(_ server: StubServer, store: LocalStore, preferredLanguages: [String] = ["en-GB", "es-ES"]) -> APIAccess {
    APIAccess(state: store.state, preferredLanguages: preferredLanguages) { makeClient(server, context: $0) }
}

/// Biblioteca local que se lee de la misma API de mentira. No sincroniza hasta que se le pide.
@MainActor
func makeLibrary(_ store: LocalStore, access: APIAccess) -> LibraryService {
    LibraryService(store: store.library, transport: AppLibraryTransport(access: access))
}

/// Valor compartido entre el test y el servidor de mentira.
final class Shared<Value: Sendable>: Sendable {
    private let storage: Mutex<Value>
    init(_ value: Value) { storage = Mutex(value) }
    func withLock<Result>(_ body: (inout Value) -> Result) -> Result { storage.withLock { body(&$0) } }
}

/// Respuesta real de catálogo, o inventada si depende de la cuenta, de las que usa `MusicAPITests`.
func fixture(_ name: String) throws -> Data {
    let tests = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    return try Data(contentsOf: tests.appending(path: "MusicAPITests/Fixtures/\(name).json"))
}

/// Monta una receta con respuestas dadas por orden, como si fueran llegando de la red.
/// Devuelve lo que se vería y las peticiones que ha ido haciendo.
func run<Recipe: PageRecipe>(_ recipe: Recipe, _ answer: (String) throws -> Data?) throws -> (output: Recipe.Output?, keys: [String]) {
    var progress = recipe.start()
    var keys: [String] = []
    while true {
        let steps = recipe.pendingSteps(after: progress, context: testContext)
        guard !steps.isEmpty else { return (recipe.output(from: progress), keys) }
        for step in steps {
            keys.append(step.request.cacheKey)
            if let body = try answer(step.request.cacheKey) {
                try recipe.absorb(body, step: step.id, into: &progress)
            } else {
                #expect(step.isOptional)
                recipe.skip(step.id, in: &progress)
            }
        }
    }
}

extension PageContent {
    var shelves: [Shelf] {
        switch self {
        case .shelves(_, let shelves), .detail(_, _, let shelves), .artist(_, let shelves): shelves
        default: []
        }
    }

    var cards: [MediaCard] {
        if case .grid(_, let cards) = self { cards } else { [] }
    }
}
