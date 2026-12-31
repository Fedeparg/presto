import Foundation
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

/// Responde a las peticiones del cliente sin red. Cada uno tiene su sesión, así que los tests van en paralelo.
final class StubServer: Sendable {
    struct Reply: Sendable {
        var status = 200
        var body = Data(#"{"data":[]}"#.utf8)
        var failure: URLError.Code?
        var delay: TimeInterval = 0
        /// No llega hasta que se abre: para lo que tiene que pasar después de otra cosa, tarde lo que tarde.
        var gate: Gate?

        static func json(_ object: Any) -> Reply { Reply(body: try! JSONSerialization.data(withJSONObject: object)) }
        static let offline = Reply(failure: .notConnectedToInternet)
    }

    let session: URLSession
    private let id = UUID().uuidString
    private let requests = Mutex<[URL]>([])
    private let handler: @Sendable (URL, Int) -> Reply

    /// El manejador recibe la URL y cuántas peticiones a la misma ruta hubo antes.
    init(_ handler: @escaping @Sendable (URL, Int) -> Reply) {
        self.handler = handler
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        configuration.httpAdditionalHeaders = [StubProtocol.header: id]
        session = URLSession(configuration: configuration)
        StubProtocol.servers.withLock { $0[id] = self }
    }

    var received: [URL] { requests.withLock { $0 } }
    /// Método de cada petición recibida.
    var methods: [String] { verbs.withLock { $0 } }
    fileprivate let verbs = Mutex<[String]>([])
    /// Lo que se ha enviado en las peticiones que llevan algo.
    var bodies: [String] { sent.withLock { $0 } }
    fileprivate let sent = Mutex<[String]>([])
    func count(path: String) -> Int { received.count { $0.path == path } }

    fileprivate func reply(to url: URL) -> Reply {
        let previous = requests.withLock { all in
            defer { all.append(url) }
            return all.count { $0.path == url.path }
        }
        return handler(url, previous)
    }
}

/// Retiene respuestas hasta que la prueba las suelta.
final class Gate: Sendable {
    private let state = Mutex<(isOpen: Bool, waiting: [@Sendable () -> Void])>((false, []))

    fileprivate func whenOpen(_ action: @escaping @Sendable () -> Void) {
        let isOpen = state.withLock { state in
            if !state.isOpen { state.waiting.append(action) }
            return state.isOpen
        }
        if isOpen { action() }
    }

    func open() {
        let waiting = state.withLock { state in
            defer { state = (true, []) }
            return state.waiting
        }
        waiting.forEach { $0() }
    }

    func wait() async { await withCheckedContinuation { waiting in whenOpen { waiting.resume() } } }
}

final class StubProtocol: URLProtocol, @unchecked Sendable {
    static let header = "X-Stub-Server"
    static let servers = Mutex<[String: StubServer]>([:])
    private let stopped = Mutex(false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { stopped.withLock { $0 = true } }

    override func startLoading() {
        let id = request.value(forHTTPHeaderField: Self.header) ?? ""
        guard let server = Self.servers.withLock({ $0[id] }), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        server.verbs.withLock { $0.append(request.httpMethod ?? "GET") }
        if let stream = request.httpBodyStream {
            stream.open()
            var body = Data(), buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
            stream.close()
            server.sent.withLock { $0.append(String(decoding: body, as: UTF8.self)) }
        }
        let reply = server.reply(to: url)
        if let gate = reply.gate {
            gate.whenOpen { [self] in finish(reply) }
        } else if reply.delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + reply.delay) { [self] in finish(reply) }
        } else {
            finish(reply)
        }
    }

    private func finish(_ reply: StubServer.Reply) {
        guard !stopped.withLock({ $0 }) else { return }
        if let failure = reply.failure {
            client?.urlProtocol(self, didFailWithError: URLError(failure))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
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
/// El plazo son vueltas y no segundos, y cada una pasa por la cola de lo menos urgente, donde trabaja la sincronización:
/// con el Mac ocupado tardan más las dos cosas a la vez. Con el Mac libre, unos cinco segundos.
func eventually(turns: Int = 500, _ condition: @Sendable () async -> Bool) async -> Bool {
    for _ in 0..<turns {
        if await condition() { return true }
        await turn()
    }
    return await condition()
}

private func turn() async {
    try? await Task.sleep(for: .milliseconds(10))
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

    var title: String {
        switch self {
        case .shelves(let title, _), .grid(let title, _), .tracks(let title, _), .placeholder(let title, _): title
        case .detail(let header, _, _): header.title
        case .artist(let header, _): header.name
        }
    }
}
