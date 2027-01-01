import Foundation
import Lyrics
import MusicAPI
@testable import PrestoUI
import Store
import Testing

@testable import AppCore

/// Respuesta de letra con texto inventado.
private func lyricsBody(_ text: String = "uno dos") -> StubServer.Reply {
    let ttml = """
    <tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal" itunes:timing="Line">\
    <body><div><p begin="1.000" end="2.000">\(text)</p></div></body></tt>
    """
    return .json(["data": [["id": "1", "type": "syllable-lyrics", "attributes": ["ttml": ttml]]]])
}

private let notFound = StubServer.Reply(status: 404, body: Data(#"{"errors":[{"code":"40400"}]}"#.utf8))

private let syllablesPath = "/v1/catalog/es/songs/11/syllable-lyrics"
private let plainPath = "/v1/catalog/es/songs/11/lyrics"
private let relationPath = "/v1/me/library/songs/i.abc/catalog"

private func text(_ result: LyricsRepository.Result?) -> String? {
    switch result {
    case .lyrics(let lyrics): lyrics.lines.map(\.text).joined(separator: "|")
    case .some(.none): "(sin letra)"
    case nil: nil
    }
}

@MainActor
private func makeRepository(_ server: StubServer, store: LocalStore, local: [String: String] = [:], context: APIContext? = testContext) -> LyricsRepository {
    if let context { try? store.state.set(context, for: .apiContext) }
    let access = APIAccess(state: store.state) { makeClient(server, context: $0) }
    return LyricsRepository(access: access, cache: store.responses) { local[$0] }
}

/// Guarda una respuesta como si se hubiera pedido hace tiempo.
private func age(_ store: LocalStore, _ path: String, days: Double, body: Data) async throws {
    let song = path.split(separator: "/").dropLast().last.map(String.init) ?? ""
    let key = RawRequest(.syllableLyrics(songID: song, language: testContext.language), context: testContext).cacheKey
    try await store.responses.store(body, forKey: key, fetchedAt: Date(timeIntervalSinceNow: -days * 86400))
}

@Suite("Identificador de la letra")
struct LyricsSongIDTests {
    @Test("Catálogo, playlist, biblioteca y lo que no puede tener letra")
    func forms() {
        #expect(LyricsSongID(trackIDs: ["123", "a.123"]) == .catalog("123"))
        #expect(LyricsSongID(trackIDs: ["a.456"]) == .catalog("456"))
        #expect(LyricsSongID(trackIDs: ["i.abc"]) == .library("i.abc"))
        // Una canción de la biblioteca que ya trae su número de catálogo no necesita la relación.
        #expect(LyricsSongID(trackIDs: ["i.abc", "789"]) == .catalog("789"))
        #expect(LyricsSongID(trackIDs: []) == nil)
        #expect(LyricsSongID(trackIDs: ["ra.u-1"]) == nil)
        #expect(LyricsSongID(trackIDs: ["a."]) == nil)
        #expect(LyricsSongID(trackIDs: ["١٢"]) == nil)
    }
}

@MainActor
@Suite("Petición y caché de letras")
struct LyricsRepositoryTests {
    let store = LocalStore.inMemory()

    @Test("La primera vez pide por sílabas; después sale de la caché sin red")
    func hitAndMiss() async throws {
        let server = StubServer { _, _ in lyricsBody() }
        let repository = makeRepository(server, store: store)
        #expect(repository.cached(.catalog("11")) == nil)
        #expect(text(try await repository.load(.catalog("11"))) == "uno dos")
        #expect(text(repository.cached(.catalog("11"))) == "uno dos")
        // Otro repositorio con la misma base de datos, como tras cerrar y abrir la app.
        #expect(text(makeRepository(server, store: store).cached(.catalog("11"))) == "uno dos")
        #expect(server.received.map(\.path) == [syllablesPath])
    }

    @Test("Sin letra por sílabas se pide la simple y se guarda como la de la canción")
    func plainFallback() async throws {
        let server = StubServer { url, _ in url.path == syllablesPath ? notFound : lyricsBody("tres") }
        let repository = makeRepository(server, store: store)
        #expect(text(try await repository.load(.catalog("11"))) == "tres")
        #expect(text(repository.cached(.catalog("11"))) == "tres")
        #expect(server.received.map(\.path) == [syllablesPath, plainPath])
    }

    @Test("Pide también la traducción a su idioma y la pronunciación en su alfabeto")
    func localizations() async throws {
        let server = StubServer { _, _ in lyricsBody() }
        _ = try await makeRepository(server, store: store).load(.catalog("11"))
        let items = URLComponents(url: try #require(server.received.first), resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(items.map { ($0.name, $0.value) }, uniquingKeysWith: { $1 })
        #expect(query["extend"] == "ttmlLocalizations" && query["l[lyrics]"] == testContext.language && query["l[script]"] == "en-Latn", "\(query)")
    }

    @Test("Si no se admite pedir la traducción, la letra llega sin ella")
    func rejectedLocalizations() async throws {
        let server = StubServer { url, _ in url.query()?.contains("ttmlLocalizations") == true ? StubServer.Reply(status: 400) : lyricsBody() }
        let repository = makeRepository(server, store: store)
        #expect(text(try await repository.load(.catalog("11"))) == "uno dos")
        #expect(text(repository.cached(.catalog("11"))) == "uno dos")
        #expect(server.received.map(\.path) == [syllablesPath, syllablesPath])
    }

    @Test("Que no hay letra también se recuerda")
    func absent() async throws {
        let server = StubServer { _, _ in notFound }
        let repository = makeRepository(server, store: store)
        #expect(text(try await repository.load(.catalog("11"))) == "(sin letra)")
        #expect(text(repository.cached(.catalog("11"))) == "(sin letra)")
        #expect(server.received.count == 2)
    }

    @Test("La letra caduca mucho más tarde que la falta de letra")
    func expiry() async throws {
        let server = StubServer { _, _ in lyricsBody("nueva") }
        let repository = makeRepository(server, store: store)
        try await age(store, syllablesPath, days: 30, body: lyricsBody("guardada").body)
        #expect(text(repository.cached(.catalog("11"))) == "guardada")
        try await age(store, syllablesPath, days: -0.001, body: Data(#"{"data":[]}"#.utf8))
        #expect(text(repository.cached(.catalog("11"))) == "(sin letra)")

        let other = LocalStore.inMemory()
        try await age(other, syllablesPath, days: 8, body: Data(#"{"data":[]}"#.utf8))
        #expect(makeRepository(server, store: other).cached(.catalog("11")) == nil)
        try await age(other, "/v1/catalog/es/songs/12/syllable-lyrics", days: 100, body: lyricsBody().body)
        #expect(makeRepository(server, store: other).cached(.catalog("12")) == nil)
        #expect(server.received.isEmpty)
    }

    @Test("Sin red vale una copia caducada; sin copia, falla y no se recuerda")
    func offline() async throws {
        let server = StubServer { _, _ in .offline }
        let repository = makeRepository(server, store: store)
        await #expect(throws: MusicAPIError.self) { _ = try await repository.load(.catalog("11")) }
        #expect(repository.cached(.catalog("11")) == nil)
        try await age(store, syllablesPath, days: 200, body: lyricsBody("vieja").body)
        #expect(text(try await repository.load(.catalog("11"))) == "vieja")
    }

    @Test("Un error del servidor o una respuesta ilegible no se guardan como «sin letra»")
    func failures() async throws {
        let server = StubServer { _, previous in previous == 0 ? StubServer.Reply(status: 500) : lyricsBody("<roto") }
        let repository = makeRepository(server, store: store)
        await #expect(throws: MusicAPIError.self) { _ = try await repository.load(.catalog("11")) }
        await #expect(throws: MusicAPIError.self) { _ = try await repository.load(.catalog("11")) }
        #expect(repository.cached(.catalog("11")) == nil)
    }

    @Test("Si la cuenta se borra mientras la letra llega, no se guarda")
    func lateForAnotherAccount() async throws {
        let store = LocalStore.inMemory(), done = DispatchSemaphore(value: 0)
        let server = StubServer { _, _ in
            // El borrado de la cuenta ocurre con la respuesta todavía de camino.
            Task.detached { _ = try? await store.responses.removeAll(withPrefix: "/v1/me/"); done.signal() }
            done.wait()
            return lyricsBody()
        }
        let repository = makeRepository(server, store: store)
        #expect(text(try await repository.load(.catalog("11"))) == "uno dos")
        #expect(repository.cached(.catalog("11")) == nil)
    }

    @Test("Si la cuenta se borra mientras llega el número de catálogo, tampoco se guarda")
    func lateRelationForAnotherAccount() async throws {
        let store = LocalStore.inMemory(), done = DispatchSemaphore(value: 0)
        let server = StubServer { url, _ in
            guard url.path == relationPath else { return lyricsBody() }
            Task.detached { _ = try? await store.responses.removeAll(withPrefix: "/v1/me/"); done.signal() }
            done.wait()
            return .json(Sample.page([Sample.song("11", library: false)]))
        }
        let repository = makeRepository(server, store: store)
        #expect(text(try await repository.load(.library("i.abc"))) == "uno dos")
        let relation = RawRequest(.librarySongCatalog(id: "i.abc"), context: testContext).cacheKey
        #expect(try store.responses.response(forKey: relation) == nil)
        // La letra se ha pedido después de borrar: esa sí.
        #expect(text(repository.cached(.catalog("11"))) == "uno dos")
    }

    @Test("Una canción de la biblioteca: primero su número de catálogo, una sola vez")
    func libraryRelation() async throws {
        let server = StubServer { url, _ in
            url.path == relationPath ? .json(Sample.page([Sample.song("11", library: false)])) : lyricsBody()
        }
        let repository = makeRepository(server, store: store)
        #expect(repository.cached(.library("i.abc")) == nil)
        #expect(text(try await repository.load(.library("i.abc"))) == "uno dos")
        #expect(text(repository.cached(.library("i.abc"))) == "uno dos")
        #expect(server.received.map(\.path) == [relationPath, syllablesPath])
    }

    @Test("Si la biblioteca local ya sabe el número de catálogo, no se pregunta")
    func localCatalogID() async throws {
        let server = StubServer { _, _ in lyricsBody() }
        let repository = makeRepository(server, store: store, local: ["i.abc": "11"])
        #expect(text(try await repository.load(.library("i.abc"))) == "uno dos")
        #expect(text(repository.cached(.library("i.abc"))) == "uno dos")
        #expect(server.received.map(\.path) == [syllablesPath])
    }

    @Test("Una canción que no está en el catálogo se queda sin letra, y se recuerda", arguments: [true, false])
    func notInCatalog(missing: Bool) async throws {
        let server = StubServer { _, _ in missing ? notFound : .json(Sample.page([])) }
        let repository = makeRepository(server, store: store)
        #expect(text(try await repository.load(.library("i.abc"))) == "(sin letra)")
        #expect(text(repository.cached(.library("i.abc"))) == "(sin letra)")
        #expect(server.received.map(\.path) == [relationPath])
    }
}

@MainActor
@Suite("Servicio de la letra")
struct LyricsServiceTests {
    let store = LocalStore.inMemory()
    let bar = PlayerBarModel()

    /// Barra, servicio y acciones unidos como en la app, sin motor.
    private func connect(_ server: StubServer) -> LyricsService {
        let service = LyricsService(bar: bar, repository: makeRepository(server, store: store))
        bar.actions.showLyrics = { service.show() }
        bar.actions.hideLyrics = { service.hide() }
        return service
    }

    private func song(_ entry: String, _ ids: [String], loading: Bool = false, live: Bool = false) -> NowPlaying {
        NowPlaying(id: entry, trackIDs: ids, title: "t", artist: "a", isPlaying: true, isLoading: loading, duration: 100, isLive: live)
    }

    private var shown: String {
        switch bar.lyrics.state {
        case .loading: "cargando"
        case .unavailable: "sin letra"
        case .failed: "error"
        case .ready(let lyrics): lyrics.lines.map(\.text).joined()
        }
    }

    private func settle(_ condition: () -> Bool) async {
        _ = await eventuallyOnMain(condition)
    }

    private func open() { bar.setLyricsPresented(true) }

    @Test("Con el panel cerrado no se pide nada, suene lo que suene")
    func closed() async {
        let server = StubServer { _, _ in lyricsBody() }
        let service = connect(server)
        bar.nowPlaying = song("1", ["11"])
        bar.nowPlaying = song("2", ["12"])
        #expect(bar.lyrics.entryID == nil)
        // Al abrirlo se pide la que suena. De las de antes no se había pedido nada, o estaría aquí.
        open()
        await settle { shown == "uno dos" }
        #expect(server.received.map(\.path) == ["/v1/catalog/es/songs/12/syllable-lyrics"])
        _ = service
    }

    @Test("Al abrirlo la pide; al cambiar de canción pide la siguiente; la repetida no")
    func follows() async {
        let server = StubServer { url, _ in lyricsBody(url.path.contains("/11/") ? "once" : "doce") }
        _ = connect(server)
        bar.nowPlaying = song("1", ["11"])
        open()
        #expect(shown == "cargando" && bar.lyrics.entryID == "1")
        await settle { shown == "once" }
        #expect(shown == "once")
        // Pausar no cuenta como cambio de canción.
        bar.nowPlaying?.isPlaying = false
        #expect(server.received.count == 1)

        bar.nowPlaying = song("2", ["12"])
        #expect(shown == "once", "mientras se mira si está guardada se queda la de antes")
        await settle { shown == "doce" }
        #expect(shown == "doce")
        // Guardada, sin pasar por «cargando».
        bar.nowPlaying = song("3", ["11"])
        #expect(shown == "doce")
        // La misma canción en otra entrada de la cola no la vuelve a pedir.
        bar.nowPlaying = song("4", ["11"])
        await settle { shown != "doce" }
        #expect(shown == "once" && bar.lyrics.entryID == "4")
        #expect(server.received.count == 2)
    }

    @Test("La respuesta de una canción que ya no suena no se pinta")
    func late() async {
        let held = Gate()
        let server = StubServer { url, _ in
            var reply = lyricsBody(url.path.contains("/11/") ? "once" : "doce")
            if url.path.contains("/11/") { reply.gate = held }
            return reply
        }
        _ = connect(server)
        bar.nowPlaying = song("1", ["11"])
        open()
        await settle { server.received.count == 1 }
        bar.nowPlaying = song("2", ["12"])
        await settle { shown == "doce" }
        held.open()
        await settle { server.received.allSatisfy { server.hasSettled($0.path) } }
        await drain()
        #expect(shown == "doce" && bar.lyrics.entryID == "2")
    }

    @Test("Cerrar el panel suelta la letra y lo que llegue después se ignora")
    func close() async {
        let held = Gate()
        let server = StubServer { _, _ in
            var reply = lyricsBody()
            reply.gate = held
            return reply
        }
        _ = connect(server)
        bar.nowPlaying = song("1", ["11"])
        open()
        await settle { server.received.count == 1 }
        bar.setLyricsPresented(false)
        held.open()
        await settle { server.received.allSatisfy { server.hasSettled($0.path) } }
        await drain()
        #expect(shown == "cargando" && bar.lyrics.entryID == nil)
        // Al volver a abrirlo, funciona.
        open()
        await settle { shown == "uno dos" }
        #expect(shown == "uno dos")
    }

    @Test("Un error se enseña y reintentar vuelve a pedir")
    func retry() async {
        let server = StubServer { _, previous in previous == 0 ? StubServer.Reply(status: 500) : lyricsBody() }
        _ = connect(server)
        bar.nowPlaying = song("1", ["11"])
        open()
        await settle { shown == "error" }
        #expect(shown == "error")
        bar.actions.showLyrics?()
        #expect(shown == "cargando")
        await settle { shown == "uno dos" }
        #expect(shown == "uno dos")
    }

    @Test("Si se busca y no hay, el botón se apaga para esa canción; si falla la red, no")
    func learnsThereAreNone() async {
        let server = StubServer { url, _ in url.path.contains("/11/") ? notFound : .offline }
        _ = connect(server)
        bar.nowPlaying = song("1", ["11"])
        open()
        await settle { shown == "sin letra" }
        #expect(bar.nowPlaying?.hasLyrics == false)
        // La misma canción, otra vez en la cola.
        bar.nowPlaying = song("2", ["11"])
        #expect(bar.nowPlaying?.hasLyrics == false)
        bar.nowPlaying = song("3", ["12"])
        await settle { shown == "error" }
        #expect(shown == "error" && bar.nowPlaying?.hasLyrics == nil)
    }

    @Test("Emisoras y silencio no tienen letra; una tarjeta cargando espera a su canción")
    func withoutSong() async {
        let server = StubServer { _, _ in lyricsBody() }
        _ = connect(server)
        open()
        #expect(shown == "sin letra")
        bar.nowPlaying = song("card:1", [], loading: true)
        #expect(shown == "cargando")
        bar.nowPlaying = song("radio", ["ra.1"], live: true)
        #expect(shown == "sin letra")
        #expect(server.received.isEmpty)
        bar.nowPlaying = song("card:2", [], loading: true)
        bar.nowPlaying = song("7", ["11"])
        await settle { shown == "uno dos" }
        #expect(shown == "uno dos")
    }
}
