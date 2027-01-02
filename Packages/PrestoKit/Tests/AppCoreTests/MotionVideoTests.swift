import Foundation
import MusicAPI
import PrestoUI
import Store
import Synchronization
import Testing
@testable import AppCore

private let path = "/v1/catalog/es/albums/1"

private func reply(video: String? = "https://example.com/a.m3u8") -> StubServer.Reply {
    .json(["data": [["id": "1", "type": "albums", "attributes": video.map { ["editorialVideo": ["motionDetailSquare": ["video": $0]]] } ?? [:]]]])
}

@MainActor
@Suite("Vídeo de una carátula")
struct MotionVideoRepositoryTests {
    let store = LocalStore.inMemory()
    let album = MotionSource(kind: .album, id: "1")

    private func repository(_ server: StubServer) throws -> MotionVideoRepository {
        try store.state.set(testContext, for: .apiContext)
        return MotionVideoRepository(access: APIAccess(state: store.state) { makeClient(server, context: $0) }, cache: store.responses)
    }

    /// Como si la respuesta se hubiera guardado hace tiempo.
    private func save(_ reply: StubServer.Reply, hoursAgo: Double) async throws {
        let key = APIRequest.editorialVideos(.albums, id: "1").resolved(storefront: "es", language: "en-GB").cacheKey
        try await store.responses.store(reply.body, forKey: key, fetchedAt: Date(timeIntervalSinceNow: -hoursAgo * 3600))
    }

    @Test("Se pregunta una vez y después sale de la caché")
    func cached() async throws {
        let server = StubServer { _, _ in reply() }
        let videos = try repository(server)
        #expect(await videos.video(for: album)?.absoluteString == "https://example.com/a.m3u8")
        #expect(await videos.video(for: album) != nil)
        #expect(server.received.map(\.path) == [path] && server.methods == ["GET"])
    }

    @Test("Que no tenga también se recuerda, un día")
    func absent() async throws {
        let server = StubServer { _, _ in reply(video: nil) }
        let videos = try repository(server)
        // Lo que se supo ayer ya no vale: se vuelve a preguntar.
        try await save(reply(video: nil), hoursAgo: 25)
        #expect(await videos.video(for: album) == nil)
        #expect(server.received.count == 1)
        #expect(await videos.video(for: album) == nil)
        #expect(server.received.count == 1)
    }

    @Test("La respuesta con vídeo vale una semana")
    func keptForAWeek() async throws {
        let server = StubServer { _, _ in reply() }
        try await save(reply(), hoursAgo: 24 * 6)
        #expect(try await repository(server).video(for: album) != nil)
        #expect(server.received.isEmpty)
    }

    @Test("Uno que ya no existe es uno sin vídeo")
    func missing() async throws {
        let server = StubServer { _, _ in StubServer.Reply(status: 404, body: Data(#"{"errors":[]}"#.utf8)) }
        let videos = try repository(server)
        #expect(await videos.video(for: album) == nil)
        #expect(await videos.video(for: album) == nil)
        #expect(server.received.count == 1)
    }

    @Test("Una tarjeta vertical usa el vídeo vertical y, si no lo hay, el de la cabecera, con la misma respuesta")
    func tall() async throws {
        for (names, expected) in [(["motionDetailSquare", "motionTallVideo3x4"], "motionTallVideo3x4"), (["motionDetailSquare"], "motionDetailSquare")] {
            let slots = Dictionary(uniqueKeysWithValues: names.map { ($0, ["video": "https://example.com/\($0).m3u8"]) })
            let answer = StubServer.Reply.json(["data": [["id": "pl.pm-1", "type": "playlists", "attributes": ["editorialVideo": slots]]]])
            let server = StubServer { _, _ in answer }
            let store = LocalStore.inMemory()
            try store.state.set(testContext, for: .apiContext)
            let videos = MotionVideoRepository(access: APIAccess(state: store.state) { makeClient(server, context: $0) }, cache: store.responses)
            #expect(await videos.video(for: MotionSource(kind: .playlist, id: "pl.pm-1", isTall: true))?.lastPathComponent == expected + ".m3u8")
            #expect(await videos.video(for: MotionSource(kind: .playlist, id: "pl.pm-1"))?.lastPathComponent == "motionDetailSquare.m3u8")
            #expect(server.received.count == 1)
        }
    }

    @Test("A large card of Home moves only with the video made for a vertical card, a station too")
    func onlyTheTallOne() async throws {
        for (type, kind, names, expected) in [
            ("stations", MotionSource.Kind.station, ["motionDetailSquare", "motionTallVideo3x4"], "motionTallVideo3x4.m3u8"),
            ("playlists", .playlist, ["motionDetailSquare", "motionSquareVideo1x1", "motionDetailTall"], nil),
        ] as [(String, MotionSource.Kind, [String], String?)] {
            let slots = Dictionary(uniqueKeysWithValues: names.map { ($0, ["video": "https://example.com/\($0).m3u8"]) })
            let answer = StubServer.Reply.json(["data": [["id": "x.1", "type": type, "attributes": ["editorialVideo": slots]]]])
            let server = StubServer { _, _ in answer }
            let store = LocalStore.inMemory()
            try store.state.set(testContext, for: .apiContext)
            let videos = MotionVideoRepository(access: APIAccess(state: store.state) { makeClient(server, context: $0) }, cache: store.responses)
            var source = MotionSource(kind: kind, id: "x.1", isTall: true)
            source.needsTallVideo = true
            #expect(await videos.video(for: source)?.lastPathComponent == expected)
            #expect(server.received.map(\.path) == ["/v1/catalog/es/\(type)/x.1"])
        }
    }

    @Test("Sin red vale la copia caducada, y un fallo no se guarda")
    func offline() async throws {
        let videos = try repository(StubServer { _, _ in .offline })
        #expect(await videos.video(for: album) == nil)
        try await save(reply(), hoursAgo: 24 * 30)
        #expect(await videos.video(for: album) != nil)
    }

    // MARK: Varias a la vez

    /// Como Apple: solo devuelve los que tienen vídeo, y los impares no lo tienen.
    private nonisolated static func batch(_ url: URL) -> StubServer.Reply {
        let ids = identifiers(url), type = url.lastPathComponent
        let data = ids.filter { Int($0.filter(\.isNumber))! % 2 == 0 }.map { id -> [String: Any] in
            ["id": id, "type": type, "attributes": ["editorialVideo": ["motionDetailSquare": ["video": "https://example.com/\(type)-\(id).m3u8"]]]]
        }
        return .json(["data": data])
    }

    private nonisolated static func identifiers(_ url: URL) -> [String] {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "ids" }?.value?.components(separatedBy: ",") ?? []
    }

    @Test("Los álbumes y las playlists se preguntan a la vez")
    func kindsTogether() async throws {
        let gate = Gate()
        let server = StubServer { url, _ in
            var reply = Self.batch(url)
            reply.gate = gate
            return reply
        }
        let videos = try repository(server)
        async let found = ask(videos, [MotionSource(kind: .album, id: "2"), MotionSource(kind: .album, id: "4"), MotionSource(kind: .playlist, id: "pl.2"), MotionSource(kind: .playlist, id: "pl.4")])
        #expect(await eventuallyOnMain { server.received.count == 2 })
        gate.open()
        #expect(await found.values.allSatisfy { $0 != nil })
        #expect(server.received.count == 2)
    }

    private func ask(_ videos: MotionVideoRepository, _ sources: [MotionSource]) async -> [String: String?] {
        let tasks = sources.map { source in (source.id, Task { await videos.video(for: source)?.lastPathComponent }) }
        var found: [String: String?] = [:]
        for (id, task) in tasks { found[id] = .some(await task.value) }
        return found
    }

    @Test("Las de una página van juntas: una petición para los álbumes y otra para las playlists")
    func together() async throws {
        let server = StubServer { url, _ in Self.batch(url) }
        let sources = (1...4).map { MotionSource(kind: .album, id: "\($0)") } + [1, 2].map { MotionSource(kind: .playlist, id: "pl.\($0)") }
        let videos = try repository(server)
        // La misma carátula puede estar en dos filas.
        let found = await ask(videos, sources + [sources[1]])
        #expect(found == ["1": nil, "2": "albums-2.m3u8", "3": nil, "4": "albums-4.m3u8", "pl.1": nil, "pl.2": "playlists-pl.2.m3u8"])
        #expect(Set(server.received.map(\.path)) == ["/v1/catalog/es/albums", "/v1/catalog/es/playlists"] && server.received.count == 2)
        #expect(server.received.map { Self.identifiers($0).count }.sorted() == [2, 4])
        // Al volver, ni con la app recién abierta se vuelve a preguntar; y vale también para su página.
        await videos.saving?.value
        #expect(await ask(videos, sources) == found)
        #expect(await ask(try repository(server), sources) == found)
        #expect(await (try repository(server)).video(for: sources[1]) != nil)
        #expect(server.received.count == 2)
    }

    @Test("Nunca más de cien por petición")
    func chunks() async throws {
        let server = StubServer { url, _ in Self.batch(url) }
        let found = await ask(try repository(server), (0..<250).map { MotionSource(kind: .album, id: "\($0)") })
        #expect(server.received.map { Self.identifiers($0).count } == [100, 100, 50])
        #expect(found.count == 250 && found.values.count { $0 != nil } == 125)
    }

    @Test("Una página que ya no se mira no corta la consulta: lo que llegue queda guardado")
    func late() async throws {
        let server = StubServer { url, _ in
            var reply = Self.batch(url)
            reply.delay = 0.2
            return reply
        }
        let videos = try repository(server), sources = [2, 4].map { MotionSource(kind: .album, id: "\($0)") }
        let tasks = sources.map { source in Task { await videos.video(for: source) } }
        while server.received.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        for task in tasks { task.cancel() }
        // Quien pregunta mientras tanto por una de ellas espera a la misma respuesta.
        #expect(await videos.video(for: sources[0]) != nil)
        #expect(await videos.video(for: sources[1]) != nil)
        #expect(server.received.count == 1)
    }

    @Test("Sin red o sin sesión se quedan fijas y no se insiste hasta pasado un rato")
    func failuresAreNotRetriedInALoop() async throws {
        for failure in [StubServer.Reply.offline, StubServer.Reply(status: 401, body: Data("{}".utf8)), StubServer.Reply(body: Data("no es JSON".utf8))] {
            let isBroken = Mutex(true)
            let server = StubServer { url, _ in isBroken.withLock { $0 } ? failure : Self.batch(url) }
            try store.state.set(testContext, for: .apiContext)
            let access = APIAccess(state: store.state) { makeClient(server, context: $0) }
            // Con tiempo de sobra: lo que tarde la prueba no debe contar.
            let videos = MotionVideoRepository(access: access, cache: store.responses, retryDelay: .seconds(600))
            let sources = [2, 4].map { MotionSource(kind: .album, id: "\($0)") }
            #expect(await ask(videos, sources) == ["2": nil, "4": nil])
            let asked = server.received.count
            for _ in 0..<3 { #expect(await ask(videos, sources) == ["2": nil, "4": nil]) }
            #expect(server.received.count == asked)
            // Pasado el rato se vuelve a preguntar, y el fallo no se ha guardado como «no tiene».
            let patient = MotionVideoRepository(access: access, cache: store.responses, retryDelay: .zero)
            #expect(await ask(patient, sources) == ["2": nil, "4": nil])
            isBroken.withLock { $0 = false }
            #expect(await ask(patient, sources) == ["2": "albums-2.m3u8", "4": "albums-4.m3u8"])
            await patient.saving?.value
            try await store.responses.removeAll()
        }
    }

    @Test func whatFailsForOneTypeDoesNotSilenceTheOthers() async throws {
        let server = StubServer { url, _ in url.path().contains("stations") ? StubServer.Reply(status: 400, body: Data("{}".utf8)) : Self.batch(url) }
        try store.state.set(testContext, for: .apiContext)
        let videos = MotionVideoRepository(access: APIAccess(state: store.state) { makeClient(server, context: $0) }, cache: store.responses, retryDelay: .seconds(600))
        #expect(await videos.video(for: MotionSource(kind: .station, id: "ra.1")) == nil)
        #expect(await ask(videos, [2, 4].map { MotionSource(kind: .album, id: "\($0)") }) == ["2": "albums-2.m3u8", "4": "albums-4.m3u8"])
        await videos.saving?.value
    }

    @Test("Las playlists de la gente y lo que no está en el catálogo no se preguntan")
    func notWorthAsking() {
        #expect(MotionSource(.playlist, catalogID: "pl.u-abc") == nil)
        #expect(MotionSource(.album, catalogID: nil) == nil)
        #expect(MotionSource(.album, catalogID: "") == nil)
        // Las mezclas personales sí tienen.
        #expect(MotionSource(.playlist, catalogID: "pl.pm-abc") != nil)
    }
}

@Suite("De dónde saca la carátula animada cada página")
struct MotionSourceMappingTests {
    private func header(_ content: PageContent) throws -> DetailHeader {
        guard case .detail(let header, _, _) = content else { throw CocoaError(.coderInvalidValue) }
        return header
    }

    @Test func aCatalogAlbumUsesItsOwnIdentifier() throws {
        let album = try Sample.decode(Album.self, Sample.album("1", library: false))
        #expect(try header(DisplayMapper.album(album, tracks: [])).motion == MotionSource(kind: .album, id: "1"))
    }

    @Test func aLibraryAlbumUsesTheOneFromTheCatalog() throws {
        let linked = try Sample.decode(Album.self, Sample.album("l.1", relationships: ["catalog": Sample.page([Sample.album("9", library: false)])]))
        #expect(try header(DisplayMapper.album(linked, tracks: [])).motion == MotionSource(kind: .album, id: "9"))
        let alone = try Sample.decode(Album.self, Sample.album("l.1"))
        #expect(try header(DisplayMapper.album(alone, tracks: [])).motion == nil)
    }

    @Test func aPlaylistCreatedByTheUserHasNone() throws {
        let playlist = try Sample.decode(Playlist.self, Sample.playlist("p.1"))
        #expect(try header(DisplayMapper.playlist(playlist, tracks: [])).motion == nil)
    }

    /// En cualquier fila, también si está guardada en la biblioteca. Las de la gente nunca tienen vídeo.
    @Test func playlistCardsUseTheCatalogIdentifier() throws {
        func motion(_ id: String, globalID: String? = nil) throws -> MotionSource? {
            var resource = Sample.playlist(id)
            if let globalID { resource["attributes"] = ["name": "x", "canEdit": false, "playParams": ["id": id, "kind": "playlist", "isLibrary": true, "globalId": globalID]] }
            if !id.hasPrefix("p.") { resource["type"] = "playlists" }
            return DisplayMapper.card(.playlist(try Sample.decode(Playlist.self, resource)))?.motion
        }
        let mix = MotionSource(kind: .playlist, id: "pl.pm-1")
        #expect(try motion("pl.pm-1") == mix)
        #expect(try motion("p.1", globalID: "pl.pm-1") == mix)
        #expect(try motion("pl.1") == MotionSource(kind: .playlist, id: "pl.1"))
        #expect(try motion("p.1") == nil && motion("p.1", globalID: "pl.u-1") == nil)
    }

    /// Como en Música: la de un álbum solo se mueve con el álbum abierto.
    @Test func albumCardsStayStill() async throws {
        func card(_ album: [String: Any]) throws -> MediaCard { try #require(DisplayMapper.card(.album(try Sample.decode(Album.self, album)))) }
        #expect(try card(Sample.album("1", library: false)).motion == nil)
        #expect(try card(Sample.album("l.1", relationships: ["catalog": Sample.page([Sample.album("9", library: false)])])).motion == nil)

        let store = LocalStore.inMemory()
        try await store.library.write { _ = try $0.save([LibraryAlbumRecord(id: "l.1", title: "Disco", artist: "Alguien", catalogID: "9")]) }
        #expect(LibraryMapper.card(try #require(try store.library.album(id: "l.1"))).motion == nil)
    }

    @Test func savedPlaylistsAnimateInTheLibraryToo() async throws {
        let store = LocalStore.inMemory()
        try await store.library.write { _ = try $0.save([LibraryPlaylistRecord(id: "p.1", name: "Mezcla", catalogID: "pl.pm-1"), LibraryPlaylistRecord(id: "p.2", name: "Propia", catalogID: nil)]) }
        #expect(LibraryMapper.card(try #require(try store.library.playlist(id: "p.1"))).motion == MotionSource(kind: .playlist, id: "pl.pm-1"))
        #expect(LibraryMapper.card(try #require(try store.library.playlist(id: "p.2"))).motion == nil)
    }

    @Test func anArtistUsesItsIdentifier() throws {
        let response = try MusicAPIDecoder.decode(Page<Artist>.self, from: try fixture("artist-detail"))
        let artist = try #require(response.data.first)
        guard case .artist(let header, _) = DisplayMapper.artist(artist) else { Issue.record("sin cabecera"); return }
        #expect(header.motion == MotionSource(kind: .artist, id: artist.id))
    }
}
