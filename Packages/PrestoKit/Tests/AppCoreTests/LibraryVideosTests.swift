import Foundation
import LibrarySync
import LibraryTestSupport
import MusicAPI
import PrestoUI
@testable import Store
import Synchronization
import Testing
@testable import AppCore

// Todo contra un servidor de mentira: ninguna de estas pruebas sale a la red ni toca una cuenta.

/// La lista de videoclips que tiene Apple y lo que contesta a las órdenes.
private final class FakeVideos: Sendable {
    struct State {
        /// `i.…` y su número de catálogo.
        var listed = [("i.ana", "11", "Ana"), ("i.eva", "13", "Eva")]
        var status = 204
        /// Si el vídeo sigue en la biblioteca cuando se pregunta por él.
        var isStillThere = true
        var gate: Gate?
        /// La lista no llega hasta que se abre.
        var listGate: Gate?
    }

    let state = Mutex(State())

    func reply(_ url: URL, _ previous: Int) -> StubServer.Reply {
        state.withLock { state in
            switch url.path {
            case "/v1/me/storefront": return .json(Sample.storefront)
            case "/v1/me/library/music-videos", "/v1/me/library/pins":
                var reply = StubServer.Reply.json(Sample.page(state.listed.map { Self.video($0.0, $0.1, $0.2) }))
                reply.gate = state.listGate
                return reply
            case "/v1/me/library":
                var reply = state.status < 300 ? StubServer.Reply.json(["data": [["id": "i.nuevo", "type": "library-music-videos"]]]) : .init(status: state.status)
                reply.gate = state.gate
                return reply
            // Primero se quita y después, si ha fallado, se pregunta por él en la misma dirección.
            case let path where path.hasPrefix("/v1/me/library/music-videos/"):
                guard previous == 0 else { return state.isStillThere ? .json(Sample.page([Self.video("i.ana", "11", "Ana")])) : .init(status: 404) }
                return .init(status: state.status, body: Data(), gate: state.gate)
            default: return .init(status: 404)
            }
        }
    }

    private static func video(_ id: String, _ catalogID: String, _ name: String) -> [String: Any] {
        [
            "id": id, "type": "library-music-videos",
            "attributes": ["name": name, "artistName": "Artista", "playParams": ["id": id, "kind": "musicVideo", "isLibrary": true, "catalogId": catalogID]],
            "relationships": [
                "catalog": ["data": [["id": catalogID, "type": "music-videos", "attributes": ["name": name, "artistName": "Artista"]]]],
                // Con álbum sale en la barra lateral si está fijado.
                "albums": ["data": [["id": "l.\(name)", "type": "library-albums", "attributes": ["name": name, "artistName": "Artista"]]]],
            ],
        ]
    }
}

@MainActor
private final class App {
    let videos = FakeVideos(), store = LocalStore.inMemory()
    let stub: StubServer
    let editor: LibraryEditor
    let service: LibraryService
    let access: APIAccess
    let pages: LivePageSource
    var now = Date(timeIntervalSince1970: 1_800_000_000)

    init() async throws {
        let videos = videos, stub = StubServer { videos.reply($0, $1) }
        self.stub = stub
        try store.state.set(testContext, for: .apiContext)
        access = APIAccess(state: store.state, preferredLanguages: ["es-ES"]) { context in
            MusicAPIClient(
                developerTokens: FakeTokens(), userTokens: FakeTokens(), storefront: context?.storefront, language: context?.language, session: stub.session,
                retryPolicy: RetryPolicy(rateLimitRetries: 0, transientRetries: 0, baseDelay: 0.01, maximumDelay: 0.05), allowsWrites: true
            )
        }
        service = LibraryService(store: store.library, transport: LibraryTestSupport.FakeAppleMusic(.small(songs: 6, albums: 2, artists: 2)))
        try await service.verifyAccount()
        final class Clock { var now: () -> Date = Date.init }
        let clock = Clock()
        editor = LibraryEditor(library: service, transport: AppLibraryTransport(access: access), editing: .fixed(true), now: { clock.now() })
        pages = LivePageSource(access: access, cache: store.responses, library: service)
        pages.editor = editor
        clock.now = { [unowned self] in now }
    }

    var titles: [String] { pages.cachedState(for: .libraryMusicVideos)?.content?.cardTitles ?? [] }
    var writes: [String] {
        zip(stub.methods, stub.received).filter { $0.0 != "GET" }.map { method, url in
            let ids = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name.hasPrefix("ids") }
            return "\(method) \(url.path)" + (ids.map { " \($0.name)=\($0.value ?? "")" } ?? "")
        }
    }

    /// La página, recién pedida a Apple.
    @discardableResult
    func load(_ route: Route = .libraryMusicVideos) async -> [MediaCard] {
        for await state in pages.states(for: route) where !state.isRefreshing {
            if case .grid(_, let cards) = state.content { return cards }
        }
        return []
    }

    /// Sin pedir nada más, espera a lo que ya se esté pidiendo.
    func settled() async {
        while pages.isLoading { await turn() }
        await editor.idle()
    }

    func card(_ title: String) throws -> LibraryTarget {
        guard case .grid(_, let cards) = pages.cachedState(for: .libraryMusicVideos)?.content else { throw CancellationError() }
        return .card(try #require(cards.first { $0.title == title }))
    }
}

/// El mismo vídeo, visto en el catálogo.
private func found(_ id: String, _ title: String = "Bea") -> LibraryTarget {
    .track(TrackRow(id: id, title: title, artist: "Artista", isVideo: true), route: .search)
}

@MainActor
@Suite("Videoclips de la biblioteca")
struct LibraryVideosTests {
    @Test func quitarUnoSeVeEnElActoYAunqueAppleTardeEnEnterarse() async throws {
        let app = try await App()
        await app.load()
        #expect(app.titles == ["Ana", "Eva"])
        #expect(app.pages.libraryMenu(for: try app.card("Ana"))?.membership == .canRemove)
        #expect(app.pages.libraryMenu(for: found("11"))?.membership == .canRemove, "visto en el catálogo es el mismo")
        let revision = app.service.revision.value
        app.pages.editLibrary(.removeFromLibrary, on: try app.card("Ana"))
        await app.editor.applied()
        #expect(app.titles == ["Eva"] && app.service.revision.value > revision, "sin esperar a Apple, y los menús se enteran")
        #expect(app.pages.libraryMenu(for: found("11"))?.membership == .canAdd)
        await app.editor.idle()
        #expect(app.writes == ["DELETE /v1/me/library/music-videos/i.ana"])
        // Su lista aún lo trae.
        #expect(await app.load().map(\.title) == ["Eva"])
        #expect(await app.load(.pins).map(\.title) == ["Eva"], "tampoco en la página de fijados")
        // Pasado un rato manda lo que diga ella: se ha vuelto a añadir en otro sitio.
        app.now += LibraryStore.confirmedEditLifetime + 1
        #expect(app.titles == ["Ana", "Eva"])
    }

    @Test func siAppleLoRechazaVuelveYSeAvisa() async throws {
        let app = try await App()
        app.videos.state.withLock { $0.status = 403 }
        await app.load()
        let notices = app.pages.libraryNotices()
        app.pages.editLibrary(.removeFromLibrary, on: try app.card("Ana"))
        app.pages.editLibrary(.addToLibrary, on: found("12"))
        await app.editor.applied()
        #expect(app.titles == ["Bea", "Eva"])
        await app.editor.idle()
        #expect(app.titles == ["Ana", "Eva"])
        #expect(await collect(notices, turns: 30) { _ in false }.count { !$0.isSpokenOnly } == 2)
    }

    /// De uno que ya no está Apple contesta 500, no 404: se mira antes de dar la orden por fallida.
    @Test(arguments: [true, false]) func quitarUnoQueYaNoEstaba(_ isStillThere: Bool) async throws {
        let app = try await App()
        app.videos.state.withLock { ($0.status, $0.isStillThere) = (500, isStillThere) }
        await app.load()
        let notices = app.pages.libraryNotices()
        app.pages.editLibrary(.removeFromLibrary, on: try app.card("Ana"))
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.titles == (isStillThere ? ["Ana", "Eva"] : ["Eva"]))
        #expect(await collect(notices, turns: 30) { _ in false }.filter { !$0.isSpokenOnly }.map(\.message) == (isStillThere ? [Strings.text("edit.unconfirmed")] : []))
    }

    @Test func añadirUnoDelCatálogoYQuitarloEnseguida() async throws {
        let app = try await App(), gate = Gate()
        app.videos.state.withLock { $0.gate = gate }
        await app.load()
        #expect(app.pages.libraryMenu(for: found("12")) == LibraryMenuState(membership: .canAdd, playlists: []))
        app.pages.editLibrary(.addToLibrary, on: found("12"))
        app.pages.editLibrary(.addToLibrary, on: found("12"))
        await app.editor.applied()
        #expect(app.titles == ["Ana", "Bea", "Eva"], "por título, y una vez")
        #expect(app.pages.libraryMenu(for: try app.card("Bea"))?.membership == .canRemove)
        app.pages.editLibrary(.removeFromLibrary, on: try app.card("Bea"))
        await app.editor.applied()
        #expect(app.titles == ["Ana", "Eva"])
        gate.open()
        await app.editor.idle()
        #expect(app.writes == ["POST /v1/me/library ids[music-videos]=12", "DELETE /v1/me/library/music-videos/i.nuevo"], "con el identificador que ha dado Apple")
        #expect(app.titles == ["Ana", "Eva"])
    }

    /// What was waiting behind the one that fails goes with it. It used to stay in the queue, and the app froze for good.
    @Test func addingOneThatIsRemovedMeanwhileAndFails() async throws {
        let app = try await App(), gate = Gate()
        app.videos.state.withLock { ($0.status, $0.gate) = (403, gate) }
        await app.load()
        let notices = app.pages.libraryNotices()
        app.pages.editLibrary(.addToLibrary, on: found("12"))
        await app.editor.applied()
        app.pages.editLibrary(.removeFromLibrary, on: try app.card("Bea"))
        // Another order behind, on something else, still goes out.
        app.pages.editLibrary(.removeFromLibrary, on: try app.card("Ana"))
        await app.editor.applied()
        #expect(app.titles == ["Eva"])
        gate.open()
        await app.editor.idle()
        #expect(Set(app.writes) == ["POST /v1/me/library ids[music-videos]=12", "DELETE /v1/me/library/music-videos/i.ana"], "what was never added is not removed")
        #expect(app.titles == ["Ana", "Eva"])
        #expect(await collect(notices, turns: 30) { _ in false }.count { !$0.isSpokenOnly } == 2, "one for each order that Apple turned down")
    }

    /// The local database cannot be read: nothing is sent, so nothing may look as if it had been.
    @Test(arguments: [LibraryCommand.addToLibrary, .removeFromLibrary]) func whatCannotBeSentIsNotLeftOnScreen(_ command: LibraryCommand) async throws {
        let app = try await App()
        await app.load()
        try await app.store.connection.writeAsync { try $0.execute(sql: "ALTER TABLE libraryInfo RENAME TO parked") }
        let notices = app.pages.libraryNotices()
        app.pages.editLibrary(command, on: found(command == .addToLibrary ? "12" : "11"))
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.titles == ["Ana", "Eva"])
        #expect(app.writes.isEmpty)
        #expect(await collect(notices, turns: 30) { _ in false }.count { !$0.isSpokenOnly } == 1)
    }

    /// Cuando la lista de Apple ya lo trae, no sale dos veces.
    @Test func loAñadidoNoSaleDosVeces() async throws {
        let app = try await App()
        await app.load()
        app.pages.editLibrary(.addToLibrary, on: found("12"))
        await app.editor.applied()
        await app.editor.idle()
        #expect(await app.load().map(\.id) == ["i.ana", "12", "i.eva"])
        app.videos.state.withLock { $0.listed.append(("i.nuevo", "12", "Bea")) }
        app.pages.reload(.libraryMusicVideos)
        #expect(await app.load().map(\.id) == ["i.ana", "i.eva", "i.nuevo"])
    }

    @Test func variosALaVez() async throws {
        let app = try await App()
        await app.load()
        let rows = ["11", "12", "13"].map { TrackRow(id: $0, title: $0, artist: "x", isVideo: true) }
        let selection = app.pages.librarySelection(of: rows, in: .search)
        #expect(selection == LibrarySelection(removable: [rows[0], rows[2]], canAdd: true))
        app.pages.editLibrary(.removeFromLibrary, on: rows, in: .search)
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.titles.isEmpty && app.writes.count == 2)
    }

    /// Lo guardado puede ser de antes de quitarlo: al abrir la app se enseña, pero se vuelve a pedir.
    @Test func alReabrirLaAppSeVuelveAPedir() async throws {
        let app = try await App()
        await app.load()
        let asked = app.stub.count(path: "/v1/me/library/music-videos")
        let again = LivePageSource(access: app.access, cache: app.store.responses, library: app.service)
        #expect(again.cachedState(for: .libraryMusicVideos)?.content != nil)
        for await state in again.states(for: .libraryMusicVideos) where !state.isRefreshing { break }
        #expect(app.stub.count(path: "/v1/me/library/music-videos") == asked + 1)
    }

    @Test func alCambiarDeCuentaNoQuedaNada() {
        let videos = LibraryVideos()
        _ = videos.remove(VideoKey(libraryID: "i.ana"))
        #expect(videos.status(of: VideoKey(libraryID: "i.ana"), isKnown: true).isMember == false)
        videos.reset()
        #expect(videos.status(of: VideoKey(libraryID: "i.ana"), isKnown: true).isMember == true)
    }

    /// La tarjeta trae sus dos identificadores: no hace falta haber abierto «Vídeos musicales».
    @Test func unoFijadoEsDeLaBibliotecaSinHaberCargadoSuPágina() async throws {
        let app = try await App()
        let ana = LibraryTarget.card(try await #require( app.load(.pins).first { $0.title == "Ana" }))
        #expect(app.pages.libraryMenu(for: ana)?.membership == .canRemove)
        app.pages.editLibrary(.addToLibrary, on: ana)
        app.pages.editLibrary(.removeFromLibrary, on: ana)
        await app.editor.applied()
        #expect(app.pages.libraryMenu(for: ana)?.membership == .canAdd)
        await app.editor.idle()
        #expect(app.writes == ["DELETE /v1/me/library/music-videos/i.ana"], "añadir lo que ya está no envía nada")
    }

    /// Su fila en la barra lateral es la del vídeo: se quita de la biblioteca y se va en el acto, como en la página.
    @Test(arguments: [true, false]) func quitarUnoFijadoDesdeLaBarraLateral(_ isAccepted: Bool) async throws {
        let app = try await App()
        app.videos.state.withLock { $0.status = isAccepted ? 204 : 403 }
        func pins() -> [String] { app.pages.cachedSidebar().pins.map(\.title) }
        _ = try await app.access.ready()
        app.pages.refreshSidebar()
        #expect(await eventually { @MainActor in pins() == ["Ana", "Eva"] })
        let ana = LibraryTarget.track(try #require(app.pages.cachedSidebar().pins.first?.track), route: .pins)
        #expect(app.pages.libraryMenu(for: ana) == LibraryMenuState(membership: .canRemove, playlists: [], pin: .pinned(moves: .down)), "sin haber cargado la página de los vídeos")
        app.pages.editLibrary(.removeFromLibrary, on: ana)
        await app.editor.applied()
        #expect(pins() == ["Eva"])
        await app.editor.idle()
        #expect(app.writes == ["DELETE /v1/me/library/music-videos/i.ana"])
        #expect(pins() == (isAccepted ? ["Eva"] : ["Ana", "Eva"]))
    }

    /// Lo fijado es el de la biblioteca, aunque se esté viendo el del catálogo.
    @Test func desfijarUnoDesdeElCatálogo() async throws {
        let app = try await App()
        _ = try await app.access.ready()
        app.pages.refreshSidebar()
        await app.load()
        #expect(await eventually { @MainActor in app.pages.cachedSidebar().pins.count == 2 })
        for target in [found("13"), try app.card("Eva")] { #expect(app.pages.libraryMenu(for: target)?.pin == .pinned(moves: .up)) }
        #expect(app.pages.libraryMenu(for: found("12"))?.pin == nil, "fijar vídeos no está probado")
        app.pages.editLibrary(.unpin, on: found("13"))
        await app.editor.applied()
        #expect(app.pages.cachedSidebar().pins.map(\.title) == ["Ana"])
        await app.editor.idle()
        #expect(app.writes == ["DELETE /v1/me/library/pins/i.eva"])
    }

    /// Las pistas de una playlist llevan un `i.…` aunque no estén en la biblioteca.
    @Test func elDeUnaPlaylistSoloEstáEnLaBibliotecaSiLoDiceSuPágina() async throws {
        let app = try await App(), held = Gate()
        app.videos.state.withLock { $0.listGate = held }
        try await app.store.library.write { change in
            _ = try change.save([LibraryPlaylistRecord(id: "p.1", name: "Lista", canEdit: true)])
            _ = try change.replaceTracks(ofPlaylist: "p.1", with: [("i.solo", "12"), ("i.otro", "11")].map { id, catalogID in
                LibrarySongRecord(
                    id: id, isInLibrary: false, title: id, artist: "Artista", catalogID: catalogID,
                    playParameters: LibraryPlayParameters(id: id, kind: "musicVideo", isLibrary: true, catalogID: catalogID)
                )
            })
        }
        let route = Route.playlist(id: "p.1", library: true)
        let rows = ["i.solo", "i.otro"].map { TrackRow(id: $0, title: $0, artist: "Artista", isVideo: true) }
        func menus() -> [LibraryMenuState.Membership?] { rows.map { app.pages.libraryMenu(for: .track($0, route: route))?.membership } }
        // Sin haberla cargado nunca no se sabe, y no se ofrece ni lo uno ni lo otro. Al preguntar se pide.
        #expect(menus() == [nil, nil])
        #expect(app.pages.librarySelection(of: rows, in: route) == LibrarySelection())
        for command in [LibraryCommand.addToLibrary, .removeFromLibrary] { app.pages.editLibrary(command, on: rows, in: route) }
        await app.editor.applied()
        // La página llega después: las órdenes se han atendido sin saberlo.
        held.open()
        await app.settled()
        #expect(app.writes.isEmpty && app.stub.count(path: "/v1/me/library/music-videos") == 1)
        #expect(menus() == [.canAdd, .canRemove])
        #expect(app.pages.librarySelection(of: rows, in: route) == LibrarySelection(removable: [rows[1]], canAdd: true))
        app.pages.editLibrary(.removeFromLibrary, on: rows, in: route)
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.writes == ["DELETE /v1/me/library/music-videos/i.ana"], "con su nombre en la biblioteca, no el de la playlist")
        app.pages.editLibrary(.addToLibrary, on: .track(rows[0], route: route))
        await app.editor.applied()
        #expect(menus() == [.canRemove, .canAdd])
        await app.editor.idle()
        #expect(app.writes.last == "POST /v1/me/library ids[music-videos]=12")
        app.pages.editLibrary(.removeFromLibrary, on: .track(rows[0], route: route))
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.writes.last == "DELETE /v1/me/library/music-videos/i.nuevo")
    }

    /// Lo que se quita la segunda vez es lo que Apple acaba de añadir, aunque al pulsar no se supiera cuál era.
    @Test func quitarAñadirYQuitarSinEsperar() async throws {
        let app = try await App(), gate = Gate()
        app.videos.state.withLock { $0.gate = gate }
        await app.load()
        for command in [LibraryCommand.removeFromLibrary, .addToLibrary, .removeFromLibrary] { app.pages.editLibrary(command, on: found("11", "Ana")) }
        await app.editor.applied()
        #expect(app.titles == ["Eva"])
        gate.open()
        await app.editor.idle()
        #expect(app.writes == ["DELETE /v1/me/library/music-videos/i.ana", "POST /v1/me/library ids[music-videos]=11", "DELETE /v1/me/library/music-videos/i.nuevo"])
        #expect(app.titles == ["Eva"])
    }

    /// Lo guardado es de antes de la orden: aunque sea reciente, al volver a la página se pregunta otra vez.
    @Test(arguments: [LibraryCommand.removeFromLibrary, .addToLibrary]) func trasCambiarAlgoSeVuelveAPedir(_ command: LibraryCommand) async throws {
        let app = try await App()
        func asked() -> Int { app.stub.count(path: "/v1/me/library/music-videos") }
        await app.load()
        let first = asked()
        await app.load()
        #expect(asked() == first, "sin tocar nada, lo de hace un momento vale")
        app.pages.editLibrary(command, on: found(command == .addToLibrary ? "12" : "11"))
        await app.editor.applied()
        await app.editor.idle()
        await app.load()
        #expect(asked() == first + 1)
    }
}
