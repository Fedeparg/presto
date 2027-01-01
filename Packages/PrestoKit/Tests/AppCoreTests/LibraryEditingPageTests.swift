import Foundation
import LibrarySync
import LibraryTestSupport
import MusicAPI
import Observation
import PreferencesTestSupport
@testable import PrestoUI
import Store
import Synchronization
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

private func provisionalID(_ route: Route) -> String { if case .playlist(let id, true) = route { id } else { "" } }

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
    let access: APIAccess

    init(
        _ content: LibraryTestSupport.FakeAppleMusic.Content = .small(songs: 6, albums: 2, artists: 2), isEnabled: Bool = true,
        editing: SwitchSetting? = nil, clientAllowsWrites: Bool? = nil, onDisk: Bool = false, window: Duration = .seconds(1), write: @escaping @Sendable (URL) -> StubServer.Reply = { _ in .init(status: 204, body: Data()) }
    ) async throws {
        store = onDisk ? try LocalStore.temporary() : LocalStore.inMemory()
        stub = StubServer { url, _ in url.path == "/v1/me/storefront" ? .json(Sample.storefront) : write(url) }
        let allows = clientAllowsWrites ?? isEnabled
        let stub = stub
        access = APIAccess(state: store.state, preferredLanguages: ["es-ES"]) { context in
            MusicAPIClient(
                developerTokens: FakeTokens(), userTokens: FakeTokens(), storefront: context?.storefront, language: context?.language, session: stub.session,
                retryPolicy: RetryPolicy(rateLimitRetries: 0, transientRetries: 0, baseDelay: 0.01, maximumDelay: 0.05), allowsWrites: allows
            )
        }
        fake = LibraryTestSupport.FakeAppleMusic(content)
        service = LibraryService(store: store.library, transport: fake)
        editor = LibraryEditor(library: service, transport: AppLibraryTransport(access: access), editing: editing ?? .fixed(isEnabled), window: window)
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
@Suite("Órdenes para la canción que suena")
struct PlayingSongCommandsTests {
    /// El «…» de la cápsula no sabe de qué página salió la canción: la pide como si fuera de Inicio.
    @Test("Las órdenes de la biblioteca valen para lo que suena, venga de donde venga")
    func libraryCommands() async throws {
        let app = try await App(isEnabled: true)
        let saved = try #require(app.pages.libraryMenu(for: libraryTarget(firstSong, route: .home)))
        #expect(saved.membership == .canRemove && saved.isFavorite != nil && saved.playlists != nil && !saved.canRemoveFromPlaylist)
        let new = LibraryTarget.track(catalogRow, route: .home)
        #expect(app.pages.libraryMenu(for: new)?.membership == .canAdd)
        app.pages.editLibrary(.addToLibrary, on: new)
        await app.editor.applied()
        #expect(app.pages.libraryMenu(for: new)?.membership != .canAdd)
        await app.editor.idle()
        #expect(app.writes == ["POST"])
    }
}

@MainActor
@Suite("Edición desde la interfaz")
struct LibraryEditingPageTests {
    @Test(arguments: Failure.allCases)
    func cadaErrorDeshaceCadaOrdenYAvisa(failure: Failure) async throws {
        // Apple no contesta hasta que se ha mirado que se ve al momento: si no, a veces ya estaba deshecho.
        let answer = Mutex(Gate())
        let app = try await App { _ in
            var reply = failure.reply
            reply.gate = answer.withLock { $0 }
            return reply
        }
        let notices = app.pages.libraryNotices()
        let before = try app.snapshot()
        // Si lo que se quita ya no está, no ha fallado nada: `quitarLoQueYaNoEstáNoEsUnFallo`.
        let commands = everyCommand.filter { failure != .notFound || ![.removeFromLibrary, .removeFromPlaylist].contains($0.0) }
        for (command, target) in commands {
            let sent = app.writes.count, gate = Gate()
            answer.withLock { $0 = gate }
            app.pages.editLibrary(command, on: target)
            await app.editor.applied()
            #expect(try app.snapshot() != before, "\(command): no se ve al momento")
            gate.open()
            await app.editor.idle()
            #expect(try app.snapshot() == before, "\(command): no se deshace")
            #expect(app.writes.count > sent, "\(command): no se envía")
        }
        #expect(app.store.library.pendingEditCount == 0)
        let received = await collect(notices, turns: 30) { _ in false }
        #expect(received.count == commands.count)
        // Si la orden salió y Apple contesta que no puede, quizá la haya hecho.
        let unconfirmed = received.count { $0.message == Strings.text("edit.unconfirmed") }
        #expect(unconfirmed == ([.serverError, .unavailable].contains(failure) ? commands.count : 0))
    }

    /// Lo han quitado en otro dispositivo y aquí aún salía: queda quitado, sin enseñar ningún aviso.
    @Test func quitarLoQueYaNoEstáNoEsUnFallo() async throws {
        for (command, target) in everyCommand where [.removeFromLibrary, .removeFromPlaylist].contains(command) {
            let app = try await App { _ in Failure.notFound.reply }
            let notices = app.pages.libraryNotices()
            let before = try app.snapshot()
            app.pages.editLibrary(command, on: target)
            await app.editor.applied()
            await app.editor.idle()
            #expect(try app.snapshot() != before, "\(command)")
            #expect(app.writes == ["DELETE"] && app.store.library.pendingEditCount == 0)
            let said = await collect(notices, turns: 10) { _ in false }
            #expect(said.count == 1 && said.allSatisfy(\.isSpokenOnly), "\(command)")
        }
    }

    @Test func conTodoBienCadaOrdenSeQuedaYSeEnvíaUnaVez() async throws {
        let app = try await App()
        for (command, target) in everyCommand.filter({ $0.0 != .removeFromLibrary && $0.0 != .createPlaylist(name: "Nueva") }) {
            app.pages.editLibrary(command, on: target)
            await app.editor.applied()
            await app.editor.idle()
        }
        #expect(app.writes == ["POST", "POST", "POST", "POST", "PATCH", "POST", "DELETE"])
        #expect(app.stub.received.filter { $0.path != "/v1/me/storefront" }.map(\.path).prefix(4) == [
            "/v1/me/library", "/v1/me/library", "/v1/me/library", "/v1/me/favorites",
        ])
        #expect(try app.store.library.playlist(id: "p.1")?.name == "Otra")
    }

    // MARK: Interruptor de Ajustes

    private func withSwitch(_ environment: [String: String] = [:], saved: Bool? = nil, _ body: (App, SwitchSetting) async throws -> Void) async throws {
        let name = ScratchPreferences.name(), defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        if let saved { defaults.set(saved, forKey: SwitchSetting.libraryEditingKey) }
        let editing = LibraryEditor.editing(environment, defaults: defaults)
        try await body(try await App(editing: editing), editing)
    }

    @Test func apagarlaEnAjustesQuitaLosMenúsYEncenderlaLosDevuelve() async throws {
        try await withSwitch { app, editing in
            #expect(app.pages.canEditLibrary && editing.isOn && editing.lock == nil)
            editing.isOn = false
            let before = try app.snapshot()
            #expect(!app.pages.canEditLibrary)
            for (command, target) in everyCommand {
                #expect(app.pages.libraryMenu(for: target) == nil)
                app.pages.editLibrary(command, on: target)
                await app.editor.applied()
            }
            #expect(try app.snapshot() == before)
            await app.editor.idle()
            #expect(app.writes.isEmpty)

            editing.isOn = true
            #expect(app.pages.canEditLibrary && app.pages.libraryMenu(for: ownPlaylist) != nil)
            app.pages.editLibrary(.addToLibrary, on: catalogTarget)
            await app.editor.applied()
            await app.editor.idle()
            #expect(app.writes == ["POST"])
        }
    }

    @Test func apagadaDeOtraVezSeAbreApagada() async throws {
        try await withSwitch(saved: false) { app, editing in
            #expect(!app.pages.canEditLibrary && !editing.isOn)
            editing.isOn = true
            #expect(app.pages.canEditLibrary)
        }
    }

    /// La ventana escucha los avisos desde que se abre: cambiar el ajuste no la puede dejar sorda. Por ahí
    /// llegan también los del reproductor.
    @Test func losAvisosSiguenLlegandoTrasCadaCambio() async throws {
        try await withSwitch { app, editing in
            var notices = app.pages.libraryNotices().makeAsyncIterator()
            for isOn in [false, true, false, true] {
                editing.isOn = isOn
                app.pages.editor?.hub.send("con la edición \(isOn)")
                #expect(await notices.next()?.message == "con la edición \(isOn)")
            }
        }
    }

    /// Cambios y avisos en el mismo instante, sin dar tiempo a nadie: llega cada uno, una vez, en su orden y
    /// tal como era. Uno que solo se dice en voz alta no puede acabar saliendo en pantalla.
    @Test func cambiosSeguidosNoPierdenNiRepitenAvisos() async throws {
        try await withSwitch { app, editing in
            var notices = app.pages.libraryNotices().makeAsyncIterator()
            for number in 0..<20 {
                editing.isOn.toggle()
                app.pages.editor?.hub.send(LibraryNotice(message: "\(number)", isSpokenOnly: number.isMultiple(of: 2)))
                editing.isOn.toggle()
                editing.isOn.toggle()
            }
            app.pages.editor?.hub.send("fin")
            var received: [LibraryNotice] = []
            while let notice = await notices.next(), notice.message != "fin" { received.append(notice) }
            #expect(received.map(\.message) == (0..<20).map(String.init))
            #expect(received.map(\.isSpokenOnly) == (0..<20).map { $0.isMultiple(of: 2) })
        }
    }

    /// Quien pregunta al pintarse si se puede editar se entera de que ha cambiado, sin montarse otra vez.
    @Test func quienPreguntaSiSePuedeEditarSeEnteraDelCambio() async throws {
        try await withSwitch { app, editing in
            for isOn in [false, true] {
                let changes = Shared(0)
                withObservationTracking { _ = app.pages.canEditLibrary } onChange: { changes.withLock { $0 += 1 } }
                editing.isOn = isOn
                #expect(changes.withLock { $0 } == 1 && app.pages.canEditLibrary == isOn)
            }
        }
    }

    /// Lo pedido antes de apagarla se envía: ya se había visto hecho.
    @Test func loPedidoAntesDeApagarlaSeTermina() async throws {
        try await withSwitch { app, editing in
            app.pages.editLibrary(.addToLibrary, on: catalogTarget)
            await app.editor.applied()
            editing.isOn = false
            await app.editor.idle()
            #expect(app.writes == ["POST"])
        }
    }

#if !PRESTO_PUBLICA
    /// Una variable o un modo automático mandan sobre lo guardado, y el interruptor no hace nada.
    @Test(arguments: [
        (["PRESTO_ALLOW_LIBRARY_WRITES": "0"], true, SwitchSetting.Lock.variable("PRESTO_ALLOW_LIBRARY_WRITES", isOn: false)),
        (["PRESTO_ALLOW_LIBRARY_WRITES": "1"], false, .variable("PRESTO_ALLOW_LIBRARY_WRITES", isOn: true)),
        (["PRESTO_SNAPSHOT": "/x.png"], true, .unattended),
        (["PRESTO_SNAPSHOT": "/x.png", "PRESTO_ALLOW_LIBRARY_WRITES": "1"], false, .variable("PRESTO_ALLOW_LIBRARY_WRITES", isOn: true)),
    ])
    func loQueFijaLaEjecuciónManda(environment: [String: String], saved: Bool, lock: SwitchSetting.Lock) async throws {
        try await withSwitch(environment, saved: saved) { app, editing in
            #expect(editing.lock == lock)
            #expect(app.pages.canEditLibrary == !saved)
            #expect(LibraryEditor.writesAllowed(environment) == !saved)
            editing.isOn.toggle()
            #expect(app.pages.canEditLibrary == !saved)
        }
    }
#endif

    // MARK: Interruptor apagado

    @Test func apagadoNoHayMenúsNiPeticionesQueNoSeanGETNiCambios() async throws {
        let app = try await App(isEnabled: false)
        let before = try app.snapshot()
        #expect(!app.pages.canEditLibrary)
        for (command, target) in everyCommand {
            #expect(app.pages.libraryMenu(for: target) == nil)
            app.pages.editLibrary(command, on: target)
            await app.editor.applied()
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
            await app.editor.applied()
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
        await app.editor.applied()
        #expect(await eventuallyOnMain { app.rows(.librarySongs).count == 5 })
        app.pages.editLibrary(.addToPlaylist(id: "p.1"), on: catalogTarget)
        await app.editor.applied()
        #expect(app.rows(.playlist(id: "p.1", library: true)).last?.title == "Del catálogo")
        app.pages.editLibrary(.renamePlaylist(name: "Otra"), on: ownPlaylist)
        await app.editor.applied()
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
        await app.editor.applied()
        let recent = app.pages.cachedState(for: .recentlyAdded)?.content?.cards ?? []
        #expect(recent.first { $0.title == "Disco nuevo" }?.route == .album(id: "70", library: false))
        #expect(recent.first { $0.title == "Lista ajena" }?.route == .playlist(id: "pl.x", library: false))
        let row = try #require(app.rows(.librarySongs).first { $0.title == "Del catálogo" })
        #expect(PlayableMapper.track(row)?.id == "500")
        await app.editor.idle()
    }

    // MARK: Quitar lo que enseña la página

    private func openAlbum(in app: App) async throws -> PageModel {
        // La tienda y la cuenta se averiguan antes: saberlas por primera vez descarta todas las páginas.
        _ = try await app.access.ready()
        try await app.service.verifyAccount()
        let page = PageModel(route: .album(id: "l.a0", library: true), source: app.pages)
        page.activate(paint: nil)
        #expect(page.state.content?.title == "Álbum 0")
        return page
    }

    @Test func alQuitarUnÁlbumSuPáginaPasaALaDelCatálogo() async throws {
        let app = try await App { url in
            guard url.path.hasPrefix("/v1/catalog/es/albums/") else { return .init(status: url.path.hasPrefix("/v1/me/library") ? 404 : 204, body: Data()) }
            return .json(Sample.page([Sample.album(url.lastPathComponent, name: "El del catálogo", library: false, relationships: ["tracks": ["data": [Sample.song("1", library: false)]]])]))
        }
        let catalogID = try #require(try app.store.library.album(id: "l.a0")?.catalogID)
        let page = try await openAlbum(in: app)
        app.pages.editLibrary(.removeFromLibrary, on: libraryAlbum)
        await app.editor.applied()
        #expect(await eventually { await page.state.content?.title == "El del catálogo" })
        #expect(page.state.errorMessage == nil && page.state.content?.rowList.map(\.id) == ["1"])
        await app.editor.idle()
        #expect(app.stub.count(path: "/v1/me/library/albums/l.a0") == 1, "solo el borrado: no se pregunta a Apple por lo que se acaba de borrar")
        // Desde ahí se puede volver a añadir, y es el del catálogo.
        #expect(app.pages.libraryMenu(for: libraryAlbum)?.membership == .canAdd)
        #expect(app.pages.links(of: libraryAlbum).address?.lastPathComponent == catalogID)
        // Eligiendo varias de sus canciones, lo mismo: ya no hay nada que quitar.
        let rows = page.state.content?.rowList ?? [], album = page.route
        func offered() -> [MenuCommand] { MenuCommand.groups(forSeveral: SelectionMenuState(tracks: rows, route: album, source: app.pages)).flatMap(\.self) }
        #expect(app.pages.librarySelection(of: rows, in: album).removable.isEmpty && app.pages.librarySelection(of: rows, in: album).canAdd)
        #expect(offered().contains(.addToLibrary) && !offered().contains(.removeFromLibrary(isOwnPlaylist: false)))
        app.pages.editLibrary(.addToLibrary, on: rows, in: album)
        await app.editor.applied()
        #expect(!offered().contains(.addToLibrary) && offered().contains(.removeFromLibrary(isOwnPlaylist: false)))
        app.pages.editLibrary(.removeFromLibrary, on: rows, in: album)
        app.pages.editLibrary(.addToLibrary, on: libraryAlbum)
        await app.editor.applied()
        #expect(try app.store.library.tracks(ofAlbum: MusicID.local + catalogID).count == 1)
        await app.editor.idle()
        page.deactivate()
    }

    /// Sin red, o si ya no está en el catálogo, no queda lo de antes con un aviso de que no se ha podido actualizar.
    @Test func siTampocoLlegaElDelCatálogoSeDiceQueYaNoEstá() async throws {
        let app = try await App { url in url.path.hasPrefix("/v1/catalog/") ? .init(status: 404) : .init(status: 204, body: Data()) }
        let page = try await openAlbum(in: app)
        app.pages.editLibrary(.removeFromLibrary, on: libraryAlbum)
        await app.editor.applied()
        let gone = PageContent.placeholder(title: "Álbum 0", message: Strings.text("page.removed"), symbol: "minus.circle")
        #expect(await eventually { await page.state.content == gone })
        #expect(page.state.errorMessage == nil)
        #expect(app.pages.cachedState(for: page.route)?.content == gone)
        await app.editor.idle()
        page.deactivate()
    }

    /// Apple no lo acepta y el cambio se deshace: la página vuelve a ser la de siempre.
    @Test func siElCambioSeDeshaceVuelveElDeLaBiblioteca() async throws {
        let app = try await App { url in .init(status: url.path.hasPrefix("/v1/catalog/") ? 404 : 403) }
        let page = try await openAlbum(in: app)
        app.pages.editLibrary(.removeFromLibrary, on: libraryAlbum)
        await app.editor.applied()
        #expect(app.pages.libraryMenu(for: libraryAlbum)?.membership != .canRemove)
        await app.editor.idle()
        #expect(await eventually { @MainActor in page.state.content?.title == "Álbum 0" && page.state.content?.rowList.isEmpty == false })
        #expect(app.pages.libraryMenu(for: libraryAlbum)?.membership == .canRemove)
        page.deactivate()
    }

    /// Fijados y Hechos para ti los hace Apple con lo que hay en la biblioteca, y tarda en enterarse de lo que
    /// se quita: aquí lo sigue dando siempre.
    @Test(arguments: [Route.pins, .madeForYou])
    func loQueSeQuitaDesapareceTambiénDeLasPáginasQueHaceApple(route: Route) async throws {
        let refuses = Shared(false)
        let app = try await App { url in
            switch url.path {
            // Lo último está fijado hace un momento desde otro sitio: aún no se ha leído de la biblioteca.
            case "/v1/me/library/pins", "/v1/me/library/playlists":
                .json(Sample.page([Sample.playlist("p.1", name: "Corta"), Sample.playlist("p.2", name: "Larga"), Sample.playlist("p.nueva", name: "Nueva")]))
            default: .init(status: refuses.withLock { $0 } ? 403 : 204, body: Data())
            }
        }
        _ = try await app.access.ready()
        try await app.service.verifyAccount()
        let page = PageModel(route: route, source: app.pages)
        page.activate(paint: nil)
        #expect(await eventually { await page.state.content?.cardTitles == ["Corta", "Larga", "Nueva"] })
        let path = route == .pins ? "/v1/me/library/pins" : "/v1/me/library/playlists"
        #expect(app.stub.count(path: path) == 1)

        // Apple no lo acepta: desaparece y vuelve.
        refuses.withLock { $0 = true }
        app.pages.editLibrary(.removeFromLibrary, on: ownPlaylist)
        await app.editor.applied()
        #expect(app.pages.cachedState(for: route)?.content?.cardTitles == ["Larga", "Nueva"])
        await app.editor.idle()
        #expect(app.pages.cachedState(for: route)?.content?.cardTitles == ["Corta", "Larga", "Nueva"])

        refuses.withLock { $0 = false }
        app.pages.editLibrary(.removeFromLibrary, on: ownPlaylist)
        await app.editor.applied()
        #expect(await eventually { await page.state.content?.cardTitles == ["Larga", "Nueva"] }, "sin salir de la página")
        await app.editor.idle()
        page.deactivate()
        #expect(app.stub.count(path: path) == 1, "nada más borrarlo, Apple aún daría lo de antes")

        // Al volver se pregunta otra vez, y lo que diga Apple de eso no cuenta.
        let states = app.pages.states(for: route)
        let seen = await collect(states) { !$0.isRefreshing }
        #expect(app.stub.count(path: path) == 2)
        #expect(!seen.isEmpty && seen.allSatisfy { $0.content?.cardTitles == ["Larga", "Nueva"] })
    }

    /// Lo guardado puede ser de antes de quitar algo: aunque sea de hace un momento, al volver a abrir la app se
    /// enseña y se pregunta.
    @Test(arguments: [Route.pins, .madeForYou])
    func alReabrirLaAppSeVuelvenAPedirLasPáginasQueHaceApple(route: Route) async throws {
        let isRemoved = Shared(false)
        let app = try await App { url in
            guard ["/v1/me/library/pins", "/v1/me/library/playlists"].contains(url.path) else { return .init(status: 204, body: Data()) }
            let removed = isRemoved.withLock { $0 }
            return .json(Sample.page((removed ? [] : [Sample.playlist("p.1", name: "Corta")]) + [Sample.playlist("p.2", name: "Larga")]))
        }
        _ = await collect(app.pages.states(for: route)) { !$0.isRefreshing }
        let store = app.store
        #expect(await eventually { (try? await store.responses.statistics().entryCount) == 1 })
        _ = try store.library.applyEdit(.removePlaylist(.init(id: "p.1")))
        isRemoved.withLock { $0 = true }

        let reopened = LivePageSource(access: app.access, cache: store.responses, library: LibraryService(store: store.library, transport: app.fake))
        #expect(reopened.cachedState(for: route)?.content?.cardTitles.contains("Larga") == true, "lo guardado se ve en el acto")
        let seen = await collect(reopened.states(for: route)) { !$0.isRefreshing }
        #expect(seen.last?.content?.cardTitles == ["Larga"])
        #expect(app.stub.count(path: route == .pins ? "/v1/me/library/pins" : "/v1/me/library/playlists") == 2)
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
        #expect(own.membership == .canRemove && own.canRename && own.isOwnPlaylist && own.playlists?.map(\.id) == ["p.2", "p.3"], "a cualquiera menos a sí misma")
        try await app.store.library.write { _ = try $0.save([LibraryPlaylistRecord(id: "p.1", name: "Corta", canEdit: true, catalogID: "pl.corta")]) }
        let shared = LibraryTarget.card(MediaCard(id: "pl.corta", title: "Corta", route: .playlist(id: "pl.corta", library: false)))
        #expect(app.pages.libraryMenu(for: shared)?.playlists?.map(\.id) == ["p.2", "p.3"], "tampoco si llega por su identificador del catálogo")
        #expect([ownPlaylist, shared].allSatisfy { app.pages.libraryMenu(for: $0)?.isSuggestedLess == nil }, "lo propio no se sugiere")
        let other = try #require(app.pages.libraryMenu(for: catalogPlaylist))
        #expect(other.membership == .canAdd && !other.canRename && !other.isOwnPlaylist && other.playlists?.count == 3 && other.isSuggestedLess == false)

        #expect(app.pages.libraryMenu(for: .card(MediaCard(id: "ra.1", title: "Emisora", route: .station(id: "ra.1")))) == nil)
        #expect(app.pages.libraryMenu(for: .card(MediaCard(id: "1", title: "Artista", route: .artist(id: "1", library: false)))) == LibraryMenuState(isFavorite: false), "un artista solo se marca")
        let song = MediaCard(id: "500", title: "x", playable: .track(catalogRow))
        #expect(app.pages.libraryMenu(for: .card(song))?.membership == .canAdd)

        app.pages.editLibrary(.addToLibrary, on: catalogTarget)
        app.pages.editLibrary(.setFavorite(true), on: catalogTarget)
        await app.editor.applied()
        let after = try #require(app.pages.libraryMenu(for: catalogTarget))
        #expect(after.membership == .canRemove && after.isFavorite == true)
        await app.editor.idle()
    }

    // MARK: Vídeos

    /// Un vídeo del catálogo en una lista, sin guardar: que lo es solo lo dice la fila.
    @Test func unVídeoDelCatálogoSeAñadeYVaAUnaPlaylistComoVídeo() async throws {
        let app = try await App()
        var row = catalogRow
        row.isVideo = true
        for video in [LibraryTarget.track(row, route: .playlist(id: "pl.x", library: false)), .card(MediaCard(id: "500", title: "x", playable: .track(row)))] {
            let menu = try #require(app.pages.libraryMenu(for: video))
            #expect(menu.membership == .canAdd && menu.isFavorite == nil && menu.isSuggestedLess == nil && menu.playlists?.count == 3)
            let before = try app.snapshot()
            for command in [LibraryCommand.removeFromLibrary, .setFavorite(true), .suggestLess(true)] { app.pages.editLibrary(command, on: video) }
            await app.editor.applied()
            await app.editor.idle()
            #expect(try app.writes.isEmpty && app.snapshot() == before, "no está, y marcarlo se pediría como si fuera una canción")
        }
        let video = LibraryTarget.track(row, route: .playlist(id: "pl.x", library: false))
        app.pages.editLibrary(.addToPlaylist(id: "p.1"), on: video)
        await app.editor.applied()
        #expect(app.rows(.playlist(id: "p.1", library: true)).last?.isVideo == true)
        app.pages.editLibrary(.createPlaylist(name: "Nueva"), on: video)
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.stub.bodies.count == 2)
        #expect(app.stub.bodies.allSatisfy { $0.contains(#""type":"music-videos""#) && !$0.contains(#""songs""#) }, "\(app.stub.bodies)")
    }

    /// Uno de una playlist que ya está guardado se quita con su propia petición, y no se marca.
    @Test func unVídeoGuardadoSeQuitaComoVídeo() async throws {
        var content = LibraryTestSupport.FakeAppleMusic.Content.small(songs: 6, albums: 2, artists: 2)
        for index in content.playlists.indices {
            for track in content.playlists[index].tracks.indices where content.playlists[index].tracks[track].id == secondSong { content.playlists[index].tracks[track].isVideo = true }
        }
        for index in content.songs.indices where content.songs[index].id == secondSong { content.songs[index].isVideo = true }
        let videos = ["id": secondSong, "type": "library-music-videos", "attributes": ["name": "x", "artistName": "y", "playParams": ["id": secondSong, "kind": "musicVideo", "isLibrary": true]]] as [String: Any]
        let page = StubServer.Reply.json(Sample.page([videos]))
        let app = try await App(content) { $0.path == "/v1/me/library/music-videos" ? page : .init(status: 204, body: Data()) }
        let video = libraryTarget(secondSong, route: .playlist(id: "p.1", library: true))
        for await state in app.pages.states(for: .libraryMusicVideos) where !state.isRefreshing { break }
        let menu = try #require(app.pages.libraryMenu(for: video))
        #expect(menu.membership == .canRemove && menu.isFavorite == nil && menu.playlists != nil && menu.canRemoveFromPlaylist)
        app.pages.editLibrary(.removeFromLibrary, on: video)
        app.pages.editLibrary(.setFavorite(true), on: video)
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.writes == ["DELETE"] && app.stub.received.contains { $0.path == "/v1/me/library/music-videos/\(secondSong)" })
    }

    // MARK: Cuánto tarda

    /// La orden entera tal como la da la interfaz: cambio en SQLite y relectura de la página que se
    /// está viendo, todo en el hilo principal.
    @Test func conLaPáginaAbiertaTambiénCabeEnUnFotograma() async throws {
        let app = try await App(.realSize, onDisk: true)
        let songs = app.pages.states(for: .librarySongs)
        let all = await collect(songs) { ($0.content?.rowList.count ?? 0) > 100 }
        #expect(all.last?.content?.rowList.count == 3_050)
        let watching = Task { for await _ in app.pages.states(for: .librarySongs) {} }
        let elapsed = ContinuousClock().measure { app.pages.editLibrary(.removeFromLibrary, on: libraryTarget(firstSong)) }
        let milliseconds = Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000
        print("Orden con la página de 3.050 canciones abierta: \((milliseconds * 100).rounded() / 100) ms")
        #expect(await eventuallyOnMain { app.rows(.librarySongs).count == 3_049 })
        #expect(milliseconds < 200)
        watching.cancel()
        await app.editor.idle()
    }
}

/// Varias canciones elegidas a la vez en una lista: las órdenes de siempre, sin repetir trabajo ni avisos.
@MainActor
@Suite("Edición de varias canciones a la vez")
struct SeveralSongsEditingTests {
    private let own = Route.playlist(id: "p.1", library: true)

    private func catalogRows(_ count: Int) -> [TrackRow] {
        (0..<count).map { TrackRow(id: "\(5000 + $0)", title: "Nueva \($0)", artist: "Artista Nuevo") }
    }

    /// Los identificadores de canción que van en una petición, en su orden.
    private func identifiers(_ body: String) throws -> [String] {
        let object = try #require(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        let relationships = object["relationships"] as? [String: Any], tracks = relationships?["tracks"] as? [String: Any]
        return try #require((object["data"] ?? tracks?["data"]) as? [[String: Any]]).compactMap { $0["id"] as? String }
    }

    /// Toda la playlist, tal como está guardada: la página enseña primero solo las cien primeras.
    private func titles(_ app: App, _ playlist: String) throws -> [String] {
        try app.store.library.tracks(ofPlaylist: playlist).map(\.song.title)
    }

    /// Una petición por canción, como si se quitaran de una en una, y en el orden de la lista.
    @Test func quitarVariasSeVeAlVolverYEnvíaUnaPorCanción() async throws {
        let app = try await App()
        let rows = app.rows(.librarySongs), chosen = [rows[1], rows[3], rows[4]]
        let revision = try #require(app.pages.libraryRevision).value
        app.pages.editLibrary(.removeFromLibrary, on: chosen, in: .librarySongs)
        await app.editor.applied()
        #expect(app.rows(.librarySongs).map(\.id) == [rows[0], rows[2], rows[5]].map(\.id))
        #expect(app.pages.libraryRevision?.value == revision + 1, "la página se relee una vez, no tres")
        await app.editor.idle()
        #expect(app.writes == ["DELETE", "DELETE", "DELETE"])
        #expect(app.stub.received.map(\.path).filter { $0.contains("/songs/") } == chosen.map { "/v1/me/library/songs/\($0.id)" })
    }

    /// Todas, sin esperar a la red, y la página se relee tras la primera tanda y al acabar, no una vez por canción.
    @Test func conMuchasVaPorTandas() async throws {
        let app = try await App(.small(songs: 30, albums: 2, artists: 2))
        let chosen = Array(app.rows(.librarySongs).prefix(25)), revision = try #require(app.pages.libraryRevision).value
        app.pages.editLibrary(.removeFromLibrary, on: chosen, in: .librarySongs)
        await app.editor.idle()
        #expect(await eventuallyOnMain { app.rows(.librarySongs).count == 5 })
        #expect(app.writes.count == 25)
        #expect(app.pages.libraryRevision?.value == revision + 2)
    }

    /// Sin red, o si Apple las rechaza, cada una que se deshacía releía la página entera y rehacía el diario:
    /// con 300 canciones la ventana iba a tirones veinte segundos.
    @Test func siFallanMuchasLaPáginaNoSeReleeUnaVezPorCanción() async throws {
        let app = try await App(.small(songs: 30, albums: 2, artists: 2), window: .seconds(3600)) { _ in .offline }
        let rows = app.rows(.librarySongs), revision = try #require(app.pages.libraryRevision).value
        app.pages.editLibrary(.removeFromLibrary, on: rows, in: .librarySongs)
        await app.editor.applied()
        await app.editor.idle()
        // La primera tanda, las demás y lo que contesta Apple. Si contesta antes de acabar de repartirlas, alguna más.
        #expect(try #require(app.pages.libraryRevision).value - revision <= 5)
        #expect(try app.store.library.songs().count == 30 && app.store.library.pendingEditCount == 0)
        #expect(await eventually { await app.rows(.librarySongs).map(\.id) == rows.map(\.id) }, "la página las vuelve a enseñar")
    }

    /// Con el identificador que da Apple hay que rehacer la canción: también todas juntas.
    @Test func siAppleDaIdentificadoresLaPáginaNoSeReleeUnaVezPorCanción() async throws {
        let app = try await App(window: .seconds(3600)) { url in
            .json(["data": [["id": "i.\(url.query(percentEncoded: false)?.filter(\.isNumber) ?? "")", "type": "library-songs"]]])
        }
        let revision = try #require(app.pages.libraryRevision).value
        app.pages.editLibrary(.addToLibrary, on: catalogRows(30), in: .album(id: "70", library: false))
        await app.editor.applied()
        await app.editor.idle()
        #expect(try #require(app.pages.libraryRevision).value - revision <= 5)
        #expect(try Set(app.store.library.songs().map(\.id)).isSuperset(of: (0..<30).map { "i.\(5000 + $0)" }), "con el de Apple")
    }

    /// Con un servidor lento no se espera a que contesten todas para enseñar lo que ya se sabe.
    @Test func loContestadoSeEnseñaAunqueQuedenÓrdenes() async throws {
        let app = try await App(window: .zero) { _ in .init(status: 403) }
        let revision = try #require(app.pages.libraryRevision).value
        app.pages.editLibrary(.removeFromLibrary, on: Array(app.rows(.librarySongs).prefix(3)), in: .librarySongs)
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.pages.libraryRevision?.value == revision + 4, "al pedirlo y una por respuesta")
    }

    @Test func añadirVariasALaBiblioteca() async throws {
        let app = try await App()
        app.pages.editLibrary(.addToLibrary, on: catalogRows(12), in: .album(id: "70", library: false))
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.rows(.librarySongs).count == 18 && app.writes == Array(repeating: "POST", count: 12))
    }

    /// Meterlas en una playlist es una sola petición, como con las canciones de un álbum.
    @Test func variasAUnaPlaylistVanJuntasYEnSuOrden() async throws {
        let app = try await App(), rows = catalogRows(110)
        let before = app.rows(own).count
        app.pages.editLibrary(.addToPlaylist(id: "p.1"), on: Array(rows.prefix(3)), in: .librarySongs)
        await app.editor.applied()
        #expect(app.rows(own).dropFirst(before).map(\.title) == ["Nueva 0", "Nueva 1", "Nueva 2"])
        await app.editor.idle()
        #expect(app.stub.bodies.count == 1)
        #expect(try identifiers(app.stub.bodies[0]) == ["5000", "5001", "5002"])
        // Con más de cien, en varias, una detrás de otra.
        app.pages.editLibrary(.addToPlaylist(id: "p.3"), on: rows, in: .librarySongs)
        await app.editor.applied()
        await app.editor.idle()
        #expect(try app.stub.bodies.dropFirst().map(identifiers) == [rows.prefix(100).map(\.id), rows.dropFirst(100).map(\.id)])
        #expect(try titles(app, "p.3") == rows.map(\.title))
    }

    /// Aunque la página enseñe primero solo cien.
    @Test func unaPlaylistEnteraVaAOtra() async throws {
        let app = try await App(), large = LibraryTarget.card(MediaCard(id: "p.2", title: "Larga", route: .playlist(id: "p.2", library: true)))
        // Por su número del catálogo: las seis primeras están también en la biblioteca, con otro identificador.
        func songs(_ playlist: String) throws -> [String?] { try app.store.library.tracks(ofPlaylist: playlist).map(\.song.catalogID) }
        let wanted = try songs("p.2")
        app.pages.editLibrary(.addToPlaylist(id: "p.3"), on: large)
        await app.editor.applied()
        #expect(await eventuallyOnMain { (try? songs("p.3").count) == wanted.count })
        await app.editor.idle()
        #expect(try songs("p.3") == wanted && Set(wanted).count == 230 && !wanted.contains(nil))
        #expect(app.stub.bodies.count == 3, "de cien en cien")
    }

    /// De un álbum del catálogo que no se ha abierto se piden antes las canciones.
    @Test func unÁlbumDelCatálogoSinAbrirVaAUnaPlaylist() async throws {
        let songs = ["501", "502"].map { Sample.song($0, name: "Nueva \($0)", library: false) }
        let page = Shared(Sample.data(Sample.page([Sample.album("70", name: "Disco nuevo", library: false, relationships: ["tracks": Sample.page(songs)])])))
        let app = try await App { $0.path == "/v1/catalog/es/albums/70" ? .init(body: page.withLock { $0 }) : .init(status: 204, body: Data()) }
        #expect(app.pages.libraryMenu(for: catalogAlbum)?.playlists?.isEmpty == false)
        app.pages.editLibrary(.addToPlaylist(id: "p.3"), on: catalogAlbum)
        await app.editor.applied()
        #expect(await eventuallyOnMain { (try? titles(app, "p.3").count) == 2 })
        await app.editor.idle()
        #expect(try titles(app, "p.3") == ["Nueva 501", "Nueva 502"])
        #expect(try app.stub.bodies.map(identifiers) == [["501", "502"]])
    }

    /// Sin sus canciones no se mete ninguna, y se dice. Mientras llegan se ve que se está en ello.
    @Test func siNoLlegaElÁlbumSeAvisa() async throws {
        let app = try await App { _ in .offline }, notices = app.pages.libraryNotices()
        app.pages.editLibrary(.addToPlaylist(id: "p.3"), on: catalogAlbum)
        await app.editor.applied()
        let told = await collect(notices) { $0.work == nil }
        #expect(told.map(\.work) == [.began, .ended, nil] && told[0].id == told[1].id && told[0].message == Strings.text("edit.addingTracks"))
        #expect(try titles(app, "p.3").isEmpty && app.writes.isEmpty)
    }

    /// La página llega con la cuenta cambiada: la playlist elegida era de la otra, aunque en esta haya una igual.
    @Test func siCambiaLaCuentaMientrasLleganNoSeMeteNada() async throws {
        let gate = Gate(), page = Shared(Sample.data(Sample.page([Sample.album("70", name: "Disco nuevo", library: false, relationships: ["tracks": Sample.page([Sample.song("501", name: "Nueva", library: false)])])])))
        let app = try await App { $0.path == "/v1/catalog/es/albums/70" ? StubServer.Reply(body: page.withLock { $0 }, gate: gate) : .init(status: 204, body: Data()) }
        let notices = app.pages.libraryNotices()
        app.pages.editLibrary(.addToPlaylist(id: "p.3"), on: catalogAlbum)
        await app.editor.applied()
        #expect(await eventuallyOnMain { app.stub.count(path: "/v1/catalog/es/albums/70") == 1 })
        await app.service.willForgetAccount?(.another)
        await app.service.didForgetAccount?(.another)
        gate.open()
        #expect(await collect(notices) { $0.work == .ended }.map(\.work) == [.began, .ended])
        await app.editor.idle()
        #expect(try titles(app, "p.3").isEmpty && app.writes.isEmpty)
    }

    /// De trescientas, la segunda tanda falla: la tercera no sale, que dejaría un hueco, y se dice hasta dónde se ha llegado.
    @Test(arguments: [403, 500])
    func siFallaUnaTandaSeParaAhí(status: Int) async throws {
        let sent = Shared(0)
        let app = try await App { _ in
            sent.withLock { $0 += 1 }
            return .init(status: sent.withLock { $0 } == 2 ? status : 204, body: Data())
        }
        let notices = app.pages.libraryNotices(), rows = catalogRows(300)
        app.pages.editLibrary(.addToPlaylist(id: "p.3"), on: rows, in: .librarySongs)
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.writes.count == 2 && app.store.library.pendingEditCount == 0)
        #expect(try titles(app, "p.3") == rows.prefix(100).map(\.title))
        app.editor.hub.send("fin")
        let told = await collect(notices) { $0.message == "fin" }.dropLast()
        let text = String(format: Strings.text(status == 403 ? "edit.addedPartly" : "edit.addedUnconfirmed"), "100", "300")
        #expect(told.count == 1 && told.first?.message.hasPrefix(text) == true && told.first?.isSpokenOnly == false, "\(told.map(\.message))")
    }

    /// Las que no se pueden añadir no cuentan: ni en el total que se dice, ni para saber si ya están todas.
    @Test(arguments: [false, true]) func lasQueNoSePuedenAñadirNoCuentan(fails: Bool) async throws {
        let sent = Shared(0)
        let app = try await App { _ in
            sent.withLock { $0 += 1 }
            return .init(status: fails && sent.withLock { $0 } == 2 ? 403 : 204, body: Data())
        }
        let count = fails ? 150 : 100, unknown = (0..<20).map { TrackRow(id: "sin-\($0)", title: "x", artist: "y") }
        let notices = app.pages.libraryNotices()
        app.pages.editLibrary(.addToPlaylist(id: "p.3"), on: catalogRows(count) + unknown, in: .librarySongs)
        await app.editor.applied()
        await app.editor.idle()
        #expect(try titles(app, "p.3").count == 100 && app.writes.count == (fails ? 2 : 1))
        app.editor.hub.send("fin")
        let told = await collect(notices) { $0.message == "fin" }.dropLast().map(\.message)
        let text = fails ? String(format: Strings.text("edit.addedPartly"), "100", "150") : LibraryNotice.playlistChanged("Vacía", added: true).message
        #expect(told.count == 1 && told.first?.hasPrefix(text) == true, "\(told)")
    }

    /// Lo mismo con una nueva: se queda con las que han entrado.
    @Test func siFallaElRestoDeUnaNuevaSeDice() async throws {
        let app = try await App { url in
            url.path == "/v1/me/library/playlists" ? .json(["data": [["id": "p.nueva", "type": "library-playlists"]]]) : .init(status: 403)
        }
        let notices = app.pages.libraryNotices(), rows = catalogRows(250)
        app.pages.editLibrary(.createPlaylist(name: "Mía"), on: rows, in: .librarySongs)
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.writes.count == 2)
        #expect(try titles(app, "p.nueva") == rows.prefix(100).map(\.title))
        app.editor.hub.send("fin")
        let told = await collect(notices) { $0.message == "fin" }.filter { !$0.isSpokenOnly }.dropLast()
        #expect(told.count == 1 && told.first?.message.hasPrefix(String(format: Strings.text("edit.addedPartly"), "100", "250")) == true, "\(told.map(\.message))")
    }

    @Test func unaPlaylistNuevaConMásDeCienSeCreaUnaVezYRecibeElResto() async throws {
        let app = try await App { url in
            url.path == "/v1/me/library/playlists" ? .json(["data": [["id": "p.nueva", "type": "library-playlists"]]]) : .init(status: 204, body: Data())
        }
        let rows = catalogRows(110)
        app.pages.editLibrary(.createPlaylist(name: "Mía"), on: rows, in: .librarySongs)
        await app.editor.applied()
        await app.editor.idle()
        let sent = zip(app.stub.methods, app.stub.received.map(\.path)).filter { $0.0 == "POST" }.map(\.1)
        #expect(sent == ["/v1/me/library/playlists", "/v1/me/library/playlists/p.nueva/tracks"])
        #expect(try app.stub.bodies.map(identifiers) == [rows.prefix(100).map(\.id), rows.dropFirst(100).map(\.id)])
        #expect(try titles(app, "p.nueva") == rows.map(\.title))
    }

    @Test(arguments: [LibraryCommand.createPlaylist(name: "Mía"), .addToPlaylist(id: "p.1"), .removeFromLibrary, .setFavorite(true)])
    func siNoSePuedeSeDeshaceTodoYSeAvisaUnaVez(command: LibraryCommand) async throws {
        let app = try await App(.small(songs: 12, albums: 2, artists: 2)) { _ in .init(status: 403) }
        let notices = app.pages.libraryNotices(), before = try app.snapshot(), rows = app.rows(.librarySongs)
        // Las que van a una playlist, en más de una petición.
        let isForPlaylist = switch command { case .createPlaylist, .addToPlaylist: true; default: false }
        app.pages.editLibrary(command, on: isForPlaylist ? catalogRows(110) : rows, in: .librarySongs)
        await app.editor.applied()
        await app.editor.idle()
        #expect(try app.snapshot() == before && app.store.library.pendingEditCount == 0)
        app.editor.hub.send("fin")
        let received = await collect(notices) { $0.message == "fin" }
        #expect(received.count == 2, "\(received.map(\.message))")
        // Lo siguiente que se pida se vuelve a decir.
        let again = app.pages.libraryNotices()
        app.pages.editLibrary(command, on: isForPlaylist ? catalogRows(2) : Array(rows.prefix(2)), in: .librarySongs)
        await app.editor.applied()
        await app.editor.idle()
        app.editor.hub.send("fin")
        #expect(await collect(again) { $0.message == "fin" }.count == 2)
    }

    /// A quien usa VoiceOver no se le dice «Añadida a favoritos» una vez por canción.
    @Test func marcarVariasSeDiceUnaVez() async throws {
        let app = try await App(.small(songs: 12, albums: 2, artists: 2))
        let notices = app.pages.libraryNotices(), rows = app.rows(.librarySongs)
        app.pages.editLibrary(.setFavorite(true), on: rows, in: .librarySongs)
        await app.editor.applied()
        await app.editor.idle()
        #expect(rows.allSatisfy { app.pages.favorites?.isFavorite(track: $0.id) == true } && app.writes.count == 12)
        app.editor.hub.send("fin")
        #expect(await collect(notices) { $0.message == "fin" }.map(\.message) == [LibraryNotice.favoriteChanged(true).message, "fin"])
    }

    @Test func quitarVariasDeUnaPlaylistRespetaLasRepetidas() async throws {
        let app = try await App(), rows = app.rows(own)
        #expect(rows.map(\.id) == [firstSong, secondSong, "i.s1000002", firstSong])
        let notices = app.pages.libraryNotices()
        app.pages.editLibrary(.removeFromPlaylist, on: rows, in: own)
        await app.editor.applied()
        #expect(app.rows(own).map(\.id) == [firstSong, firstSong], "la petición se llevaría las dos copias: no se quita ninguna")
        await app.editor.idle()
        #expect(app.writes == ["DELETE", "DELETE"])
        app.editor.hub.send("fin")
        guard case .playlist(let id, _) = own else { return }
        let name = try #require(try app.store.library.playlist(id: id)?.name)
        #expect(await collect(notices) { $0.message == "fin" }.map(\.message) == [Strings.text("edit.repeated"), LibraryNotice.playlistChanged(name, added: false).message, "fin"], "cada cosa se dice una vez, no una por copia")
    }

    // MARK: Lo que se sabe de varias

    /// De una lectura tiene que salir lo mismo que del menú de cada una.
    @Test func loQueSeSabeDeVariasEsLoDeCadaUna() async throws {
        let app = try await App(), pages = app.pages, inLibrary = app.rows(.librarySongs), new = catalogRows(3)
        app.pages.editLibrary(.addToLibrary, on: [new[1]], in: .librarySongs)
        app.pages.editLibrary(.setFavorite(true), on: [inLibrary[4], new[2]], in: .librarySongs)
        app.pages.editLibrary(.suggestLess(true), on: [inLibrary[3], new[0]], in: .librarySongs)
        await app.editor.applied()
        await app.editor.idle()
        #expect(pages.libraryMenu(for: .track(inLibrary[3], route: own))?.isSuggestedLess == true && pages.libraryMenu(for: .track(new[0], route: own))?.isSuggestedLess == true)
        let video = TrackRow(id: "900", title: "Vídeo", artist: "Ana", isVideo: true), unknown = TrackRow(id: "x", title: "?", artist: "?")
        let onlyInPlaylist = app.rows(own).filter { row in !inLibrary.contains { $0.id == row.id } }
        for row in inLibrary + new + onlyInPlaylist + [video, unknown] {
            let one = pages.libraryMenu(for: .track(row, route: own)), many = pages.librarySelection(of: [row], in: own)
            #expect(many.removable == (one?.membership == .canRemove ? [row] : []), "\(row.id)")
            #expect(many.canAdd == (one?.membership == .canAdd) && many.hasFavorite == (one?.isFavorite == true) && many.canFavorite == (one?.isFavorite == false), "\(row.id)")
            #expect(many.hasSuggestedLess == (one?.isSuggestedLess == true) && many.canSuggestLess == (one?.isSuggestedLess == false), "\(row.id)")
        }
        // En una lista que ya es de la biblioteca se lee por otro camino.
        for row in inLibrary { #expect(pages.librarySelection(of: [row], in: .librarySongs) == pages.librarySelection(of: [row], in: own), "\(row.id)") }
        // Y en la página de un álbum, y con alguna que ya no está, también lo dice cada canción.
        for route in [Route.librarySongs, .album(id: "l.a0", library: true)] {
            let some = pages.librarySelection(of: [inLibrary[0], new[0]], in: route)
            #expect(some.removable == [inLibrary[0]] && some.canAdd, "\(route)")
            #expect(pages.librarySelection(of: inLibrary, in: route).removable == inLibrary && !pages.librarySelection(of: inLibrary, in: route).canAdd, "\(route)")
        }
        // Una repetida en la lista se quita una vez.
        #expect(pages.librarySelection(of: [inLibrary[0], new[0], inLibrary[1], inLibrary[0]], in: own).removable == [inLibrary[0], inLibrary[1]])
        #expect(app.pages.librarySelection(of: [], in: own) == LibrarySelection())
    }

    // MARK: La puerta de la edición

    @Test func apagadaNoSeEnvíaNiCambiaNada() async throws {
        let app = try await App(isEnabled: false), before = try app.snapshot(), rows = app.rows(.librarySongs)
        for command in [LibraryCommand.removeFromLibrary, .addToLibrary, .setFavorite(true), .addToPlaylist(id: "p.1"), .createPlaylist(name: "Mía"), .removeFromPlaylist] {
            app.pages.editLibrary(command, on: rows + catalogRows(20), in: own)
            await app.editor.applied()
        }
        await app.editor.idle()
        #expect(try app.snapshot() == before && app.writes.isEmpty)
    }

    /// Lo que se pidió con una cuenta no acaba en la siguiente.
    @Test func siCambiaLaCuentaAMediasNoSeDanMás() async throws {
        let app = try await App()
        app.pages.editLibrary(.addToLibrary, on: catalogRows(30), in: .album(id: "70", library: false))
        await app.editor.applied()
        #expect(try app.store.library.songs().count >= 6 + LibraryEditor.batchSize)
        try await app.store.library.removeAll()
        await app.editor.idle()
        #expect(try app.store.library.songs().isEmpty && app.store.library.pendingEditCount == 0)
        let sent = app.writes.count
        try await Task.sleep(for: .milliseconds(50))
        #expect(sent < 30 && app.writes.count == sent, "lo que no había salido al cambiar ya no sale")
    }

    /// Lo que ya se había visto hecho se envía; lo que quedaba por repartir, no.
    @Test func siSeApagaAMediasNoSeDanMás() async throws {
        let editing = SwitchSetting(key: "presto.tests.\(UUID().uuidString)", defaults: UserDefaults())
        editing.isOn = true
        defer { UserDefaults().removeObject(forKey: editing.key) }
        let app = try await App(.small(songs: 30, albums: 2, artists: 2), editing: editing)
        // En cuanto se ve la primera tanda.
        app.editor.onChange = { [seen = app.editor.onChange] in
            seen?($0)
            editing.isOn = false
        }
        app.pages.editLibrary(.removeFromLibrary, on: app.rows(.librarySongs), in: .librarySongs)
        await app.editor.idle()
        #expect(app.writes.count == LibraryEditor.batchSize)
        #expect(await eventuallyOnMain { app.rows(.librarySongs).count == 30 - LibraryEditor.batchSize })
    }
}

// MARK: - Organizar la barra lateral

@MainActor
@Suite("La barra lateral, organizada desde la interfaz")
struct SidebarEditingTests {
    private nonisolated static let pinsPath = "/v1/me/library/pins"

    /// - Parameters:
    ///   - pinned: los que da Apple.
    ///   - held: si hay una puerta, la siguiente vez que se pidan contesta con los de ese momento, pero no llegan hasta abrirla.
    private func app(pinned: Shared<[String]>, held: Shared<Gate?> = Shared(nil), write: @escaping @Sendable (URL) -> StubServer.Reply = { _ in .init(status: 204, body: Data()) }) async throws -> App {
        let app = try await App { url in
            guard url.path == Self.pinsPath else { return write(url) }
            var reply = StubServer.Reply.json(Sample.page(pinned.withLock { $0 }.map { $0.hasPrefix("l.") ? Sample.album($0, name: $0) : Sample.playlist($0, name: $0) }))
            reply.gate = held.withLock { gate in defer { gate = nil }; return gate }
            return reply
        }
        _ = try await app.access.ready()
        try await app.service.verifyAccount()
        app.pages.refreshSidebar()
        #expect(await eventually { @MainActor in app.pages.cachedSidebar().pins.count == pinned.withLock { $0 }.count })
        return app
    }

    private func titles(_ app: App) -> [String] { app.pages.cachedSidebar().pins.map(\.title) }

    /// Se fija en el acto, en la barra y en su página, y sigue ahí cuando Apple manda la lista de verdad.
    @Test func loQueSeFijaSeVeEnLaBarraYEnSuPágina() async throws {
        let pinned = Shared(["p.1"])
        let app = try await app(pinned: pinned) { url in
            if url.path == Self.pinsPath + "/l.a0" { pinned.withLock { $0.append("l.a0") } }
            return .init(status: 202, body: Data())
        }
        let page = PageModel(route: .pins, source: app.pages)
        page.activate(paint: nil)
        #expect(await eventually { await page.state.content?.cardTitles == ["p.1"] })
        var sidebar = app.pages.sidebarPins().makeAsyncIterator()
        #expect(await sidebar.next()?.map(\.id) == ["p.1"])
        app.pages.editLibrary(.pin, on: libraryAlbum)
        await app.editor.applied()
        #expect(titles(app) == ["p.1", "Álbum 0"] && app.pages.cachedState(for: .pins)?.content?.cardTitles == ["p.1", "Álbum 0"])
        #expect(await sidebar.next()?.map(\.id) == ["p.1", "l.a0"])
        #expect(app.pages.cachedSidebar().pins.last?.artwork != nil)
        // Al aceptarlo se vuelve a pedir la lista, y vale la de Apple.
        #expect(await eventually { @MainActor in titles(app) == ["p.1", "l.a0"] && page.state.content?.cardTitles == ["p.1", "l.a0"] })
        app.pages.organizeSidebar(.movePin(id: "l.a0", after: nil))
        await app.editor.applied()
        #expect(titles(app) == ["l.a0", "p.1"])
        page.deactivate()
        await app.editor.idle()
    }

    /// La página se estaba cargando al fijar: lo que llega es de antes, y hay que pedirlo otra vez.
    @Test func siLaPáginaDeFijadosSeEstabaCargandoSeVuelveAPedir() async throws {
        let pinned = Shared(["p.1"]), held = Shared<Gate?>(nil), gate = Gate()
        let app = try await app(pinned: pinned, held: held) { url in
            if url.path == Self.pinsPath + "/l.a0" { pinned.withLock { $0.append("l.a0") } }
            return .init(status: 202, body: Data())
        }
        held.withLock { $0 = gate }
        let page = PageModel(route: .pins, source: app.pages)
        page.activate(paint: nil)
        #expect(await eventually { held.withLock { $0 == nil } })
        app.pages.editLibrary(.pin, on: libraryAlbum)
        await app.editor.applied()
        await app.editor.idle()
        gate.open()
        #expect(await eventually { await page.state.content?.cardTitles == ["p.1", "l.a0"] })
        page.deactivate()
    }

    /// Con el cliente de verdad: el 40000 de Apple al fijar, y no el de otra petición.
    @Test func siNoCabenMásLoDiceYNoSeQuedaFijado() async throws {
        let app = try await app(pinned: Shared(["p.1"])) { _ in
            .init(status: 400, body: Data(#"{"errors":[{"id":"X","title":"Bad Request","detail":"x","status":"400","code":"40000"}]}"#.utf8))
        }
        let notices = app.pages.libraryNotices(), before = app.stub.count(path: Self.pinsPath)
        app.pages.editLibrary(.pin, on: libraryAlbum)
        await app.editor.applied()
        await app.editor.idle()
        #expect(await collect(notices) { _ in true }.map(\.message) == [Strings.text("edit.pinLimit")])
        #expect(titles(app) == ["p.1"])
        #expect(await eventually { app.stub.count(path: Self.pinsPath) == before + 1 }, "lo que se creía fijado no era todo")
    }

    /// Apple puede seguir mandando un fijado que ya no está en la biblioteca.
    @Test func alQuitarDeLaBibliotecaAlgoFijadoSuFilaDesaparece() async throws {
        let refuses = Shared(true)
        // El último lo acaban de fijar en otro sitio y aún no se ha leído: sale.
        let app = try await app(pinned: Shared(["p.1", "l.a0", "p.nueva"])) { _ in .init(status: refuses.withLock { $0 } ? 403 : 204, body: Data()) }
        app.pages.editLibrary(.removeFromLibrary, on: ownPlaylist)
        await app.editor.applied()
        #expect(titles(app) == ["l.a0", "p.nueva"])
        await app.editor.idle()
        #expect(titles(app) == ["p.1", "l.a0", "p.nueva"], "Apple no lo ha aceptado")
        refuses.withLock { $0 = false }
        app.pages.editLibrary(.removeFromLibrary, on: ownPlaylist)
        app.pages.editLibrary(.removeFromLibrary, on: libraryAlbum)
        await app.editor.applied()
        await app.editor.idle()
        #expect(titles(app) == ["p.nueva"])
        // Y ya no cuenta para los seis que caben.
        #expect(app.editor.pinned() == ["p.nueva"])
    }

    /// La fila de una canción fijada abre su álbum, pero lo fijado es la canción: quitarla no es quitar el álbum.
    @Test func elMenúDeUnaCanciónFijadaEsElSuyo() async throws {
        let app = try await app(pinned: Shared(["p.1"]))
        app.pages.editLibrary(.pin, on: libraryTarget(firstSong))
        await app.editor.applied()
        let pin = try #require(app.pages.cachedSidebar().pins.last)
        #expect(pin.track?.id == firstSong && pin.route == .album(id: "l.a0", library: true))
        await app.editor.idle()
        #expect(app.writes == ["POST"])
        let loose = try MusicAPIDecoder.decode(Song.self, from: JSONSerialization.data(withJSONObject: Sample.song("i.9")))
        #expect(DisplayMapper.pin(.song(loose)) == nil, "sin álbum no tiene página")
    }

    @Test func cambiarElOrdenSeVeEnLaPágina() async throws {
        let app = try await App(), own = Route.playlist(id: "p.1", library: true)
        #expect(app.pages.canReorderTracks(in: own) && !app.pages.canReorderTracks(in: .playlist(id: "p.2", library: true)) && !app.pages.canReorderTracks(in: .librarySongs))
        let before = app.rows(own).map(\.id)
        #expect(app.pages.moveTracks(at: [0], to: 3, of: app.rows(own), in: own))
        await app.editor.applied()
        #expect(app.rows(own).map(\.id) == [before[1], before[2], before[0], before[3]])
        #expect(!app.pages.moveTracks(at: [0], to: 3, of: app.rows(.librarySongs), in: .librarySongs))
        await app.editor.idle()
    }

    /// La sincronización ha guardado el orden de otro dispositivo y la página aún enseña el de antes.
    @Test func moverSobreUnaPáginaAtrasadaSoloLaPoneAlDía() async throws {
        let app = try await App(), own = Route.playlist(id: "p.1", library: true)
        let page = PageModel(route: own, source: app.pages)
        page.activate(paint: nil)
        #expect(await eventuallyOnMain { page.state.content?.rowList.count == 4 })
        let shown = page.state.content?.rowList ?? []
        app.fake.change { $0.edit(playlist: "p.1") { $0.tracks.swapAt(0, 1) } }
        try await app.service.refreshPlaylist(id: "p.1")
        let notices = app.pages.libraryNotices(), saved = [1, 0, 2, 3].map { shown[$0].id }
        #expect(app.pages.moveTracks(at: [0], to: 3, of: shown, in: own))
        await app.editor.applied()
        #expect(await eventuallyOnMain { page.state.content?.rowList.map(\.id) == saved })
        app.editor.hub.send("fin")
        #expect(await collect(notices) { $0.message == "fin" }.map(\.message) == [Strings.text("edit.playlistChanged"), "fin"])
        await app.editor.idle()
        #expect(app.writes.isEmpty)
        page.deactivate()
    }

    /// Quien la acaba de crear tiene abierta la página con el identificador provisional, y los avisos llegan con el de Apple.
    @Test func moverEnUnaPlaylistReciénCreadaSeVeEnSuPágina() async throws {
        let held = Gate()
        let app = try await App { url in
            var reply: StubServer.Reply = url.path == "/v1/me/library/playlists" ? .json(["data": [["id": "p.nueva", "type": "library-playlists"]]]) : .init(status: 204, body: Data())
            if url.path.hasSuffix("/p.nueva/tracks") { reply.gate = held }
            return reply
        }
        app.pages.editLibrary(.createPlaylist(name: "Mía"), on: Array(app.rows(.librarySongs).prefix(4)), in: .librarySongs)
        await app.editor.applied()
        let created = try #require(app.pages.cachedSidebar().playlists.first { $0.name == "Mía" }?.route)
        #expect(created != .playlist(id: "p.nueva", library: true), "aún con el provisional")
        let page = PageModel(route: created, source: app.pages)
        page.activate(paint: nil)
        func shown() -> [TrackRow] { page.state.content?.rowList ?? [] }
        #expect(await eventuallyOnMain { shown().count == 4 })
        await app.editor.idle()
        #expect(app.store.library.canonicalPlaylistID(provisionalID(created)) == "p.nueva")
        let before = shown().map(\.id), notices = app.pages.libraryNotices()
        // Dos veces seguidas, sin esperar a Apple: la segunda parte de lo que se ve tras la primera.
        #expect(app.pages.moveTracks(at: [0], to: 4, of: shown(), in: created))
        await app.editor.applied()
        #expect(app.rows(created).map(\.id) == [before[1], before[2], before[3], before[0]], "sin esperar a la base")
        #expect(await eventuallyOnMain { shown().map(\.id) == [before[1], before[2], before[3], before[0]] })
        #expect(app.pages.moveTracks(at: [0], to: 4, of: shown(), in: created))
        await app.editor.applied()
        app.editor.hub.send("fin")
        #expect(await !collect(notices) { $0.message == "fin" }.map(\.message).contains(Strings.text("edit.playlistChanged")))
        held.open()
        await app.editor.idle()
        page.deactivate()
    }

    /// Lo mismo cuando lo que cambia llega de Apple.
    @Test func loQueCambiaEnOtroDispositivoSeVeEnUnaReciénCreada() async throws {
        let app = try await App { url in
            url.path == "/v1/me/library/playlists" ? .json(["data": [["id": "p.nueva", "type": "library-playlists"]]]) : .init(status: 204, body: Data())
        }
        let rows = Array(app.rows(.librarySongs).prefix(4))
        app.pages.editLibrary(.createPlaylist(name: "Mía"), on: rows, in: .librarySongs)
        await app.editor.applied()
        let created = try #require(app.pages.cachedSidebar().playlists.first { $0.name == "Mía" }?.route)
        await app.editor.idle()
        app.fake.change { content in
            let songs = content.songs
            content.playlists.append(.init(id: "p.nueva", name: "Mía", modified: "2026-01-01T00:00:00Z", tracks: rows.compactMap { row in songs.first { $0.id == row.id } }))
        }
        try await LibrarySynchronizer(library: app.store.library, transport: app.fake).sync()
        let page = PageModel(route: created, source: app.pages)
        page.activate(paint: nil)
        func shown() -> [String] { page.state.content?.rowList.map(\.id) ?? [] }
        #expect(await eventuallyOnMain { shown().count == 4 })
        // La página pide sus canciones al abrirse: que lo de después no lo traiga eso.
        try await app.service.refreshPlaylist(id: "p.nueva")
        await drain()
        let before = shown()
        app.fake.change { $0.edit(playlist: "p.nueva") { $0.tracks.swapAt(0, 1) } }
        try await app.service.refreshPlaylist(id: "p.nueva")
        #expect(await eventuallyOnMain { shown() == [before[1], before[0], before[2], before[3]] })
        page.deactivate()
    }

    /// Las carpetas salen de la base local: se ven al volver.
    @Test func lasCarpetasSeVenAlMomento() async throws {
        let app = try await App()
        app.pages.organizeSidebar(.createFolder(name: "Viajes", containing: "p.1"))
        await app.editor.applied()
        let folder = try #require(app.pages.cachedSidebar().playlists.first { $0.isFolder })
        #expect(folder.name == "Viajes" && folder.children.map(\.id) == ["p.1"] && folder.children.first?.canEdit == true)
        await app.editor.idle()
    }
}
