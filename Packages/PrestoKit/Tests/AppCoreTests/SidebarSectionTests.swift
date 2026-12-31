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
        try #require(tree.map(\.name) == ["Con carátula", "Vacía", "Carpeta"])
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

    @Test func theFavoritesPlaylistGoesFirstWhereverItIs() throws {
        let tree = [
            SidebarPlaylist(id: "p.1", name: "Una"),
            SidebarPlaylist(id: "f.1", name: "Carpeta", children: [SidebarPlaylist(id: "p.2", name: "Dentro"), SidebarPlaylist(id: "p.3", name: "Favoritas")]),
        ]
        let arranged = LibraryMapper.favoritesFirst(tree, ids: ["p.3"])
        #expect(arranged.map(\.name) == ["Favoritas", "Una", "Carpeta"])
        try #require(arranged.map(\.isFavorites) == [true, false, false])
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
    let name = Shared("Laura Ejemplo")
    let hasProfile = Shared(true)
    let hasSession = Shared(true)
    /// Cuántos fijados hay.
    let pinned = Shared(6)
    /// Respuestas que esperan a que la prueba las suelte. Lo que dicen es lo de cuando se pidieron.
    let gates = Shared<[String: Gate]>([:])
    let stub: StubServer

    init() {
        let isOffline = isOffline, tags = tags, name = name, hasProfile = hasProfile, hasSession = hasSession, pinned = pinned, gates = gates
        let answer: @Sendable (URL) -> StubServer.Reply = { url in
            if isOffline.withLock({ $0 }) { return .offline }
            switch url.path {
            case "/v1/me/storefront" where hasSession.withLock({ $0 }): return .json(Sample.storefront)
            case "/v1/me/social/profile" where hasProfile.withLock({ $0 }):
                return .json(Sample.page([["id": "sp.1", "type": "personal-social-profiles", "attributes": ["name": name.withLock { $0 }]]]))
            case "/v1/me/library/pins": return .json(Sample.page(Array(SidebarServer.pins.prefix(pinned.withLock { $0 }))))
            case "/v1/me/library/playlists":
                let playlists: [[String: Any]] = tags.withLock { $0 }.sorted { $0.key < $1.key }.map { ["id": $0.key, "type": "library-playlists", "attributes": ["tags": $0.value]] }
                return .json(Sample.page(playlists, total: playlists.count))
            case "/v1/me/library/playlist-folders/p.playlistsroot/children":
                return .json(Sample.page([Sample.playlist("p.1", name: "Una"), Sample.playlist("p.2", name: "Favoritas")]))
            default: return StubServer.Reply(status: 404, body: Data(#"{"errors":[]}"#.utf8))
            }
        }
        stub = StubServer { url, _ in
            var reply = answer(url)
            reply.gate = gates.withLock { $0[url.path] }
            return reply
        }
    }

    /// Uno de cada tipo que admite Apple, y una canción de la que no se sabe el álbum.
    static var pins: [[String: Any]] {
        func item(_ id: String, _ type: String, _ attributes: [String: Any], _ relationships: [String: Any] = [:]) -> [String: Any] {
            ["id": id, "type": type, "attributes": attributes, "relationships": relationships, "meta": ["libraryPin": ["action": "drillIn", "positionUUID": id]]]
        }
        let album: [String: Any] = ["data": [["id": "l.9", "type": "library-albums", "attributes": ["name": "Su álbum"]]]]
        return [
            Sample.playlist("p.1", name: "Una"),
            Sample.album("l.1", name: "Disco"),
            item("r.1", "library-artists", ["name": "Artista"], ["catalog": ["data": [["id": "1", "type": "artists", "attributes": ["artwork": Sample.artwork("foto")]]]]]),
            item("i.1", "library-songs", ["name": "Canción", "artistName": "Artista", "playParams": ["id": "i.1", "kind": "song"]], ["albums": album]),
            item("i.2", "library-music-videos", ["name": "Vídeo", "artistName": "Artista"], ["albums": album]),
            Sample.song("i.3", name: "Sin álbum"),
        ]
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

        // En el siguiente arranque ya se sabe, sin red, desde el primer valor. Se guardan dos respuestas: las
        // playlists y cuál es la de favoritas.
        #expect(await eventually { await server.source(store).cachedSidebar().playlists.first?.isFavorites == true })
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

    nonisolated static let key = RawRequest(APIRequest.libraryPlaylistTags(), context: testContext).cacheKey
}

@MainActor
@Suite struct SidebarPinsTests {
    private nonisolated static let key = RawRequest(APIRequest<Page<Resource>>.libraryPins, context: testContext).cacheKey

    @Test func eachKindOfPinOpensItsPage() async throws {
        let server = SidebarServer(), store = LocalStore.inMemory()
        let source = server.source(store)
        let stream = source.sidebarPins()
        source.refreshSidebar()
        let pins = try #require(await collect(stream) { !$0.isEmpty }.last)
        #expect(pins.map(\.title) == ["Una", "Disco", "Artista", "Canción", "Vídeo"])
        #expect(pins.map(\.route) == [
            .playlist(id: "p.1", library: true), .album(id: "l.1", library: true), .artist(id: "r.1", library: true),
            // Como en la web de Apple Music, una canción y un vídeo abren su álbum.
            .album(id: "l.9", library: true), .album(id: "l.9", library: true),
        ])
        try #require(pins.map(\.shape) == [.square, .square, .circle, .square, .square])
        #expect(pins[2].artwork?.urlTemplate.contains("foto") == true)
    }

    @Test func theNextLaunchPaintsThemWithoutTheNetwork() async throws {
        let server = SidebarServer(), store = LocalStore.inMemory()
        let source = server.source(store)
        #expect(source.cachedSidebar().pins.isEmpty)
        source.refreshSidebar()
        #expect(await eventually { (try? store.responses.response(forKey: Self.key)) != nil })
        #expect(await eventually { (try? store.responses.response(forKey: SidebarFavoritesTests.key)) != nil })

        server.isOffline.withLock { $0 = true }
        let relaunched = server.source(store)
        #expect(relaunched.cachedSidebar().pins.count == 5)
        // La página sale de la misma respuesta. En ella una canción se reproduce al pulsarla.
        let cards = relaunched.cachedState(for: .pins)?.content?.cards ?? []
        try #require(cards.map(\.title) == ["Una", "Disco", "Artista", "Canción", "Vídeo", "Sin álbum"])
        #expect(cards[3].route == nil && cards[3].playable != nil)
    }

    @Test func aFailureKeepsWhatWasThere() async throws {
        let server = SidebarServer(), store = LocalStore.inMemory()
        server.source(store).refreshSidebar()
        #expect(await eventually { (try? store.responses.response(forKey: Self.key)) != nil })
        server.isOffline.withLock { $0 = true }
        let source = server.source(store)
        let seen = collectLater(source.sidebarPins())
        source.refreshSidebar()
        #expect(await seen.value.map(\.count) == [5])
    }

    /// Todo lo que llegue en 200 ms.
    private func collectLater<T: Sendable>(_ stream: AsyncStream<T>) -> Task<[T], Never> {
        Task { await collect(stream, turns: 20) { _ in false } }
    }
}

@Suite struct LibraryMusicVideosTests {
    private func video(_ id: String, name: String, catalogArtwork: Bool) -> [String: Any] {
        var resource: [String: Any] = ["id": id, "type": "library-music-videos", "attributes": ["name": name, "artistName": "Artista Inventado", "artwork": Sample.artwork("cuadrada"), "playParams": ["id": id, "kind": "musicVideo"]]]
        if catalogArtwork {
            let artwork: [String: Any] = ["width": 640, "height": 360, "url": "https://example.com/apaisada/{w}x{h}mv.jpg", "bgColor": "102030"]
            resource["relationships"] = ["catalog": ["data": [["id": "9", "type": "music-videos", "attributes": ["artwork": artwork]]]]]
        }
        return resource
    }

    @Test func usesTheWideArtworkOfTheCatalog() throws {
        let recipe = try #require(Recipes.recipe(for: .libraryMusicVideos) as? ListRecipe<MusicVideo, PageContent>)
        let (content, keys) = try run(recipe) { _ in
            Sample.data(Sample.page([video("i.1", name: "Uno", catalogArtwork: true), video("i.2", name: "Dos", catalogArtwork: false)], total: 2))
        }
        #expect(keys.count == 1 && keys[0].hasPrefix("/v1/me/library/music-videos?"))
        let cards = try #require(content?.cards)
        #expect(cards.map(\.title) == ["Uno", "Dos"])
        #expect(cards.allSatisfy { $0.shape == .wide && $0.subtitle == "Artista Inventado" })
        #expect(cards.map { $0.artwork?.urlTemplate.contains("apaisada") } == [true, false])
        // No tienen página: pulsarlos abre la ventana de vídeo, con el número de catálogo si se sabe.
        #expect(cards.allSatisfy { $0.route == nil })
        #expect(cards.map(\.playable) == [
            .video(VideoItem(id: "i.1", catalogID: "9", title: "Uno", artist: "Artista Inventado")),
            .video(VideoItem(id: "i.2", title: "Dos", artist: "Artista Inventado")),
        ])
    }

    @Test func anEmptyLibraryIsAnEmptyGrid() throws {
        let recipe = try #require(Recipes.recipe(for: .libraryMusicVideos) as? ListRecipe<MusicVideo, PageContent>)
        let (content, _) = try run(recipe) { _ in Sample.data(Sample.page([], total: 0)) }
        #expect(content == .grid(title: Strings.text("page.musicVideos"), []))
    }
}

@Suite struct MadeForYouTests {
    @Test func theSignatureComesFromTheCatalog() throws {
        let mix = Sample.playlist("p.1", name: "Mezcla inventada", relationships: ["catalog": ["data": [["id": "pl.pm-1", "type": "playlists", "attributes": ["curatorName": "Apple Music para ti"]]]]])
        let recipe = try #require(Recipes.recipe(for: .madeForYou) as? ListRecipe<Playlist, PageContent>)
        let (content, keys) = try run(recipe) { _ in Sample.data(Sample.page([mix, Sample.playlist("p.2", name: "Otra")])) }
        let key = try #require(keys.first?.removingPercentEncoding)
        #expect(keys.count == 1 && key.hasPrefix("/v1/me/library/playlists?") && key.contains("filter[featured]=made-for-you"))
        // En el orden en que las da Apple.
        #expect(content?.cards.map(\.title) == ["Mezcla inventada", "Otra"])
        #expect(content?.cards.map(\.subtitle) == ["Apple Music para ti", nil])
        #expect(content?.cards.first?.route == .playlist(id: "p.1", library: true))
    }
}

@MainActor
@Suite struct SidebarAccountTests {
    nonisolated static let key = RawRequest(APIRequest.socialProfile, context: testContext).cacheKey

    @Test func theNameIsAskedOnceAndRemembered() async throws {
        let server = SidebarServer(), store = LocalStore.inMemory()
        let source = server.source(store)
        let stream = source.sidebarAccount()
        source.refreshSidebar()
        let account = try #require(await collect(stream) { $0 != nil }.last ?? nil)
        #expect(account.name == "Laura Ejemplo" && account.initials == "LE" && account.artwork == nil)
        #expect(await eventually { (try? store.responses.response(forKey: Self.key)) != nil })

        let relaunched = server.source(store)
        // Está desde el primer fotograma, sin red.
        #expect(relaunched.cachedSidebar().account == account)
        relaunched.refreshSidebar()
        try await Task.sleep(for: .milliseconds(100))
        #expect(server.stub.count(path: "/v1/me/social/profile") == 1)
    }

    /// Un perfil sin nombre es una respuesta tan buena como otra: se enseña el texto genérico y no se insiste.
    @Test func aProfileWithoutNameIsAnUnnamedAccount() async throws {
        let server = SidebarServer(), store = LocalStore.inMemory()
        server.name.withLock { $0 = "" }
        let source = server.source(store)
        let stream = source.sidebarAccount()
        source.refreshSidebar()
        #expect(await collect(stream) { _ in true } == [.unnamed])
        source.refreshSidebar()
        try await Task.sleep(for: .milliseconds(100))
        #expect(server.stub.count(path: "/v1/me/social/profile") == 1)
        #expect(source.cachedSidebar().account == .unnamed)
    }
}
