import Foundation
import MusicAPI
import PrestoUI
import Store
import Testing
@testable import AppCore
@testable import Engine
@testable import EngineTestSupport

/// Adónde se puede ir desde una canción o un álbum: lo que ya se sabe, sin red, y lo que se pregunta.
@MainActor
@Suite("Ir al álbum y al artista")
struct MusicLinksTests {
    let store = LocalStore.inMemory()
    let stub: StubServer
    let source: LivePageSource

    init() async throws {
        stub = StubServer { url, _ in
            switch url.path {
            case "/v1/catalog/es/songs/900":
                .init(body: Data(#"{"data":[{"id":"900","type":"songs","attributes":{"name":"Faro"},"relationships":{"albums":{"data":[{"id":"70","type":"albums","attributes":{"name":"Disco"}}]},"artists":{"data":[{"id":"1","type":"artists","attributes":{"name":"Ana"}},{"id":"2","type":"artists","attributes":{"name":"Eva"}}]}}}]}"#.utf8))
            case "/v1/catalog/es/albums/70":
                .init(body: Data(#"{"data":[{"id":"70","type":"albums","attributes":{"name":"Disco"},"relationships":{"artists":{"data":[{"id":"1","type":"artists","attributes":{"name":"Ana"}}]}}}]}"#.utf8))
            default: .offline
            }
        }
        try store.state.set(APIContext(storefront: "es", language: "es-ES"), for: .apiContext)
        try await store.library.write { library in
            _ = try library.save([LibraryArtistRecord(id: "r.1", name: "Ana", catalogID: "1"), LibraryArtistRecord(id: "r.2", name: "Eva", catalogID: "2")])
            _ = try library.save([
                LibrarySongRecord(id: "i.1", title: "Dúo", artist: "Ana y Eva", album: "Disco", albumID: "l.1", artistIDs: ["r.1", "r.2"], catalogID: "11"),
                LibrarySongRecord(id: "a.900", isInLibrary: false, title: "Faro", artist: "Ana & Eva", album: "Disco", catalogID: "900"),
                LibrarySongRecord(id: "i.3", title: "Subida", artist: "Nadie"),
            ])
        }
        let access = makeAccess(stub, store: store)
        source = LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
    }

    private func target(_ id: String) -> LibraryTarget { .track(TrackRow(id: id, title: "", artist: "Ana y Eva"), route: .librarySongs) }
    private let ana = ArtistLink(name: "Ana", route: .artist(id: "1", library: false)), eva = ArtistLink(name: "Eva", route: .artist(id: "2", library: false))

    @Test func lasDeLaBibliotecaSinRed() {
        let links = source.links(of: target("i.1"))
        #expect(links == MusicLinks(album: .album(id: "l.1", library: true), artists: [ana, eva], address: URL(string: "https://music.apple.com/es/song/11"), station: .song("11"), libraryArtist: .artist(id: "r.1", library: true)))
        #expect(source.links(of: target("i.3")) == MusicLinks(), "subida por el usuario: no hay adónde ir ni qué preguntar")
        #expect(stub.received.isEmpty)
    }

    /// Sin dirección, el menú de un artista no ofrecía compartirlo.
    @Test func unArtistaTieneDirección() {
        func address(_ id: String, _ isLibrary: Bool) -> String? { source.links(of: .card(MediaCard(id: id, title: "Ana", route: .artist(id: id, library: isLibrary)))).address?.absoluteString }
        #expect(address("1", false) == "https://music.apple.com/es/artist/1" && address("r.1", true) == "https://music.apple.com/es/artist/1")
        #expect(address("r.9", true) == nil)
        #expect(source.links(of: .card(MediaCard(id: "r.1", title: "Ana", route: .artist(id: "r.1", library: true)))).station == .artist("1"), "y se le puede crear una emisora")
    }

    @Test func loQueFaltaSePreguntaUnaVez() async throws {
        let song = target("a.900")
        #expect(source.links(of: song) == MusicLinks(address: URL(string: "https://music.apple.com/es/song/900"), canFindMore: true, station: .song("900")))
        let links = try #require(await source.findLinks(of: song))
        #expect(links.album == .album(id: "70", library: false) && links.artists == [ana, eva] && !links.canFindMore)
        #expect(source.links(of: song) == links, "y ya se recuerda")
        #expect(stub.received.count == 1)

        let album = LibraryTarget.card(MediaCard(id: "70", title: "Disco", route: .album(id: "70", library: false)))
        #expect(source.links(of: album).canFindMore)
        #expect(await source.findLinks(of: album)?.artists == [ana])
        #expect(source.links(of: .card(MediaCard(id: "pl.x", title: "", route: .playlist(id: "pl.x", library: false)))) == MusicLinks(address: URL(string: "https://music.apple.com/es/playlist/pl.x")))
    }

    /// «Mostrar álbum en la biblioteca» y «Mostrar en Apple Music»: solo de lo que está en la biblioteca, y sin red.
    @Test func lasDosPáginasDeLoQueEstáEnLaBiblioteca() async throws {
        try await store.library.write { library in
            _ = try library.save([LibraryAlbumRecord(id: "l.1", title: "Disco", artist: "Ana", catalogID: "71")])
            _ = try library.save([
                LibraryPlaylistRecord(id: "p.1", name: "De Apple", canEdit: false, catalogID: "pl.x"), LibraryPlaylistRecord(id: "p.2", name: "Mía", canEdit: true, catalogID: "pl.u-1"),
            ])
        }
        func pages(_ target: LibraryTarget) -> [Route?] { let links = source.links(of: target); return [links.libraryAlbum, links.catalogPage] }
        func card(_ route: Route) -> LibraryTarget { .card(MediaCard(id: "x", title: "", route: route)) }
        let both: [Route?] = [.album(id: "l.1", library: true), .album(id: "71", library: false)], none: [Route?] = [nil, nil]
        #expect(pages(card(.album(id: "l.1", library: true))) == both && pages(card(.album(id: "71", library: false))) == both)
        #expect(pages(card(.album(id: "72", library: false))) == none, "no está")
        // La canción, por cualquiera de sus dos identificadores.
        #expect(pages(target("i.1")) == both && pages(target("11")) == both && pages(target("900")) == none)
        for route in [Route.playlist(id: "p.1", library: true), .playlist(id: "pl.x", library: false)] { #expect(pages(card(route)) == [nil, .playlist(id: "pl.x", library: false)]) }
        #expect(pages(card(.playlist(id: "p.2", library: true))) == none, "la suya es la única")
        #expect(pages(card(.artist(id: "r.1", library: true))) == [nil, ana.route])
        #expect(stub.received.isEmpty)
    }

    /// «Mostrar artista en la biblioteca» y «Mostrar en playlist»: con lo que ya está en el Mac.
    @Test func elArtistaYLasPlaylistsDeUnaCanción() async throws {
        try await store.library.write { library in
            _ = try library.save([LibraryPlaylistRecord(id: "p.1", name: "Verano", canEdit: true), LibraryPlaylistRecord(id: "p.2", name: "Coche", canEdit: false), LibraryPlaylistRecord(id: "p.3", name: "Otra", canEdit: true)])
            let duo = LibrarySongRecord(id: "i.1", title: "Dúo", artist: "Ana y Eva", album: "Disco", albumID: "l.1", artistIDs: ["r.1", "r.2"], catalogID: "11"), own = LibrarySongRecord(id: "i.3", title: "Subida", artist: "Nadie")
            for (playlist, songs) in [("p.1", [duo, own, duo]), ("p.2", [duo])] { _ = try library.replaceTracks(ofPlaylist: playlist, with: songs) }
        }
        let both = [LibraryPlaylistChoice(id: "p.2", name: "Coche"), LibraryPlaylistChoice(id: "p.1", name: "Verano")]
        for id in ["i.1", "11"] {
            let links = source.links(of: target(id))
            #expect(links.libraryArtist == .artist(id: "r.1", library: true) && links.playlists == both, "\(id)")
        }
        #expect(source.links(of: target("i.3")).playlists == [both[1]], "subida por el usuario")
        let other = source.links(of: target("900"))
        #expect(other.libraryArtist == nil && other.playlists.isEmpty)
        #expect(stub.received.isEmpty)
    }

    @Test func laDeUnaEmisora() {
        for route in [Route.station(id: "ra.7"), nil] {
            let station = LibraryTarget.card(MediaCard(id: "ra.7", title: "Emisora", route: route, playable: .station(id: "ra.7", isLive: true)))
            #expect(source.links(of: station) == MusicLinks(address: URL(string: "https://music.apple.com/es/station/ra.7")))
        }
    }

    /// Para compartir su página. La dirección es la del catálogo, también si se llega desde la biblioteca.
    @Test func laDeUnArtista() {
        func address(_ route: Route) -> URL? { source.links(of: .card(MediaCard(id: route.name, title: "", route: route))).address }
        #expect(address(.artist(id: "1", library: false)) == URL(string: "https://music.apple.com/es/artist/1"))
        #expect(address(.artist(id: "r.2", library: true)) == URL(string: "https://music.apple.com/es/artist/2"))
        #expect(address(.artist(id: "r.9", library: true)) == nil)
    }

    @Test func siFallaAvisaYNoVaANingúnSitio() async {
        var notices = source.libraryNotices().makeAsyncIterator()
        #expect(await source.findLinks(of: target("12345")) == nil)
        #expect(await notices.next()?.message == Strings.text("error.offline"))
    }

    /// Con los artistas en la página no hay nada que preguntar.
    @Test func lasDelCatálogoLoTraenDeLaPágina() throws {
        let json = #"{"id":"900","type":"songs","attributes":{"name":"Faro","artistName":"Ana & Eva","albumName":"Disco","url":"https://music.apple.com/es/album/faro/70?i=900","playParams":{"id":"900","kind":"song"}},"relationships":{"artists":{"data":[{"id":"1","type":"artists","attributes":{"name":"Ana"}},{"id":"2","type":"artists","attributes":{"name":"Eva"}}]}}}"#
        let row = try #require(DisplayMapper.track(try JSONDecoder().decode(Resource.self, from: Data(json.utf8)), showsArtwork: false, showsNumber: false))
        #expect(row.albumRoute == .album(id: "70", library: false) && row.artists == [ana, eva])
        #expect(!source.links(of: .track(row, route: .home)).canFindMore)
    }

    @Test func seAñadeUnÁlbumEnteroALaCola() {
        let rows = ["11", "12"].map { TrackRow(id: $0, title: $0, artist: "Ana") }
        let player = PlayerCoordinator(state: store.state) { PlayerEngine(backend: FakeBackend()) }
        player.playAll(in: .tracks(title: "", [TrackRow(id: "1", title: "1", artist: ""), TrackRow(id: "2", title: "2", artist: "")]), shuffled: false, routeName: "")
        #expect(player.enqueueAll(in: .tracks(title: "", rows), at: .next))
        #expect(player.bar.queue.upcoming.map(\.title) == ["11", "12", "2"])
        #expect(player.enqueueAll(in: .tracks(title: "", rows), at: .last))
        #expect(player.bar.queue.upcoming.map(\.title) == ["11", "12", "2", "11", "12"])
        #expect(!player.enqueueAll(in: nil, at: .next))
    }
}
