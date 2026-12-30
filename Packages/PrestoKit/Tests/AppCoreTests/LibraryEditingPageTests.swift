import Foundation
import LibrarySync
import LibraryTestSupport
import MusicAPI
import PrestoUI
import Store
import Testing
@testable import AppCore

// La edición tal como la ve la interfaz, con el cliente de verdad contra un servidor de mentira.

private extension PageContent {
    var rowList: [TrackRow] {
        switch self {
        case .tracks(_, let rows), .detail(_, let rows, _): rows
        default: []
        }
    }
}

private let firstSong = "i.s1000000"
private let secondSong = "i.s1000001"

@MainActor
private struct App {
    let store: LocalStore
    let stub: StubServer
    let fake: LibraryTestSupport.FakeAppleMusic
    let service: LibraryService
    let editor: LibraryEditor
    let pages: LivePageSource

    init(
        _ content: LibraryTestSupport.FakeAppleMusic.Content = .small(songs: 6, albums: 2, artists: 2), isEnabled: Bool = true,
        clientAllowsWrites: Bool? = nil, onDisk: Bool = false, write: @escaping @Sendable (URL) -> StubServer.Reply = { _ in .init(status: 204, body: Data()) }
    ) async throws {
        store = onDisk ? try LocalStore.temporary() : LocalStore.inMemory()
        stub = StubServer { url, _ in url.path == "/v1/me/storefront" ? .json(Sample.storefront) : write(url) }
        let allows = clientAllowsWrites ?? isEnabled
        let stub = stub
        let access = APIAccess(state: store.state, preferredLanguages: ["es-ES"]) { context in
            MusicAPIClient(
                developerTokens: FakeTokens(), userTokens: FakeTokens(), storefront: context?.storefront, language: context?.language, session: stub.session,
                retryPolicy: RetryPolicy(rateLimitRetries: 0, transientRetries: 0, baseDelay: 0.01, maximumDelay: 0.05), allowsWrites: allows
            )
        }
        fake = LibraryTestSupport.FakeAppleMusic(content)
        service = LibraryService(store: store.library, transport: fake)
        editor = LibraryEditor(library: service, transport: AppLibraryTransport(access: access), isEnabled: isEnabled)
        try await LibrarySynchronizer(library: store.library, transport: fake).sync()
        pages = LivePageSource(access: access, cache: store.responses, library: service)
        pages.editor = editor
    }

    var writes: [String] { stub.methods.filter { $0 != "GET" } }

    func snapshot() throws -> [String] {
        let library = store.library
        var lines = try library.songs().map { "canción \($0.id) \($0.title)" }
        lines += try library.albums().map { "álbum \($0.id)" }
        for case .playlist(let playlist) in try library.playlistTree() {
            lines.append("playlist \(playlist.id) \(playlist.name)")
            lines += try library.tracks(ofPlaylist: playlist.id).map { "  \($0.position) \($0.song.id)" }
        }
        lines += try ["91000000", "500"].filter { try library.isFavorite(.song, .init(id: $0, catalogID: $0)) }.map { "favorita \($0)" }
        return lines
    }

    func rows(_ route: Route) -> [TrackRow] { pages.cachedState(for: route)?.content?.rowList ?? [] }
}

private let catalogRow = TrackRow(id: "500", number: 1, title: "Del catálogo", artist: "Artista Nuevo", durationMs: 1000)
private let catalogTarget = LibraryTarget.track(catalogRow, route: .album(id: "70", library: false))
private let catalogAlbum = LibraryTarget.card(MediaCard(id: "70", title: "Disco nuevo", subtitle: "Artista Nuevo", route: .album(id: "70", library: false)))
private let catalogPlaylist = LibraryTarget.card(MediaCard(id: "pl.x", title: "Lista ajena", route: .playlist(id: "pl.x", library: false)))
private let ownPlaylist = LibraryTarget.card(MediaCard(id: "p.1", title: "Corta", route: .playlist(id: "p.1", library: true)))
private let libraryAlbum = LibraryTarget.card(MediaCard(id: "l.a0", title: "Álbum 0", route: .album(id: "l.a0", library: true)))

private func libraryTarget(_ id: String, route: Route = .librarySongs) -> LibraryTarget {
    .track(TrackRow(id: id, title: "x", artist: "y"), route: route)
}

/// Todas las órdenes que puede dar la interfaz, cada una sobre algo que la admite.
private let everyCommand: [(LibraryCommand, LibraryTarget)] = [
    (.addToLibrary, catalogTarget), (.addToLibrary, catalogAlbum), (.addToLibrary, catalogPlaylist),
    (.removeFromLibrary, libraryTarget(firstSong)), (.removeFromLibrary, libraryAlbum), (.removeFromLibrary, ownPlaylist),
    (.setFavorite(true), libraryTarget(firstSong)), (.createPlaylist(name: "Nueva"), catalogTarget),
    (.renamePlaylist(name: "Otra"), ownPlaylist), (.addToPlaylist(id: "p.1"), catalogTarget),
    (.removeFromPlaylist, libraryTarget(secondSong, route: .playlist(id: "p.1", library: true))),
]

enum Failure: CaseIterable, Sendable {
    case offline, unauthorized, forbidden, notFound, rateLimited, serverError, unavailable

    fileprivate var reply: StubServer.Reply {
        switch self {
        case .offline: .offline
        case .unauthorized: .init(status: 401)
        case .forbidden: .init(status: 403)
        case .notFound: .init(status: 404)
        case .rateLimited: .init(status: 429)
        case .serverError: .init(status: 500)
        case .unavailable: .init(status: 503)
        }
    }
}

@MainActor
@Suite("Álbum y artista de la canción que suena")
struct SongLinksTests {
    private nonisolated func catalogSong(album: String? = "70", artist: String? = "80") -> StubServer.Reply {
        var song = Sample.song("91000000", library: false)
        song["relationships"] = [
            "albums": ["data": album.map { [["id": $0, "type": "albums"]] } ?? []],
            "artists": ["data": artist.map { [["id": $0, "type": "artists"]] } ?? []],
        ]
        return .json(Sample.page([song]))
    }

    @Test("Una de la biblioteca sale de ella, sin red")
    func fromTheLibrary() async throws {
        let app = try await App()
        let song = try #require(try app.store.library.song(id: firstSong))
        let links = await app.pages.links(ofSong: [firstSong, "500"])
        #expect(links == SongLinks(album: .album(id: try #require(song.albumID), library: true), artist: .artist(id: try #require(song.artistID), library: true)))
        #expect(app.stub.received.isEmpty)
    }

    @Test("Una del catálogo se pregunta una vez y se recuerda")
    func fromTheCatalog() async throws {
        let app = try await App { _ in catalogSong() }
        let expected = SongLinks(album: .album(id: "70", library: false), artist: .artist(id: "80", library: false))
        #expect(await app.pages.links(ofSong: ["500"]) == expected)
        #expect(await app.pages.links(ofSong: ["500"]) == expected)
        #expect(app.stub.received.filter { $0.path.hasSuffix("/songs/500") }.count == 1)
        #expect(app.writes.isEmpty)
    }

    /// El «…» de la cápsula no sabe de qué página salió la canción: la pide como si fuera de Inicio.
    @Test("Las órdenes de la biblioteca valen para lo que suena, venga de donde venga")
    func libraryCommands() async throws {
        let app = try await App(isEnabled: true)
        let saved = try #require(app.pages.libraryMenu(for: libraryTarget(firstSong, route: .home)))
        #expect(saved.membership == .canRemove && saved.isFavorite != nil && saved.playlists != nil && !saved.canRemoveFromPlaylist)
        let new = LibraryTarget.track(catalogRow, route: .home)
        #expect(app.pages.libraryMenu(for: new)?.membership == .canAdd)
        app.pages.editLibrary(.addToLibrary, on: new)
        #expect(app.pages.libraryMenu(for: new)?.membership != .canAdd)
        await app.editor.idle()
        #expect(app.writes == ["POST"])
    }

    @Test("Sin red, o si Apple no lo dice, queda sin enlace y no se recuerda")
    func unknown() async throws {
        let offline = try await App { _ in .offline }
        #expect(await offline.pages.links(ofSong: ["500"]) == SongLinks())
        #expect(await offline.pages.links(ofSong: ["500"]) == SongLinks())
        #expect(offline.stub.received.filter { $0.path.hasSuffix("/songs/500") }.count == 2)
        let partial = try await App { _ in catalogSong(artist: nil) }
        #expect(await partial.pages.links(ofSong: ["500"]) == SongLinks(album: .album(id: "70", library: false)))
        #expect(await partial.pages.links(ofSong: []) == SongLinks())
    }
}

@MainActor
@Suite("Edición desde la interfaz")
struct LibraryEditingPageTests {
    @Test(arguments: Failure.allCases)
    func cadaErrorDeshaceCadaOrdenYAvisa(failure: Failure) async throws {
        let app = try await App { _ in failure.reply }
        let notices = app.pages.libraryNotices()
        let before = try app.snapshot()
        for (command, target) in everyCommand {
            let sent = app.writes.count
            app.pages.editLibrary(command, on: target)
            #expect(try app.snapshot() != before, "\(command): no se ve al momento")
            await app.editor.idle()
            #expect(try app.snapshot() == before, "\(command): no se deshace")
            #expect(app.writes.count > sent, "\(command): no se envía")
        }
        #expect(app.store.library.pendingEditCount == 0)
        let received = await collect(notices, timeout: .milliseconds(300)) { _ in false }
        #expect(received.count == everyCommand.count)
    }

    @Test func conTodoBienCadaOrdenSeQuedaYSeEnvíaUnaVez() async throws {
        let app = try await App()
        for (command, target) in everyCommand.filter({ $0.0 != .removeFromLibrary && $0.0 != .createPlaylist(name: "Nueva") }) {
            app.pages.editLibrary(command, on: target)
            await app.editor.idle()
        }
        #expect(app.writes == ["POST", "POST", "POST", "POST", "PATCH", "POST", "DELETE"])
        #expect(app.stub.received.filter { $0.path != "/v1/me/storefront" }.map(\.path).prefix(4) == [
            "/v1/me/library", "/v1/me/library", "/v1/me/library", "/v1/me/favorites",
        ])
        #expect(try app.store.library.playlist(id: "p.1")?.name == "Otra")
    }

    // MARK: Interruptor apagado

    @Test func apagadoNoHayMenúsNiPeticionesQueNoSeanGETNiCambios() async throws {
        let app = try await App(isEnabled: false)
        let before = try app.snapshot()
        #expect(!app.pages.canEditLibrary)
        for (command, target) in everyCommand {
            #expect(app.pages.libraryMenu(for: target) == nil)
            app.pages.editLibrary(command, on: target)
        }
        await app.editor.idle()
        #expect(app.writes.isEmpty)
        #expect(app.stub.received.isEmpty)
        #expect(try app.snapshot() == before)
    }

    /// La segunda cerradura: aunque el editor se activara por error, el cliente no envía.
    @Test func conElClienteCerradoNoSaleNadaYSeDeshace() async throws {
        let app = try await App(isEnabled: true, clientAllowsWrites: false)
        let before = try app.snapshot()
        for (command, target) in everyCommand {
            app.pages.editLibrary(command, on: target)
        }
        await app.editor.idle()
        #expect(app.writes.isEmpty)
        #expect(try app.snapshot() == before)
    }

    // MARK: Lo que se ve

    @Test func lasPáginasYLaBarraLateralCambianEnElActo() async throws {
        let app = try await App()
        #expect(app.rows(.librarySongs).count == 6)
        let songs = app.pages.states(for: .librarySongs)
        _ = app.rows(.playlist(id: "p.1", library: true))
        app.pages.editLibrary(.removeFromLibrary, on: libraryTarget(firstSong))
        #expect(app.rows(.librarySongs).count == 5)
        app.pages.editLibrary(.addToPlaylist(id: "p.1"), on: catalogTarget)
        #expect(app.rows(.playlist(id: "p.1", library: true)).last?.title == "Del catálogo")
        app.pages.editLibrary(.renamePlaylist(name: "Otra"), on: ownPlaylist)
        #expect(app.pages.cachedState(for: .playlist(id: "p.1", library: true))?.content?.title == "Otra")
        let sidebar = await collect(app.pages.sidebarPlaylists()) { _ in true }
        #expect(sidebar.first?.map(\.name).contains("Otra") == true)
        let states = await collect(songs) { $0.content?.rowList.count == 5 }
        #expect(states.last?.content?.rowList.count == 5)
        await app.editor.idle()
    }

    @Test func loReciénAñadidoDelCatálogoLlevaAlCatálogoYSePuedeReproducir() async throws {
        let app = try await App()
        app.pages.editLibrary(.addToLibrary, on: catalogAlbum)
        app.pages.editLibrary(.addToLibrary, on: catalogPlaylist)
        app.pages.editLibrary(.addToLibrary, on: catalogTarget)
        let recent = app.pages.cachedState(for: .recentlyAdded)?.content?.cards ?? []
        #expect(recent.first { $0.title == "Disco nuevo" }?.route == .album(id: "70", library: false))
        #expect(recent.first { $0.title == "Lista ajena" }?.route == .playlist(id: "pl.x", library: false))
        let row = try #require(app.rows(.librarySongs).first { $0.title == "Del catálogo" })
        #expect(PlayableMapper.track(row)?.id == "500")
        await app.editor.idle()
    }

    // MARK: Menús

    @Test func cadaCosaOfreceLoSuyo() async throws {
        let app = try await App()
        let library = try #require(app.pages.libraryMenu(for: libraryTarget(firstSong)))
        #expect(library.membership == .canRemove && library.isFavorite == false && !library.canRemoveFromPlaylist)
        #expect(library.playlists?.map(\.name) == ["Corta", "Larga", "Vacía"])
        let catalog = try #require(app.pages.libraryMenu(for: catalogTarget))
        #expect(catalog.membership == .canAdd && catalog.isFavorite == false && catalog.playlists?.count == 3)
        #expect(app.pages.libraryMenu(for: libraryTarget(firstSong, route: .playlist(id: "p.1", library: true)))?.canRemoveFromPlaylist == true)

        let album = try #require(app.pages.libraryMenu(for: libraryAlbum))
        #expect(album.membership == .canRemove && album.playlists != nil && !album.canRename)
        #expect(app.pages.libraryMenu(for: catalogAlbum)?.membership == .canAdd)

        let own = try #require(app.pages.libraryMenu(for: ownPlaylist))
        #expect(own.membership == .canRemove && own.canRename && own.isOwnPlaylist && own.playlists == nil)
        let other = try #require(app.pages.libraryMenu(for: catalogPlaylist))
        #expect(other.membership == .canAdd && !other.canRename && !other.isOwnPlaylist)

        #expect(app.pages.libraryMenu(for: .card(MediaCard(id: "ra.1", title: "Emisora", route: .station(id: "ra.1")))) == nil)
        #expect(app.pages.libraryMenu(for: .card(MediaCard(id: "1", title: "Artista", route: .artist(id: "1", library: false)))) == nil)
        let song = MediaCard(id: "500", title: "x", playable: .track(catalogRow))
        #expect(app.pages.libraryMenu(for: .card(song))?.membership == .canAdd)

        app.pages.editLibrary(.addToLibrary, on: catalogTarget)
        app.pages.editLibrary(.setFavorite(true), on: catalogTarget)
        let after = try #require(app.pages.libraryMenu(for: catalogTarget))
        #expect(after.membership == .canRemove && after.isFavorite == true)
        await app.editor.idle()
    }

    // MARK: Cuánto tarda

    /// La orden entera tal como la da la interfaz: cambio en SQLite y relectura de la página que se
    /// está viendo, todo en el hilo principal.
    @Test func conLaPáginaAbiertaTambiénCabeEnUnFotograma() async throws {
        let app = try await App(.realSize, onDisk: true)
        let songs = app.pages.states(for: .librarySongs)
        let all = await collect(songs) { ($0.content?.rowList.count ?? 0) > 100 }
        #expect(all.last?.content?.rowList.count == 3_031)
        let watching = Task { for await _ in app.pages.states(for: .librarySongs) {} }
        let elapsed = ContinuousClock().measure { app.pages.editLibrary(.removeFromLibrary, on: libraryTarget(firstSong)) }
        let milliseconds = Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000
        print("Orden con la página de 3.031 canciones abierta: \((milliseconds * 100).rounded() / 100) ms")
        #expect(app.rows(.librarySongs).count == 3_030)
        #expect(milliseconds < 200)
        watching.cancel()
        await app.editor.idle()
    }
}
