import Foundation
import LibrarySync
import LibraryTestSupport
import MusicAPI
@testable import PrestoUI
import Store
import Testing
@testable import AppCore

private typealias FakeLibrary = LibraryTestSupport.FakeAppleMusic

/// La app con su biblioteca local. La sincronización habla con `music`; las pantallas que aún salen de
/// la API, con `api`, que por defecto no tiene red: lo que se vea entonces solo puede venir de SQLite.
@MainActor
private final class Fixture {
    let store: LocalStore
    let music: FakeLibrary
    let tokens = UserTokenWatch()
    let service: LibraryService
    let pages: LivePageSource
    let access: APIAccess

    init(_ content: FakeLibrary.Content = .small(), store: LocalStore = .inMemory(), window: Duration = .milliseconds(20), api: StubServer = StubServer { _, _ in .offline }) throws {
        self.store = store
        music = FakeLibrary(content)
        try store.state.set(testContext, for: .apiContext)
        access = makeAccess(api, store: store)
        service = LibraryService(store: store.library, transport: music, tokens: tokens, window: window)
        pages = LivePageSource(access: access, cache: store.responses, library: service)
    }

    /// Lee la biblioteca entera sin pasar por la app, como si fuera de otro arranque.
    func synced() async throws -> Self {
        try await LibrarySynchronizer(library: store.library, transport: music).sync()
        _ = music.takeRequests()
        return self
    }

    func sync() async throws {
        service.start()
        let service = service
        let ended = await eventually(turns: 2_000) { await service.lastSync != nil }
        #expect(ended)
        #expect(service.lastSync?.outcome == .finished)
    }
}

private func day(_ day: Int) -> Date { Date(timeIntervalSince1970: Double(day) * 86_400) }

private func stationID(_ account: String) -> String { "ra.u-\(account)" }

@MainActor
@Suite struct LibraryPagesTests {
    @Test func firstFrameComesFromTheLocalLibraryWithoutNetwork() async throws {
        let fixture = try await Fixture().synced()
        let pages = fixture.pages

        let albums = try #require(pages.cachedState(for: .libraryAlbums))
        #expect(albums.content?.cardTitles.count == 100 && albums.isRefreshing, "las 100 primeras; faltan 20")
        #expect(pages.cachedState(for: .libraryArtists)?.content?.cardTitles.count == 30)
        guard case .grid(_, let artists) = pages.cachedState(for: .libraryArtists)?.content else { Issue.record("Artistas no es una rejilla"); return }
        let artist = try #require(artists.first)
        #expect(artist.shape == .circle && artist.artwork != nil)
        #expect(artist.route == .artist(id: artist.id, library: true))
        #expect(pages.cachedState(for: .recentlyAdded)?.content?.cardTitles.count == 100)
        guard case .detail(let header, let tracks, _) = pages.cachedState(for: .album(id: "l.a7", library: true))?.content else { Issue.record("Falta el álbum"); return }
        #expect(header.title == "Álbum 7" && header.subtitle == "Artista 7" && header.caption == "Pop · 2020")
        #expect(header.description == "Reseña de Álbum 7", "la reseña viene del catálogo, sin etiquetas")
        #expect(header.artwork?.backgroundHex == "102030" && header.footnote != nil)
        #expect(header.artists.first?.route == .artist(id: "97", library: false), "el artista del catálogo, que es la página completa")
        #expect(tracks.count == 3)
        #expect(tracks.allSatisfy { $0.number == 1 && $0.artwork == nil && $0.isPlayable })
        #expect(fixture.music.requestCount == 0)
    }

    @Test func anAlbumWhoseArtistIsOnlyInTheLibraryLeadsToItsSavedAlbums() async throws {
        let store = LocalStore.inMemory()
        try await store.library.write { transaction in
            try transaction.save([LibraryArtistRecord(id: "r.1", name: "Maqueta Propia")])
            try transaction.save([LibraryAlbumRecord(id: "l.1", title: "Subido", artist: "Maqueta Propia"), LibraryAlbumRecord(id: "l.2", title: "Recopilación", artist: "Varios")])
            try transaction.save([
                LibrarySongRecord(id: "i.1", title: "Una", artist: "Maqueta Propia", albumID: "l.1", artistIDs: ["r.1"]),
                LibrarySongRecord(id: "i.2", title: "Dos", artist: "Maqueta Propia", albumID: "l.2", artistIDs: ["r.1"]),
            ])
            for kind in LibraryKind.allCases { try transaction.updateSyncState(kind) { $0.isComplete = true } }
        }
        let pages = try Fixture(store: store).pages
        func route(_ id: String) -> Route? {
            guard case .detail(let header, _, _) = pages.cachedState(for: .album(id: id, library: true))?.content else { return nil }
            return header.artists.first?.route
        }
        #expect(route("l.1") == .artist(id: "r.1", library: true))
        #expect(route("l.2") == nil, "de una recopilación no se sabe a quién ir")
    }

    @Test func longListsPaintTheFirstHundredAndBringTheRestWithoutMovingThem() async throws {
        let fixture = try await Fixture().synced()
        let first = try #require(fixture.pages.cachedState(for: .librarySongs)?.content)
        #expect(first.trackTitles.count == 100)

        let states = await collect(fixture.pages.states(for: .librarySongs)) { !$0.isRefreshing }
        let whole = try #require(states.last?.content)
        #expect(whole.trackTitles.count == 250)
        #expect(Array(whole.trackTitles.prefix(100)) == first.trackTitles)
        let saved = try fixture.store.library.songs(by: .title).map(\.title)
        #expect(whole.trackTitles == saved)
        // Al volver está entera, para poder recuperar el punto por el que se iba.
        #expect(fixture.pages.cachedState(for: .librarySongs)?.content == whole)
    }

    /// The first frame of a section left in another order is its beginning, as the library has it: the page then sorts the whole list by itself, and
    /// if both did not agree the rows would jump.
    @Test func theLibraryGivesTheBeginningInTheOrderThePageSorts() async throws {
        var content = FakeLibrary.Content.small()
        // Each with its own place in its album, as the real ones.
        content.songs = (0..<250).map { FakeLibrary.Content.song($0, album: $0 % 120, artist: $0 % 30, track: $0 / 120 + 1) }
        let fixture = try await Fixture(content).synced()
        for route in [Route.librarySongs, .libraryAlbums] {
            let whole = try #require(await collect(fixture.pages.states(for: route)) { !$0.isRefreshing }.last?.content)
            for sort in [ListSort.Field.title, .artist].flatMap({ [ListSort($0), ListSort($0, reversed: true)] }) {
                let first = try #require(fixture.pages.firstRows(of: route, by: sort))
                var index = ListIndex(whole, natural: ListSort(.title))
                #expect(Self.ids(first).count == 100)
                #expect(Self.ids(first) == Array(Self.ids(index.list(ListRequest(sort: sort))).prefix(100)), "\(route.name) \(sort.code)")
            }
        }
        for field in [ListSort.Field.genre, .time, .album] { #expect(fixture.pages.firstRows(of: .librarySongs, by: ListSort(field)) == nil) }
        #expect(fixture.pages.firstRows(of: .libraryArtists, by: ListSort(.title, reversed: true)) == nil)
        // With part of it still to be read from Apple, a page does not come from here.
        #expect(try Fixture().pages.firstRows(of: .librarySongs, by: ListSort(.artist)) == nil)
    }

    private static func ids(_ content: PageContent) -> [String] {
        if case .grid(_, let cards) = content { return cards.map(\.id) }
        return content.tracks.map(\.id)
    }

    @Test func recentlyAddedMixesAlbumsAndPlaylistsByDate() async throws {
        let store = LocalStore.inMemory()
        try await store.library.write { transaction in
            try transaction.save([LibraryAlbumRecord(id: "l.1", title: "Antiguo", artist: "A", dateAdded: day(1)), LibraryAlbumRecord(id: "l.3", title: "Nuevo", artist: "A", dateAdded: day(3))])
            try transaction.save([LibraryPlaylistRecord(id: "p.2", name: "Lista", dateAdded: day(2)), LibraryPlaylistRecord(id: "p.0", name: "Sin fecha")])
            for kind in [LibraryKind.albums, .playlists] { try transaction.updateSyncState(kind) { $0.isComplete = true } }
        }
        let fixture = try Fixture(store: store)
        guard case .grid(_, let cards) = fixture.pages.cachedState(for: .recentlyAdded)?.content else { Issue.record("No es una rejilla"); return }
        try #require(cards.map(\.title) == ["Nuevo", "Lista", "Antiguo", "Sin fecha"])
        #expect(cards[1].route == .playlist(id: "p.2", library: true))
    }

    @Test func pagesRefreshWhenTheSyncFindsChanges() async throws {
        let fixture = try await Fixture().synced()
        let states = fixture.pages.states(for: .libraryAlbums)
        fixture.music.change { $0.addAlbum(7_777, songs: 2) }
        try await fixture.sync()
        let seen = await collect(states) { $0.content?.cardTitles.contains("Álbum 7777") == true }
        #expect(seen.last?.content?.cardTitles.count == 121)
        #expect(seen.last?.isRefreshing == false)
    }

    @Test func aFullReadDoesNotRepaintOncePerPage() async throws {
        // 31 páginas de canciones: con los avisos agrupados, las pantallas se enteran unas pocas veces.
        let fixture = try Fixture(.realSize, window: .milliseconds(200))
        let deliveries = Shared(0)
        let forward = fixture.service.onChange
        fixture.service.onChange = { changes in
            deliveries.withLock { $0 += 1 }
            forward?(changes)
        }
        let start = ContinuousClock.now
        try await fixture.sync()
        try await Task.sleep(for: .milliseconds(300))
        let elapsed = start.duration(to: .now)
        let count = deliveries.withLock { $0 }
        #expect(count > 0 && count <= Int(elapsed / .milliseconds(200)) + 1)
        #expect(fixture.service.lastSync?.requests == 129)
        #expect(fixture.service.lastSync?.isInitial == true)
    }

    /// Fijados y Hechos para ti los hace Apple con lo que hay en la biblioteca: se le pregunta al acabar, y no
    /// con cada página que se guarda.
    @Test func aFullReadAsksAppleOnceForThePagesItMakes() async throws {
        let path = "/v1/me/library/playlists"
        // La barra lateral usa la misma dirección para otra cosa.
        let asked = Shared(0)
        let api = StubServer { url, _ in
            if url.path == path, url.query()?.contains("made-for-you") == true { asked.withLock { $0 += 1 } }
            return url.path == path ? .json(Sample.page([Sample.playlist("p.1", name: "Corta")])) : .offline
        }
        let fixture = try Fixture(window: .zero, api: api)
        // Saber de quién es la cuenta ya vuelve a pedir las páginas: se hace antes.
        _ = try await fixture.access.ready()
        try await fixture.service.verifyAccount()
        let page = PageModel(route: .madeForYou, source: fixture.pages)
        page.activate(paint: nil)
        #expect(await eventually { @MainActor in page.state.content?.cardTitles == ["Corta"] && !page.state.isRefreshing })

        // Entre una página y la siguiente da tiempo a avisar y a que Apple conteste.
        fixture.music.intercept { _, _ in
            await turn()
            await turn()
            return nil
        }
        let deliveries = Shared(0), during = Shared(0)
        let forward = fixture.service.onChange
        fixture.service.onChange = { changes in
            deliveries.withLock { $0 += 1 }
            forward?(changes)
            if fixture.service.lastSync == nil { let count = asked.withLock { $0 }; during.withLock { $0 = count } }
        }
        try await fixture.sync()
        #expect(deliveries.withLock { $0 } > 5)
        #expect(during.withLock { $0 } == 1, "mientras se lee no se pregunta nada")
        #expect(await eventually { asked.withLock { $0 } == 2 }, "al acabar, sí")
        #expect(await eventually { await !page.state.isRefreshing })
        for _ in 0..<10 { await turn() }
        #expect(asked.withLock { $0 } == 2)
        page.deactivate()
    }

    // MARK: Primer arranque

    /// API con una lista de álbumes de una página, un álbum con pistas y un artista.
    private static let api = StubServer { url, _ in
        switch url.path {
        case "/v1/me/library/albums": .json(Sample.page([Sample.album("l.api")], total: 1))
        case "/v1/me/library/albums/l.a0": .json(Sample.page([Sample.album("l.a0", name: "Desde la API", relationships: ["tracks": ["data": [Sample.song("i.api")]]])]))
        case "/v1/me/library/artists/r.0": .json(Sample.page([["id": "r.0", "type": "library-artists", "attributes": ["name": "Artista API"], "relationships": ["albums": ["data": [Sample.album("l.api")]]]]]))
        case "/v1/me/library/playlist-folders/p.playlistsroot/children": .json(Sample.page([Sample.playlist("p.api", name: "De la API")]))
        case "/v1/me/library/playlists/p.1": .json(Sample.page([Sample.playlist("p.1", name: "Corta", relationships: ["tracks": ["data": [Sample.song("i.api")]]])]))
        case "/v1/me/library/artists/r.vacio": .json(Sample.page([]))
        case "/v1/me/library/artists/r.sinnombre": .json(Sample.page([["id": "r.sinnombre", "type": "library-artists"]]))
        default: .offline
        }
    }

    @Test func withNothingSavedPagesComeFromTheAPIUntilTheListIsWhole() async throws {
        let fixture = try Fixture(api: Self.api)
        #expect(fixture.pages.cachedState(for: .libraryAlbums)?.content == nil)
        let stream = fixture.pages.states(for: .libraryAlbums)
        #expect(await eventually { await fixture.pages.cachedState(for: .libraryAlbums)?.content?.cardTitles == ["Álbum l.api"] })

        // La lectura inicial guarda la primera página y se queda ahí: media lista no se enseña.
        fixture.music.intercept { request, _ in
            if request.contains("library/albums?"), request.contains("offset=") { throw MusicAPIError.transport(URLError(.notConnectedToInternet)) }
            return nil
        }
        fixture.service.start()
        #expect(await eventually { await fixture.service.lastSync?.outcome == .failed })
        #expect(try fixture.store.library.count(of: .albums(.title)) == 100)
        #expect(fixture.pages.cachedState(for: .libraryAlbums)?.content?.cardTitles == ["Álbum l.api"])

        // Cuando termina, la misma página abierta pasa a la biblioteca local.
        fixture.music.intercept(nil)
        fixture.service.stop()
        fixture.service.start()
        let states = await collect(stream) { $0.content?.cardTitles.count == 120 }
        #expect(states.last?.content?.cardTitles.count == 120)
        #expect(states.allSatisfy { state in
            let count = state.content?.cardTitles.count ?? 1
            return count == 1 || count == 120
        })
    }

    @Test func sidebarStartsWithTheAPIAndMovesToTheLocalLibrary() async throws {
        var content = FakeLibrary.Content.small()
        content.folders = ["p.playlistsroot": [.playlist("p.3"), .folder("f.1", "Carpeta")], "f.1": [.playlist("p.2"), .playlist("p.1")]]
        let fixture = try Fixture(content, api: Self.api)
        let stream = fixture.pages.sidebarPlaylists()
        let fromAPI = await collect(stream) { !$0.isEmpty }
        #expect(fromAPI.last?.map(\.name) == ["De la API"])

        let second = fixture.pages.sidebarPlaylists()
        try await fixture.sync()
        let tree = try #require(await collect(second) { $0.count == 2 }.last)
        try #require(tree.map(\.name) == ["Vacía", "Carpeta"])
        #expect(tree[1].route == nil)
        #expect(tree[1].children.map(\.name) == ["Larga", "Corta"])
        #expect(tree[1].children.first?.route == .playlist(id: "p.2", library: true))
        // Cada una con su miniatura.
        #expect(tree[1].children.allSatisfy { $0.artwork?.urlTemplate.isEmpty == false })
        #expect(tree[1].artwork == nil)
        // En el siguiente arranque sale de la biblioteca a la primera.
        let relaunched = try #require(await collect(fixture.pages.sidebarPlaylists()) { _ in true }.first)
        try #require(relaunched.map(\.id) == tree.map(\.id))
        #expect(relaunched[1].children.map(\.route) == tree[1].children.map(\.route))
    }

    @Test func allPlaylistsIncludesTheOnesInsideFolders() async throws {
        var content = FakeLibrary.Content.small()
        content.folders = ["p.playlistsroot": [.playlist("p.3"), .folder("f.1", "Carpeta")], "f.1": [.playlist("p.2"), .playlist("p.1")]]
        let fixture = try await Fixture(content).synced()
        let page = try #require(fixture.pages.cachedState(for: .libraryPlaylists)?.content)
        #expect(page.cards.map(\.title) == ["Vacía", "Larga", "Corta"])
        #expect(page.cards.map(\.route) == ["p.3", "p.2", "p.1"].map { Route.playlist(id: $0, library: true) })
    }

    @Test func anAlbumWhoseTracksHaveNotArrivedIsAskedToTheAPI() async throws {
        let fixture = try Fixture(api: Self.api)
        // Álbumes guardados; las canciones fallan.
        fixture.music.intercept { request, _ in
            if request.contains("library/songs?") { throw MusicAPIError.transport(URLError(.notConnectedToInternet)) }
            return nil
        }
        fixture.service.start()
        #expect(await eventually { await fixture.service.lastSync?.outcome == .failed })
        #expect(try fixture.store.library.album(id: "l.a0") != nil)

        let route = Route.album(id: "l.a0", library: true)
        let stream = fixture.pages.states(for: route)
        #expect(await eventually { await fixture.pages.cachedState(for: route)?.content?.trackTitles == ["Canción i.api"] })

        fixture.music.intercept(nil)
        fixture.service.stop()
        fixture.service.start()
        let states = await collect(stream) { $0.content?.trackTitles.count == 3 }
        #expect(states.last?.content?.trackTitles.count == 3)
        #expect(states.allSatisfy { $0.content?.trackTitles.isEmpty != true }, "nunca se enseña vacío")
    }

    // MARK: Playlists

    @Test func openingAPlaylistShowsTheSavedOneAndBringsItUpToDate() async throws {
        let fixture = try await Fixture().synced()
        let route = Route.playlist(id: "p.2", library: true)
        guard case .detail(let header, let rows, _) = fixture.pages.cachedState(for: route)?.content else { Issue.record("Falta la playlist"); return }
        #expect(header.subtitle == "Quien la firma" && header.footnote == nil && rows.count == 100, "con parte de las pistas no se dice cuánto dura")
        #expect(!header.hasAllTracks)
        #expect(header.artwork?.backgroundHex == "405060" && fixture.music.requestCount == 0, "el color del catálogo, ya guardado: la página no sale antes sin él")

        fixture.music.change { $0.edit(playlist: "p.2") { $0.tracks.removeFirst(30) } }
        let states = await collect(fixture.pages.states(for: route)) { $0.content?.trackTitles.count == 200 }
        #expect(states.last?.content?.trackTitles.count == 200)
        if case .detail(let whole, _, _)? = states.last?.content { #expect(whole.hasAllTracks) } else { Issue.record("Falta la playlist") }
        #expect(fixture.music.takeRequests().first == "/v1/me/library/playlists/p.2?include=catalog,tracks")

        // Volver enseguida no la comprueba otra vez.
        _ = await collect(fixture.pages.states(for: route), turns: 10) { _ in false }
        #expect(fixture.music.requestCount == 0)
    }

    @Test func aPlaylistWithoutTracksYetComesFromTheAPI() async throws {
        let store = LocalStore.inMemory()
        try await store.library.write { _ = try $0.save([LibraryPlaylistRecord(id: "p.1", name: "Corta")]) }
        let fixture = try Fixture(store: store, api: Self.api)
        let states = await collect(fixture.pages.states(for: .playlist(id: "p.1", library: true))) { $0.content != nil && !$0.isRefreshing }
        #expect(states.last?.content?.trackTitles == ["Canción i.api"])
    }

    @Test func aFailedPlaylistCheckKeepsWhatIsSaved() async throws {
        let fixture = try await Fixture().synced()
        fixture.music.intercept { _, _ in throw MusicAPIError.transport(URLError(.notConnectedToInternet)) }
        let states = await collect(fixture.pages.states(for: .playlist(id: "p.1", library: true)), turns: 20) { _ in false }
        #expect(states.last?.content?.trackTitles.count == 4 && states.last?.errorMessage == nil)
    }

    // MARK: Artista

    @Test func libraryArtistShowsTheirAlbumsWithTheirSongs() async throws {
        let fixture = try await Fixture().synced()
        guard case .libraryArtist(let artist) = fixture.pages.cachedState(for: .artist(id: "r.3", library: true))?.content else { Issue.record("Falta el artista"); return }
        #expect(artist.card.title == "Artista 3" && artist.card.shape == .circle)
        #expect(artist.card.route == .artist(id: "93", library: false), "el del catálogo: a él llevan el menú y la estrella")
        #expect(Set(artist.albums.map(\.card.id)) == ["l.a3", "l.a33", "l.a63", "l.a93"])
        #expect(artist.albums.allSatisfy { $0.card.route == .album(id: $0.card.id, library: true) && $0.caption != nil && !$0.tracks.isEmpty })
        for album in artist.albums {
            #expect(try album.tracks.map(\.id) == fixture.store.library.tracks(ofAlbum: album.card.id).map(\.id))
            #expect(album.tracks.allSatisfy { $0.number != nil && $0.artwork != nil && $0.isPlayable }, "la carátula, para la cola")
        }
        #expect(artist.summary == LibraryMapper.summary(artist.albums))
        #expect(artist.tracks.count == artist.albums.reduce(0) { $0 + $1.tracks.count })
    }

    /// De un disco suyo salen todas las canciones, también en las que solo toca otro; de un recopilatorio, las suyas.
    /// Y lo que Apple da sin álbum, al final y junto.
    @Test func libraryArtistLeavesOutWhatIsNotTheirs() async throws {
        let store = LocalStore.inMemory()
        try await store.library.write { transaction in
            try transaction.save([LibraryArtistRecord(id: "r.1", name: "Maqueta Propia"), LibraryArtistRecord(id: "r.2", name: "Otro")])
            try transaction.save([
                LibraryAlbumRecord(id: "l.1", title: "Suyo", artist: "Maqueta Propia", releaseDate: "2020-01-01"),
                LibraryAlbumRecord(id: "l.2", title: "Recopilación", artist: "Varios", releaseDate: "2010-01-01"),
            ])
            try transaction.save([
                LibrarySongRecord(id: "i.1", title: "Una", artist: "Maqueta Propia", albumID: "l.1", artistIDs: ["r.1"]),
                LibrarySongRecord(id: "i.2", title: "Interludio", artist: "Otro", albumID: "l.1", artistIDs: ["r.2"]),
                LibrarySongRecord(id: "i.3", title: "Tres", artist: "Maqueta Propia", albumID: "l.2", artistIDs: ["r.1"]),
                LibrarySongRecord(id: "i.4", title: "Cuatro", artist: "Otro", albumID: "l.2", artistIDs: ["r.2"]),
                LibrarySongRecord(id: "i.5", title: "Suelta", artist: "Maqueta Propia", artistIDs: ["r.1"]),
            ])
            for kind in LibraryKind.allCases { try transaction.updateSyncState(kind) { $0.isComplete = true } }
        }
        let pages = try Fixture(store: store).pages
        guard case .libraryArtist(let artist) = pages.cachedState(for: .artist(id: "r.1", library: true))?.content else { Issue.record("Falta el artista"); return }
        #expect(artist.albums.map(\.card.title) == ["Suyo", "Recopilación", Strings.text("artist.otherSongs")])
        #expect(artist.albums.map { Set($0.tracks.map(\.id)) } == [["i.1", "i.2"], ["i.3"], ["i.5"]])
        #expect(artist.albums.last?.card.route == nil && artist.albums.last?.card.hasMenu == false, "no es un álbum que se pueda abrir")
        #expect(artist.summary == [Strings.count("count.albums", 2), Strings.count("count.songs", 4)].joined(separator: ", "), "ni se cuenta como uno")
    }

    @Test func theArtistSummaryCountsAlbumsAndSongs() {
        func album(_ songs: Int, isLoose: Bool = false) -> SavedArtist.Album {
            .init(card: MediaCard(id: "l.\(songs)", title: "", route: isLoose ? nil : .album(id: "l.\(songs)", library: true)), tracks: (0..<songs).map { TrackRow(id: "\($0)", title: "", artist: "") })
        }
        #expect(LibraryMapper.summary([album(3), album(4)]) == [Strings.count("count.albums", 2), Strings.count("count.songs", 7)].joined(separator: ", "))
        #expect(LibraryMapper.summary([album(1)]) == [Strings.count("count.albums", 1), Strings.count("count.songs", 1)].joined(separator: ", "))
        #expect(LibraryMapper.summary([album(0)]) == Strings.count("count.albums", 1), "sin saber las canciones no se dice «0 canciones»")
        #expect(LibraryMapper.summary([album(3, isLoose: true)]) == Strings.count("count.songs", 3), "solo canciones sueltas: ningún álbum")
    }

    @Test func libraryArtistComesFromTheAPIBeforeTheFirstRead() async throws {
        let fixture = try Fixture(api: Self.api)
        let states = await collect(fixture.pages.states(for: .artist(id: "r.0", library: true))) { $0.content != nil && !$0.isRefreshing }
        guard case .libraryArtist(let artist) = states.last?.content else { Issue.record("Falta el artista"); return }
        #expect(artist.card.title == "Artista API")
        #expect(artist.albums.map(\.card.id) == ["l.api"] && artist.tracks.isEmpty)
        #expect(artist.summary == Strings.count("count.albums", 1))
    }

    /// Si Apple contesta sin el artista se dice, en vez de enseñar una página sin nombre con «0 álbumes».
    @Test(arguments: ["r.vacio", "r.sinnombre"]) func aLibraryArtistMissingFromTheAnswerSaysSo(_ id: String) async throws {
        let fixture = try Fixture(api: Self.api)
        let states = await collect(fixture.pages.states(for: .artist(id: id, library: true))) { ($0.content != nil || $0.errorMessage != nil) && !$0.isRefreshing }
        #expect(states.last?.content == nil && states.last?.errorMessage == Strings.text("error.notFound"))
    }

    // MARK: Búsqueda

    @Test func searchReturnsWhatTheInterfacePaints() async throws {
        let fixture = try await Fixture().synced()
        let found = fixture.pages.searchLibrary("artista 3", limitPerKind: 5)
        #expect(found.artists.first?.title == "Artista 3")
        #expect(found.artists.first?.route == .artist(id: "r.3", library: true))
        #expect(found.songs.count == 5)
        // Las palabras pueden estar en columnas distintas: «Artista 5» en «Álbum 35» también vale.
        #expect(found.songs.allSatisfy { "\($0.title) \($0.artist) \($0.album ?? "")".contains(/\b3/) })
        #expect(found.songs.allSatisfy { $0.artwork != nil })
        #expect(found.albums.allSatisfy { $0.route == .album(id: $0.id, library: true) })
        #expect(fixture.pages.searchLibrary("LÁRG").playlists.map(\.route) == [.playlist(id: "p.2", library: true)])
        #expect(fixture.pages.searchLibrary("").isEmpty && fixture.pages.searchLibrary("zzz").isEmpty)
        #expect(fixture.music.requestCount == 0)
    }
}

@MainActor
@Suite struct LibraryAccountTests {
    private func content(station: String?) -> FakeLibrary.Content {
        var content = FakeLibrary.Content.small(songs: 20, albums: 10, artists: 5)
        content.stationID = station
        return content
    }

    @Test func onlyADigestOfTheAccountIsSaved() async throws {
        let fixture = try Fixture(content(station: stationID("uno")))
        try await fixture.sync()
        let saved = try #require(try fixture.store.library.accountID())
        #expect(saved == AccountIdentity.digest(stationID("uno")) && saved.count == 64 && !saved.contains("uno"))
        #expect(fixture.music.takeRequests().first?.hasPrefix("/v1/me/recommendations") == true, "se pregunta antes de leer nada")
    }

    @Test func anotherAccountStartsFromScratch() async throws {
        let store = LocalStore.inMemory()
        let before = try Fixture(content(station: stationID("uno")), store: store)
        try await before.sync()
        before.service.stop()
        try await store.responses.store(Data("{}".utf8), forKey: "/v1/me/recommendations?l=en-GB")
        try await store.responses.store(Data("{}".utf8), forKey: "/v1/catalog/es/albums/1")

        var other = content(station: stationID("dos"))
        other.albums = [.init(id: "l.otro", title: "De la otra cuenta", artist: "Nadie")]
        other.songs = [LibraryTestSupport.FakeAppleMusic.Content.song(9_000, album: 0, artist: 0, prefix: "otra")]
        other.songs[0].albumID = "l.otro"
        let after = try Fixture(other, store: store)
        #expect(after.pages.cachedState(for: .libraryAlbums)?.content?.cardTitles.count == 10, "hasta preguntar se enseña lo guardado")
        let states = after.pages.states(for: .libraryAlbums)
        try await after.sync()
        let seen = await collect(states) { $0.content?.cardTitles == ["De la otra cuenta"] }
        #expect(seen.last?.content?.cardTitles == ["De la otra cuenta"])
        #expect(try store.library.accountID() == AccountIdentity.digest(stationID("dos")))
        #expect(after.service.lastSync?.isInitial == true)
        #expect(try await store.responses.loadResponse(forKey: "/v1/me/recommendations?l=en-GB") == nil)
        #expect(try await store.responses.loadResponse(forKey: "/v1/catalog/es/albums/1") != nil, "el catálogo no es de nadie")
    }

    @Test func startingOfflineKeepsTheLibrary() async throws {
        let store = LocalStore.inMemory()
        let before = try Fixture(content(station: stationID("uno")), store: store)
        try await before.sync()
        before.service.stop()

        let after = try Fixture(content(station: stationID("uno")), store: store)
        after.music.intercept { _, _ in throw MusicAPIError.transport(URLError(.notConnectedToInternet)) }
        after.service.start()
        #expect(await eventually { after.music.requestCount == 1 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(after.service.lastSync == nil && after.music.requestCount == 1, "sin saber de quién es no se sincroniza")
        #expect(after.pages.cachedState(for: .libraryAlbums)?.content?.cardTitles.count == 10)
        #expect(try store.library.accountID() == AccountIdentity.digest(stationID("uno")))
    }

    @Test func anAccountWithoutPersonalStationKeepsWhatIsThere() async throws {
        let store = LocalStore.inMemory()
        let before = try Fixture(content(station: stationID("uno")), store: store)
        try await before.sync()
        before.service.stop()
        let after = try Fixture(content(station: nil), store: store)
        try await after.sync()
        #expect(after.service.lastSync?.isInitial == false && after.service.lastSync?.changedParts == 0)
        #expect(try store.library.accountID() == AccountIdentity.digest(stationID("uno")))
    }

    @Test func theAccountIsAskedOncePerLaunchAndAgainIfTheSystemChangesToken() async throws {
        let fixture = try Fixture(content(station: stationID("uno")))
        fixture.tokens.note("primero")
        try await fixture.service.verifyAccount()
        fixture.tokens.note("primero")
        try await fixture.service.verifyAccount()
        #expect(fixture.music.requestCount == 1)
        fixture.tokens.note("segundo")
        fixture.music.change { $0.stationID = stationID("dos") }
        try await fixture.service.verifyAccount()
        #expect(fixture.music.requestCount == 2)
        #expect(try fixture.store.library.accountID() == AccountIdentity.digest(stationID("dos")))
    }

    /// La sincronización y una orden del usuario llegan a la vez con la cuenta por comprobar.
    @Test func comprobarLaCuentaALaVezLaOlvidaUnaSolaVez() async throws {
        let fixture = try Fixture(content(station: stationID("uno")))
        fixture.tokens.note("primero")
        try await fixture.service.verifyAccount()
        let forgotten = Shared(0)
        fixture.service.willForgetAccount = { _ in forgotten.withLock { $0 += 1 } }
        _ = fixture.music.takeRequests()
        fixture.tokens.note("segundo")
        fixture.music.change { $0.stationID = stationID("dos") }
        let service = fixture.service
        async let one: Void = service.verifyAccount()
        async let other: Void = service.verifyAccount()
        _ = try await (one, other)
        #expect(forgotten.withLock { $0 } == 1)
        #expect(fixture.music.takeRequests().count == 1)
        #expect(try fixture.store.library.accountID() == AccountIdentity.digest(stationID("dos")))
    }

    /// El token cambia cuando la comprobación en marcha ya ha preguntado: quien se había sumado a ella
    /// no puede darla por buena.
    @Test func quienSeSumaAUnaComprobaciónNoHeredaUnaCuentaVieja() async throws {
        let fixture = try Fixture(content(station: stationID("uno")))
        fixture.tokens.note("primero")
        try await fixture.service.verifyAccount()
        let (tokens, music) = (fixture.tokens, fixture.music)
        let changes = Shared(0)
        fixture.service.willForgetAccount = { _ in
            guard changes.withLock({ $0 += 1; return $0 }) == 1 else { return }
            music.change { $0.stationID = stationID("tres") }
            tokens.note("tercero")
        }
        fixture.tokens.note("segundo")
        fixture.music.change { $0.stationID = stationID("dos") }
        let service = fixture.service
        async let one: Void = service.verifyAccount()
        async let other: Void = service.verifyAccount()
        _ = try await (one, other)
        #expect(try fixture.store.library.accountID() == AccountIdentity.digest(stationID("tres")))
    }
}

/// Tras cada orden del usuario se avisa a todas las páginas montadas, que pueden ser dos docenas.
@MainActor
@Suite("Páginas montadas al editar la biblioteca")
struct EditedPagesTests {
    private let reads = Shared(0)

    private func loader(_ service: LibraryService) -> LibraryRouteLoader {
        let reads = reads
        let page = LibraryPage(requires: [], dependsOn: [.songs]) { _, _ in
            let count = reads.withLock { $0 += 1; return $0 }
            return .grid(title: "Lectura \(count)", [])
        }
        return LibraryRouteLoader(name: "prueba", page: page, library: service) { _ in fatalError("no hay que pedir nada") }
    }

    private var count: Int { reads.withLock { $0 } }

    @Test func laQueNadieMiraNoSeLeeHastaQueSePide() async throws {
        let loader = loader(try Fixture().service)
        #expect(loader.cachedState()?.content?.title == "Lectura 1")
        for _ in 0..<3 { loader.libraryEdited([.songs]) }
        loader.libraryEdited([.playlists])
        #expect(count == 1, "nadie la mira: no cuesta nada")
        #expect(loader.cachedState()?.content?.title == "Lectura 2", "al pedirla está al día")
        #expect(loader.cachedState()?.content?.title == "Lectura 2")
        loader.libraryEdited([.songs])
        let states = loader.subscribe()
        #expect(await collect(states) { _ in true }.first?.content?.title == "Lectura 3", "y al volver a ella también")
    }

    @Test func laQueSeEstáViendoSeLeeEnseguida() async throws {
        let loader = loader(try Fixture().service)
        let states = loader.subscribe()
        loader.libraryEdited([.songs])
        #expect(loader.cachedState()?.content?.title == "Lectura 1", "fuera del hilo principal: hasta que llega, lo de antes")
        #expect(await collect(states) { $0.content?.title == "Lectura 2" }.last?.content?.title == "Lectura 2")
        #expect(count == 2)
    }
}

/// Lo que enseña una página se quita de la biblioteca con ella abierta, aquí en otro dispositivo.
@MainActor
@Suite("Páginas de lo que ya no está")
struct RemovedElsewhereTests {
    @Test func seDiceYNoSePideAApple() async throws {
        let server = StubServer { _, _ in .init(status: 404) }
        let fixture = try await Fixture(api: server).synced()
        let route = Route.playlist(id: "p.1", library: true)
        let page = PageModel(route: route, source: fixture.pages)
        page.activate(paint: nil)
        #expect(page.state.content?.title == "Corta")
        fixture.music.change { $0.playlists.removeAll { $0.id == "p.1" } }
        try await fixture.sync()
        #expect(await eventually { await page.state.content == .placeholder(title: "Corta", message: Strings.text("page.removed"), symbol: "minus.circle") })
        #expect(page.state.errorMessage == nil && !server.received.contains { $0.path.contains("/playlists/") })
        // ⌘R no se queda esperando, y si vuelve a aparecer, se ve.
        page.reload()
        #expect(await eventually { await !page.isReloading })
        page.deactivate()
    }

    /// No es lo mismo que cambiar de cuenta: entonces no se sabe si está, y lo dice Apple.
    @Test func conLaBibliotecaVacíaNoSeDaPorQuitado() async throws {
        let server = StubServer { _, _ in .init(status: 404) }
        let fixture = try await Fixture(api: server).synced()
        let states = fixture.pages.states(for: .album(id: "l.a0", library: true))
        try await fixture.store.library.removeAll()
        fixture.service.onChange?([.albums, .songs, .playlists, .artists])
        #expect(await collect(states) { $0.content == nil }.last?.errorMessage != nil)
        #expect(server.count(path: "/v1/me/library/albums/l.a0") == 1)
    }
}

/// ⌘R en las páginas de la biblioteca.
@MainActor
@Suite struct LibraryReloadTests {
    private nonisolated static let offline = MusicAPIError.transport(URLError(.notConnectedToInternet))

    /// Abre la página, la recarga y devuelve lo que se ha visto hasta que Apple contesta.
    private func reload(_ route: Route, in fixture: Fixture) async -> [PageState] {
        let states = fixture.pages.states(for: route)
        fixture.pages.reload(route)
        #expect(fixture.pages.cachedState(for: route)?.isRefreshing == true, "se tiene que notar que está recargando")
        return await collect(states) { !$0.isRefreshing }
    }

    @Test func itAsksAppleAndShowsWhatHasChanged() async throws {
        let fixture = try await Fixture().synced()
        fixture.music.change { $0.addAlbum(7_777, songs: 2) }
        let page = PageModel(route: .libraryAlbums, source: fixture.pages)
        page.activate(paint: nil)
        page.reload()
        #expect(page.isReloading)
        #expect(await eventually { await MainActor.run { !page.isReloading && page.state.content?.cardTitles.contains("Álbum 7777") == true } })
        #expect(page.state.errorMessage == nil && fixture.music.requestCount > 0)
        page.deactivate()
    }

    @Test(arguments: [Route.libraryAlbums, .librarySongs, .playlist(id: "p.2", library: true)])
    func withoutNetworkItKeepsWhatIsShownAndSaysSo(_ route: Route) async throws {
        let fixture = try await Fixture().synced()
        _ = await reload(route, in: fixture)
        let before = try #require(fixture.pages.cachedState(for: route)?.content)
        fixture.music.intercept { _, _ in throw Self.offline }
        let last = await reload(route, in: fixture).last
        #expect(last?.errorMessage == Strings.text("error.offline"))
        // Los datos de la cabecera pueden acabar de llegar: se compara lo que hay en la lista.
        #expect(last?.content?.title == before.title && last?.content?.trackTitles == before.trackTitles && last?.content?.cardTitles == before.cardTitles)
        #expect(before.trackTitles.count + before.cardTitles.count > 0)

        // Al volver más tarde a la página, el aviso no sigue ahí; y si ya hay red, recargar tampoco lo saca.
        #expect(await collect(fixture.pages.states(for: route)) { _ in true }.first?.errorMessage == nil)
        fixture.music.intercept(nil)
        #expect(await reload(route, in: fixture).last?.errorMessage == nil)
    }

    /// Se quita algo mientras Apple contesta: no hay que esperar a que acabe para verlo.
    @Test func whatIsRemovedMeanwhileDisappearsAtOnce() async throws {
        let fixture = try await Fixture().synced(), gate = Gate()
        let page = PageModel(route: .libraryAlbums, source: fixture.pages)
        page.activate(paint: nil)
        #expect(await eventually { await page.state.content?.cardTitles.count == 120 })
        fixture.music.intercept { _, _ in
            await gate.wait()
            return nil
        }
        page.reload()
        #expect(page.isReloading)
        _ = try fixture.store.library.applyEdit(.removeAlbum(.init(id: "l.a7")))
        fixture.service.onChange?([.albums, .songs])
        #expect(await eventually { await page.state.content?.cardTitles.contains("Álbum 7") == false })
        #expect(page.isReloading, "aún está preguntando")
        gate.open()
        page.deactivate()
    }

    @Test func reloadingTwiceInARowAsksOnce() async throws {
        let fixture = try await Fixture().synced()
        _ = await reload(.libraryAlbums, in: fixture)
        let once = fixture.music.takeRequests().count
        let states = fixture.pages.states(for: .libraryAlbums)
        fixture.pages.reload(.libraryAlbums)
        fixture.pages.reload(.libraryAlbums)
        _ = await collect(states) { !$0.isRefreshing }
        #expect(fixture.music.requestCount <= once)
    }
}

@MainActor
@Suite struct LibrarySearchPageTests {
    /// Los «Ver todo» de álbumes, artistas y playlists: lo mismo que encuentra el buscador, sin su tope.
    @Test func theOtherKindsHaveTheirOwnPagesAndAskNothing() async throws {
        let fixture = try await Fixture().synced()
        func cards(_ route: Route) -> [MediaCard]? {
            guard case .grid(_, let cards) = fixture.pages.cachedState(for: route)?.content else { return nil }
            return cards
        }
        let found = fixture.pages.searchLibrary("a", limitPerKind: 500)
        #expect(!found.albums.isEmpty && cards(LibraryPage.searchAlbumsRoute(term: "a")) == found.albums)
        #expect(!found.artists.isEmpty && cards(LibraryPage.searchArtistsRoute(term: "a")) == found.artists)
        let lists = fixture.pages.searchLibrary("larg", limitPerKind: 500).playlists
        #expect(!lists.isEmpty && cards(LibraryPage.searchPlaylistsRoute(term: "larg")) == lists)
        #expect(fixture.music.requestCount == 0)
    }

    @Test func theFoundSongsAreAPageThatPlaysAndAsksNothing() async throws {
        let fixture = try await Fixture().synced()
        let route = LibraryPage.searchRoute(term: "artista 3")
        guard case .tracks(let title, let rows) = fixture.pages.cachedState(for: route)?.content else { Issue.record("Falta la lista"); return }
        #expect(title == "artista 3")
        // Las mismas que encuentra el buscador, pero sin su tope.
        let found = fixture.pages.searchLibrary("artista 3", limitPerKind: 500).songs
        try #require(rows == found && rows.count > 5)
        let queue = PlayableMapper.queue(startingAt: rows[2], in: fixture.pages.cachedState(for: route)?.content)
        #expect(queue.start == 2 && queue.tracks.count == rows.filter(\.isPlayable).count)
        #expect(fixture.music.requestCount == 0)
    }
}
