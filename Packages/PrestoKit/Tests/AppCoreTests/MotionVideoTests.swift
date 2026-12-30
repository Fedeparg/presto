import Foundation
import MusicAPI
import PrestoUI
import Store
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

    @Test("Sin red vale la copia caducada, y un fallo no se guarda")
    func offline() async throws {
        let videos = try repository(StubServer { _, _ in .offline })
        #expect(await videos.video(for: album) == nil)
        try await save(reply(), hoursAgo: 24 * 30)
        #expect(await videos.video(for: album) != nil)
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

    /// En cualquier fila, también si está guardada en la biblioteca.
    @Test func onlyMixesAnimateTheirCards() throws {
        func motion(_ id: String, globalID: String? = nil) throws -> MotionSource? {
            var resource = Sample.playlist(id)
            if let globalID { resource["attributes"] = ["name": "x", "canEdit": false, "playParams": ["id": id, "kind": "playlist", "isLibrary": true, "globalId": globalID]] }
            if !id.hasPrefix("p.") { resource["type"] = "playlists" }
            return DisplayMapper.card(.playlist(try Sample.decode(Playlist.self, resource)))?.motion
        }
        let mix = MotionSource(kind: .playlist, id: "pl.pm-1")
        #expect(try motion("pl.pm-1") == mix)
        #expect(try motion("p.1", globalID: "pl.pm-1") == mix)
        #expect(try motion("pl.1") == nil && motion("p.1") == nil && motion("p.1", globalID: "pl.u-1") == nil)
    }

    @Test func aSavedMixAnimatesInTheLibraryToo() async throws {
        let store = LocalStore.inMemory()
        try await store.library.write { _ = try $0.save([LibraryPlaylistRecord(id: "p.1", name: "Mezcla", catalogID: "pl.pm-1"), LibraryPlaylistRecord(id: "p.2", name: "Otra", catalogID: "pl.2")]) }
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
