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

    @Test func anArtistUsesItsIdentifier() throws {
        let response = try MusicAPIDecoder.decode(Page<Artist>.self, from: try fixture("artist-detail"))
        let artist = try #require(response.data.first)
        guard case .artist(let header, _) = DisplayMapper.artist(artist) else { Issue.record("sin cabecera"); return }
        #expect(header.motion == MotionSource(kind: .artist, id: artist.id))
    }
}
