import Foundation
import LibrarySync
import LibraryTestSupport
import MusicAPI
import Observation
@testable import PrestoUI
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
    let access: APIAccess

    init(
        _ content: LibraryTestSupport.FakeAppleMusic.Content = .small(songs: 6, albums: 2, artists: 2), isEnabled: Bool = true,
        editing: SwitchSetting? = nil, clientAllowsWrites: Bool? = nil, onDisk: Bool = false, write: @escaping @Sendable (URL) -> StubServer.Reply = { _ in .init(status: 204, body: Data()) }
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
        editor = LibraryEditor(library: service, transport: AppLibraryTransport(access: access), editing: editing ?? .fixed(isEnabled))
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
        let app = try await App { _ in failure.reply }
        let notices = app.pages.libraryNotices()
        let before = try app.snapshot()
        // Si lo que se quita ya no está, no ha fallado nada: `quitarLoQueYaNoEstáNoEsUnFallo`.
        let commands = everyCommand.filter { failure != .notFound || ![.removeFromLibrary, .removeFromPlaylist].contains($0.0) }
        for (command, target) in commands {
            let sent = app.writes.count
            app.pages.editLibrary(command, on: target)
            #expect(try app.snapshot() != before, "\(command): no se ve al momento")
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

    /// Lo han quitado en otro dispositivo y aquí aún salía: queda quitado, sin avisar de nada.
    @Test func quitarLoQueYaNoEstáNoEsUnFallo() async throws {
        for (command, target) in everyCommand where [.removeFromLibrary, .removeFromPlaylist].contains(command) {
            let app = try await App { _ in Failure.notFound.reply }
            let notices = app.pages.libraryNotices()
            let before = try app.snapshot()
            app.pages.editLibrary(command, on: target)
            await app.editor.idle()
            #expect(try app.snapshot() != before, "\(command)")
            #expect(app.writes == ["DELETE"] && app.store.library.pendingEditCount == 0)
            #expect(await collect(notices, turns: 10) { _ in false }.isEmpty)
        }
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

    // MARK: Interruptor de Ajustes

    private func withSwitch(_ environment: [String: String] = [:], saved: Bool? = nil, _ body: (App, SwitchSetting) async throws -> Void) async throws {
        let name = "presto.tests.\(UUID().uuidString)", defaults = try #require(UserDefaults(suiteName: name))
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
            }
            #expect(try app.snapshot() == before)
            await app.editor.idle()
            #expect(app.writes.isEmpty)

            editing.isOn = true
            #expect(app.pages.canEditLibrary && app.pages.libraryMenu(for: ownPlaylist) != nil)
            app.pages.editLibrary(.addToLibrary, on: catalogTarget)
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
            editing.isOn = false
            await app.editor.idle()
            #expect(app.writes == ["POST"])
        }
    }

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

    // MARK: Quitar lo que enseña la página

    private func openAlbum(in app: App) async throws -> PageModel {
        // La tienda y la cuenta se averiguan antes: saberlas por primera vez descarta todas las páginas.
        _ = try await app.access.ready()
        try await app.service.checkAccount()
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
        #expect(await eventually { await page.state.content?.title == "El del catálogo" })
        #expect(page.state.errorMessage == nil && page.state.content?.rowList.map(\.id) == ["1"])
        await app.editor.idle()
        #expect(app.stub.count(path: "/v1/me/library/albums/l.a0") == 1, "solo el borrado: no se pregunta a Apple por lo que se acaba de borrar")
        // Desde ahí se puede volver a añadir, y es el del catálogo.
        #expect(app.pages.libraryMenu(for: libraryAlbum)?.membership == .canAdd)
        #expect(app.pages.links(of: libraryAlbum).address?.lastPathComponent == catalogID)
        app.pages.editLibrary(.addToLibrary, on: libraryAlbum)
        #expect(try app.store.library.tracks(ofAlbum: MusicID.local + catalogID).count == 1)
        await app.editor.idle()
        page.deactivate()
    }

    /// Sin red, o si ya no está en el catálogo, no queda lo de antes con un aviso de que no se ha podido actualizar.
    @Test func siTampocoLlegaElDelCatálogoSeDiceQueYaNoEstá() async throws {
        let app = try await App { url in url.path.hasPrefix("/v1/catalog/") ? .init(status: 404) : .init(status: 204, body: Data()) }
        let page = try await openAlbum(in: app)
        app.pages.editLibrary(.removeFromLibrary, on: libraryAlbum)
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
        try await app.service.checkAccount()
        let page = PageModel(route: route, source: app.pages)
        page.activate(paint: nil)
        #expect(await eventually { await page.state.content?.cardTitles == ["Corta", "Larga", "Nueva"] })
        let path = route == .pins ? "/v1/me/library/pins" : "/v1/me/library/playlists"
        #expect(app.stub.count(path: path) == 1)

        // Apple no lo acepta: desaparece y vuelve.
        refuses.withLock { $0 = true }
        app.pages.editLibrary(.removeFromLibrary, on: ownPlaylist)
        #expect(app.pages.cachedState(for: route)?.content?.cardTitles == ["Larga", "Nueva"])
        await app.editor.idle()
        #expect(app.pages.cachedState(for: route)?.content?.cardTitles == ["Corta", "Larga", "Nueva"])

        refuses.withLock { $0 = false }
        app.pages.editLibrary(.removeFromLibrary, on: ownPlaylist)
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
        #expect(own.membership == .canRemove && own.canRename && own.isOwnPlaylist && own.playlists == nil)
        let other = try #require(app.pages.libraryMenu(for: catalogPlaylist))
        #expect(other.membership == .canAdd && !other.canRename && !other.isOwnPlaylist)

        #expect(app.pages.libraryMenu(for: .card(MediaCard(id: "ra.1", title: "Emisora", route: .station(id: "ra.1")))) == nil)
        #expect(app.pages.libraryMenu(for: .card(MediaCard(id: "1", title: "Artista", route: .artist(id: "1", library: false)))) == LibraryMenuState(isFavorite: false), "un artista solo se marca")
        let song = MediaCard(id: "500", title: "x", playable: .track(catalogRow))
        #expect(app.pages.libraryMenu(for: .card(song))?.membership == .canAdd)

        app.pages.editLibrary(.addToLibrary, on: catalogTarget)
        app.pages.editLibrary(.setFavorite(true), on: catalogTarget)
        let after = try #require(app.pages.libraryMenu(for: catalogTarget))
        #expect(after.membership == .canRemove && after.isFavorite == true)
        await app.editor.idle()
    }

    // MARK: Vídeos

    /// Un vídeo del catálogo en una lista, sin guardar: que lo es solo lo dice la fila.
    @Test func unVídeoDelCatálogoVaAUnaPlaylistComoVídeoYNadaMás() async throws {
        let app = try await App()
        var row = catalogRow
        row.isVideo = true
        for video in [LibraryTarget.track(row, route: .playlist(id: "pl.x", library: false)), .card(MediaCard(id: "500", title: "x", playable: .track(row)))] {
            let menu = try #require(app.pages.libraryMenu(for: video))
            #expect(menu.membership == nil && menu.isFavorite == nil && menu.playlists?.count == 3)
            let before = try app.snapshot()
            for command in [LibraryCommand.addToLibrary, .removeFromLibrary, .setFavorite(true)] { app.pages.editLibrary(command, on: video) }
            await app.editor.idle()
            #expect(try app.writes.isEmpty && app.snapshot() == before, "no hay orden de vídeos: se enviaría como canción")
        }
        let video = LibraryTarget.track(row, route: .playlist(id: "pl.x", library: false))
        app.pages.editLibrary(.addToPlaylist(id: "p.1"), on: video)
        #expect(app.rows(.playlist(id: "p.1", library: true)).last?.isVideo == true)
        app.pages.editLibrary(.createPlaylist(name: "Nueva"), on: video)
        await app.editor.idle()
        #expect(app.stub.bodies.count == 2)
        #expect(app.stub.bodies.allSatisfy { $0.contains(#""type":"music-videos""#) && !$0.contains(#""songs""#) }, "\(app.stub.bodies)")
    }

    /// Uno ya guardado: quitarlo o marcarlo también se pediría como si fuera una canción.
    @Test func unVídeoGuardadoSoloSeMueveEntrePlaylists() async throws {
        var content = LibraryTestSupport.FakeAppleMusic.Content.small(songs: 6, albums: 2, artists: 2)
        for index in content.playlists.indices {
            for track in content.playlists[index].tracks.indices where content.playlists[index].tracks[track].id == secondSong { content.playlists[index].tracks[track].isVideo = true }
        }
        for index in content.songs.indices where content.songs[index].id == secondSong { content.songs[index].isVideo = true }
        let app = try await App(content), video = libraryTarget(secondSong, route: .playlist(id: "p.1", library: true))
        let menu = try #require(app.pages.libraryMenu(for: video))
        #expect(menu.membership == nil && menu.isFavorite == nil && menu.playlists != nil && menu.canRemoveFromPlaylist)
        app.pages.editLibrary(.removeFromLibrary, on: video)
        app.pages.editLibrary(.setFavorite(true), on: video)
        await app.editor.idle()
        #expect(app.writes.isEmpty)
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
        #expect(app.rows(.librarySongs).count == 3_049)
        #expect(milliseconds < 200)
        watching.cancel()
        await app.editor.idle()
    }
}
