import Foundation
import MusicAPI
import PrestoUI
import Store
import Testing
@testable import AppCore

/// Secciones de la barra lateral que dependen de la cuenta. Todos los datos son inventados.
@Suite struct SidebarPlaylistMappingTests {
    @Test func eachPlaylistCarriesItsThumbnailIfItHasOne() throws {
        var withArtwork = Sample.playlist("p.1", name: "Con carátula")
        var attributes = withArtwork["attributes"] as! [String: Any]
        attributes["artwork"] = Sample.artwork("p1")
        withArtwork["attributes"] = attributes
        let answers = [
            "p.playlistsroot": Sample.page([withArtwork, Sample.playlist("p.2", name: "Vacía"), Sample.folder("f.1", name: "Carpeta")]),
            "f.1": Sample.page([withArtwork]),
        ]
        let (playlists, _) = try run(SidebarRecipe()) { key in
            answers.first { key.contains($0.key) }.map { Sample.data($0.value) }
        }
        let tree = try #require(playlists)
        #expect(tree.map(\.name) == ["Con carátula", "Vacía", "Carpeta"])
        #expect(tree[0].artwork?.urlTemplate == "https://example.com/p1/{w}x{h}bb.jpg")
        #expect(tree[1].artwork == nil)
        #expect(tree[2].artwork == nil)
        #expect(tree[2].children.first?.artwork == tree[0].artwork)
    }

    /// Mientras la biblioteca local no esté completa, la rejilla sale de la API.
    @Test func allPlaylistsComesFromTheAPIBeforeTheFirstSync() throws {
        let (content, keys) = try run(try #require(Recipes.recipe(for: .libraryPlaylists) as? ListRecipe<Playlist, PageContent>)) { _ in
            Sample.data(Sample.page([Sample.playlist("p.1", name: "Una"), Sample.playlist("p.2", name: "Otra")], total: 2))
        }
        #expect(keys.count == 1 && keys[0].hasPrefix("/v1/me/library/playlists?"))
        #expect(content?.cards.map(\.title) == ["Una", "Otra"])
        #expect(content?.cards.first?.route == .playlist(id: "p.1", library: true))
    }

    @Test func theFavoritesPlaylistGoesFirstWhereverItIs() {
        let tree = [
            SidebarPlaylist(id: "p.1", name: "Una"),
            SidebarPlaylist(id: "f.1", name: "Carpeta", children: [SidebarPlaylist(id: "p.2", name: "Dentro"), SidebarPlaylist(id: "p.3", name: "Favoritas")]),
        ]
        let arranged = LibraryMapper.favoritesFirst(tree, ids: ["p.3"])
        #expect(arranged.map(\.name) == ["Favoritas", "Una", "Carpeta"])
        #expect(arranged.map(\.isFavorites) == [true, false, false])
        #expect(arranged[2].children.map(\.name) == ["Dentro"])
        // Sin saber cuál es, o si ya no está, todo se queda como estaba.
        #expect(LibraryMapper.favoritesFirst(tree, ids: []) == tree)
        #expect(LibraryMapper.favoritesFirst(tree, ids: ["p.9"]) == tree)
    }
}

/// Servidor con lo que la barra lateral pide a la API: qué playlist es la de favoritas.
final class SidebarServer: Sendable {
    let isOffline = Shared(false)
    let tags = Shared<[String: [String]]>(["p.1": [], "p.2": ["favorited"]])
    let stub: StubServer

    init() {
        let isOffline = isOffline, tags = tags
        stub = StubServer { url, _ in
            if isOffline.withLock({ $0 }) { return .offline }
            switch url.path {
            case "/v1/me/storefront": return .json(Sample.storefront)
            case "/v1/me/library/playlists":
                let playlists: [[String: Any]] = tags.withLock { $0 }.sorted { $0.key < $1.key }.map { ["id": $0.key, "type": "library-playlists", "attributes": ["tags": $0.value]] }
                return .json(Sample.page(playlists, total: playlists.count))
            case "/v1/me/library/playlist-folders/p.playlistsroot/children":
                return .json(Sample.page([Sample.playlist("p.1", name: "Una"), Sample.playlist("p.2", name: "Favoritas")]))
            default: return StubServer.Reply(status: 404, body: Data(#"{"errors":[]}"#.utf8))
            }
        }
    }

    @MainActor
    func source(_ store: LocalStore) -> LivePageSource {
        let access = makeAccess(stub, store: store)
        return LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
    }
}

@MainActor
@Suite struct SidebarFavoritesTests {
    @Test func theFavoritesPlaylistIsFoundAndRemembered() async throws {
        let server = SidebarServer(), store = LocalStore.inMemory()
        let source = server.source(store)
        let stream = source.sidebarPlaylists()
        source.refreshSidebar()
        let found = await collect(stream) { $0.first?.isFavorites == true }
        #expect(found.last?.map(\.name) == ["Favoritas", "Una"])

        // En el siguiente arranque ya se sabe, sin red, desde el primer valor.
        #expect(await eventually { await (try? store.responses.response(forKey: Self.key)) != nil })
        server.isOffline.withLock { $0 = true }
        let relaunched = await collect(server.source(store).sidebarPlaylists()) { _ in true }
        #expect(relaunched.first?.map(\.isFavorites) == [true, false])
    }

    @Test func itIsNotAskedAgainWhileItIsFresh() async throws {
        let server = SidebarServer(), store = LocalStore.inMemory()
        let source = server.source(store)
        let stream = source.sidebarPlaylists()
        source.refreshSidebar()
        source.refreshSidebar()
        _ = await collect(stream) { $0.first?.isFavorites == true }
        source.refreshSidebar()
        try await Task.sleep(for: .milliseconds(100))
        #expect(server.stub.count(path: "/v1/me/library/playlists") == 1)
    }

    static let key = RawRequest(APIRequest.libraryPlaylistTags(), context: testContext).cacheKey
}
