import Foundation
import LibraryTestSupport
import MusicAPI
import PreferencesTestSupport
import Store
import Testing
import VideoEngine
@testable import AppCore
@testable import Engine
@testable import EngineTestSupport
@testable import PrestoUI

private typealias FakeLibrary = LibraryTestSupport.FakeAppleMusic

/// La sesión del Mac: se puede cerrar, o ser de otra persona.
private struct FakeSession: UserTokenProviding {
    let token = Shared<String?>("uno")
    /// El sistema no contesta: ni sí ni no.
    let isBroken = Shared(false)
    let refusals = Shared(0)

    func userToken(developerToken: String, forceRefresh: Bool) async throws -> String {
        if isBroken.withLock({ $0 }) {
            refusals.withLock { $0 += 1 }
            throw URLError(.timedOut)
        }
        guard let token = token.withLock({ $0 }) else { throw MusicSessionClosed() }
        return token
    }
}

/// Unas preferencias que no guardan nada: el ámbito del buscador no pasa de una prueba a otra.
final class ForgetfulDefaults: UserDefaults {
    override func string(forKey key: String) -> String? { nil }
    override func set(_ value: Any?, forKey key: String) {}
}

/// La app con la ventana abierta, y una cuenta de la que todo lo que llega lleva el nombre de su dueño.
@MainActor
private final class Rig {
    static let accountKey = RawRequest(APIRequest.socialProfile, context: testContext).cacheKey
    static let pinsKey = RawRequest(APIRequest.libraryPins, context: testContext).cacheKey
    nonisolated static let childrenPath = "/v1/me/library/playlist-folders/p.playlistsroot/children"

    let store: LocalStore
    let session = FakeSession()
    let owner = Shared("Vieja")
    let delays = Shared<[String: TimeInterval]>([:])
    /// Respuestas que esperan a que la prueba las suelte.
    let gates = Shared<[String: Gate]>([:])
    let server: StubServer
    let music: FakeLibrary
    let tokens = UserTokenWatch()
    let userTokens: any UserTokenProviding
    let player: PlayerCoordinator
    /// La sesión tal como la lleva Ajustes, con sus propias preferencias.
    let preferences = ScratchPreferences.name()
    let sessionHere: AccountSession
    let access: APIAccess
    let service: LibraryService
    let source: LivePageSource
    let root: RootModel
    private var following: Task<Void, Never>?

    /// - Parameter route: página abierta al empezar.
    init(store: LocalStore = .inMemory(), knowsStorefront: Bool = true, station: String? = "ra.u-uno", route: Route = .madeForYou) throws {
        self.store = store
        let owner = owner, delays = delays, gates = gates
        server = StubServer { url, _ in
            let who = owner.withLock { $0 }
            var reply: StubServer.Reply = switch url.path {
            case "/v1/me/storefront": .json(Sample.storefront)
            case "/v1/editorial/es/groupings": .json(Sample.page([["id": "1", "type": "groupings"]]))
            case "/v1/me/social/profile": .json(Sample.page([["id": "sp", "type": "personal-social-profiles", "attributes": ["name": who]]]))
            case "/v1/me/library/pins": .json(Sample.page([Sample.playlist("p.\(who)", name: "Fijado \(who)")]))
            case let path where path.contains("playlist"): .json(Sample.page([Sample.playlist("p.\(who)", name: "Lista \(who)")], total: 1))
            default: .json(Sample.page([]))
            }
            reply.delay = delays.withLock { $0[url.path] ?? 0 }
            reply.gate = gates.withLock { $0[url.path] }
            return reply
        }
        music = FakeLibrary(Self.library(owner: "Vieja", station: station))
        if knowsStorefront { try store.state.set(testContext, for: .apiContext) }
        let preferences = preferences
        sessionHere = AccountSession(defaults: UserDefaults(suiteName: preferences)!)
        let gate = SessionUserTokens(base: session) { UserDefaults(suiteName: preferences)!.bool(forKey: AccountSession.key) }
        let userTokens = WatchedUserTokens(base: gate, watch: tokens), server = server
        self.userTokens = userTokens
        access = APIAccess(state: store.state, preferredLanguages: ["en-GB"]) { context in
            MusicAPIClient(
                developerTokens: FakeTokens(), userTokens: userTokens, storefront: context?.storefront, language: context?.language, session: server.session,
                retryPolicy: RetryPolicy(rateLimitRetries: 0, transientRetries: 0, baseDelay: 0.01, maximumDelay: 0.05)
            )
        }
        // La biblioteca también necesita la sesión, como la de verdad.
        music.intercept { _, _ in
            do { _ = try await userTokens.userToken(developerToken: "", forceRefresh: false) } catch { throw MusicAPIError.userTokenUnavailable(error) }
            return nil
        }
        service = LibraryService(store: store.library, transport: music, tokens: tokens, window: .milliseconds(20))
        sessionHere.connect(tokens: userTokens, library: service)
        source = LivePageSource(access: access, cache: store.responses, library: service)
        let backend = FakeBackend(), pages = source
        player = PlayerCoordinator(state: store.state) { PlayerEngine(backend: backend) }
        source.player = player
        root = RootModel(source: source, initialRoute: route, player: player.bar, search: LiveSearchSource(access: access) { pages.searchLibrary($0, limitPerKind: $1) }, isDebugPanelVisible: false, defaults: ForgetfulDefaults())
        root.start()
        follow()
    }

    private func follow() {
        let root = root
        following = Task { await root.followSidebar() }
    }

    /// Lo que hace SwiftUI al cerrar la ventana y al reabrirla: el modelo es el mismo.
    func closeWindow() {
        following?.cancel()
        root.stop()
    }

    func openWindow() {
        root.start()
        follow()
    }

    private static func library(owner: String, station: String?) -> FakeLibrary.Content {
        var content = FakeLibrary.Content()
        content.stationID = station
        content.playlists = [.init(id: "p.\(owner)", name: "Lista \(owner)", modified: "2026-01-01T00:00:00Z", tracks: [])]
        content.folders = ["p.playlistsroot": [.playlist("p.\(owner)")]]
        return content
    }

    func signOut() { session.token.withLock { $0 = nil } }
    func signIn(owner name: String, token: String, station: String?) {
        owner.withLock { $0 = name }
        music.change { $0 = Self.library(owner: name, station: station) }
        session.token.withLock { $0 = token }
    }

    /// Una vuelta de la sincronización.
    func round() {
        service.stop()
        service.start()
    }

    var sidebar: SidebarContents { root.sidebar }
    /// La que pinta la ventana.
    var page: PageModel { root.page(for: root.navigation.current) }
    /// Todo lo que se lee en la ventana.
    var texts: [String] {
        [sidebar.account?.name].compactMap { $0 } + sidebar.pins.map(\.title) + sidebar.playlists.map(\.name) + (page.state.content?.cardTitles ?? []) + searchTexts
    }
    /// Lo escrito en el buscador y lo que ha encontrado.
    var searchTexts: [String] {
        let search = root.search
        let suggested = search.suggestions.map { if case .item(let card) = $0 { card.title } else { "sugerencia" } }
        return [search.text].filter { !$0.isEmpty } + [search.library, search.resultsLibrary].flatMap { found in found.songs.map(\.title) + (found.albums + found.artists + found.playlists).map(\.title) } + suggested
    }
    func shows(_ text: String) -> Bool { texts.contains { $0.contains(text) } }
    func saved(_ key: String) -> String { (try? store.responses.response(forKey: key)).flatMap { String(data: $0.body, encoding: .utf8) } ?? "nada" }
    func until(_ condition: @escaping @MainActor (Rig) -> Bool) async -> Bool { await eventually { [self] in await condition(self) } }

    func showsEverythingOf(_ name: String) async -> Bool {
        await until { $0.sidebar.account?.name == name && $0.sidebar.pins.map(\.title) == ["Fijado \(name)"] && $0.sidebar.playlists.map(\.name) == ["Lista \(name)"] && $0.page.state.content?.cardTitles == ["Lista \(name)"] }
    }

    func stop() {
        service.stop()
        following?.cancel()
        root.stop()
        UserDefaults(suiteName: preferences)?.removePersistentDomain(forName: preferences)
    }
}

enum OpenPanel: CaseIterable {
    case queue, lyrics, lyricsFullScreen

    @MainActor func open(in root: RootModel) {
        switch self {
        case .queue: root.toggleQueue()
        case .lyrics: root.toggleLyrics()
        case .lyricsFullScreen:
            root.toggleLyrics()
            root.toggleLyricsFullScreen()
        }
    }

    @MainActor func isOpen(in root: RootModel) -> Bool {
        switch self {
        case .queue: root.isQueueVisible
        case .lyrics: root.isLyricsVisible
        case .lyricsFullScreen: root.isLyricsFullScreen
        }
    }
}

/// Nadie puede ver nada de la cuenta de otra persona. Todos los datos son inventados.
@MainActor
@Suite(.timeLimit(.minutes(1))) struct SidebarPrivacyTests {
    /// Las estrellas también son de la cuenta: ni en pantalla ni en el disco.
    @Test func signingOutForgetsTheFavorites() async throws {
        let rig = try Rig()
        rig.round()
        #expect(await rig.showsEverythingOf("Vieja"))
        try await rig.store.library.write { try $0.saveFavorites(.artist, checked: ["7"], favorites: ["7"]) }
        // Apple no llega a contestar: lo que se ve es lo guardado.
        rig.delays.withLock { $0["/v1/me/ratings/artists"] = 30 }
        rig.source.loadFavorite(ofArtist: "7")
        #expect(await rig.until { $0.source.favorites?.isFavorite(artist: "7") == true })

        rig.signOut()
        rig.round()
        #expect(await rig.until { $0.sidebar.account == nil && $0.source.favorites?.isFavorite(artist: "7") == false })
        #expect(try rig.store.library.favorites(.artist).isEmpty)
        rig.stop()
    }

    /// La emisora personal y la letra están en rutas del catálogo, pero son de quien las pide.
    @Test(arguments: [LibraryService.AccountChange.closed, .another])
    func theAccountDataOutsideMeIsForgottenToo(change: LibraryService.AccountChange) async throws {
        let rig = try Rig(route: .radio)
        defer { rig.stop() }
        let station = RawRequest(APIRequest.personalStation, context: testContext).cacheKey
        let lyrics = RawRequest(APIRequest<Page<LyricsResource>>.syllableLyrics(songID: "11"), context: testContext).cacheKey
        // Como la guardaban las versiones anteriores.
        let oldStation = APIRequest.personalStation.resolved(storefront: testContext.storefront, language: testContext.language).cacheKey
        let oldLyrics = [APIRequest<Page<LyricsResource>>.syllableLyrics(songID: "11"), .lyrics(songID: "11")]
            .map { $0.resolved(storefront: testContext.storefront, language: testContext.language).cacheKey }
        let catalog = RawRequest(APIRequest.editorialBrowse, context: testContext).cacheKey
        // Leer la página es lo que hace la ventana: sin eso no se pide.
        #expect(await rig.until { _ = $0.page; return $0.saved(station) != "nada" }, "la página de Radio guarda la emisora con esa clave")
        for key in [lyrics, oldStation, catalog] + oldLyrics { try await rig.store.responses.store(Data("{}".utf8), forKey: key) }

        await rig.service.willForgetAccount?(change)
        #expect(rig.saved(station) == "nada")
        #expect(rig.saved(lyrics) == "nada")
        #expect(rig.saved(oldStation) == "nada")
        #expect(oldLyrics.map(rig.saved) == ["nada", "nada"])
        #expect(rig.saved(catalog) == "{}", "lo que es igual para todos se queda")
    }

    /// Una cuenta sin emisora personal se duda en cada arranque con red. La letra vista ayer tiene que seguir ahí al
    /// quedarse sin conexión; lo demás de la cuenta, no. Si el token cambia con la app abierta, tampoco la letra.
    @Test func theLyricsSurviveTheDoubtOfEveryLaunch() async throws {
        let rig = try Rig(station: nil)
        defer { rig.stop() }
        let lyrics = RawRequest(APIRequest<Page<LyricsResource>>.syllableLyrics(songID: "11"), context: testContext).cacheKey
        let station = RawRequest(APIRequest.personalStation, context: testContext).cacheKey
        let relation = RawRequest(APIRequest<Page<Song>>.librarySongCatalog(id: "i.abc"), context: testContext).cacheKey
        let song = "/v1/catalog/es/songs/11"
        for key in [lyrics, station, relation, song] { try await rig.store.responses.store(Data("{}".utf8), forKey: key) }

        try await rig.service.verifyAccount()
        #expect([lyrics, station, relation, song].map(rig.saved) == ["{}", "nada", "nada", "{}"])

        await rig.service.willForgetAccount?(.unknown(isNewToken: true))
        #expect([lyrics, song].map(rig.saved) == ["nada", "nada"])
    }

    /// La foto de la cuenta y las carátulas que ha subido su dueño están en la caché de imágenes.
    @Test func signingOutForgetsTheArtwork() async throws {
        let rig = try Rig(), wipes = Shared(0)
        rig.source.forgetArtwork = { wipes.withLock { $0 += 1 } }
        rig.round()
        #expect(await rig.showsEverythingOf("Vieja"))
        #expect(wipes.withLock { $0 } == 0)
        rig.signOut()
        rig.round()
        #expect(await rig.until { _ in wipes.withLock { $0 } == 1 })
        rig.stop()
    }

    @Test(arguments: [(LibraryService.AccountChange.closed, 1), (.another, 1), (.unknown(isNewToken: true), 1), (.unknown(isNewToken: false), 0)])
    func whenTheArtworkIsForgotten(change: LibraryService.AccountChange, times: Int) async throws {
        let rig = try Rig(), wipes = Shared(0)
        defer { rig.stop() }
        rig.source.forgetArtwork = { wipes.withLock { $0 += 1 } }
        await rig.service.willForgetAccount?(change)
        #expect(wipes.withLock { $0 } == times)
    }

    /// Cerrar la sesión con la app abierta: no queda nada, tampoco en la página que se está viendo ni al
    /// abrir la app otra vez.
    @Test func signingOutForgetsEverything() async throws {
        let rig = try Rig()
        rig.round()
        #expect(await rig.showsEverythingOf("Vieja"))
        #expect(await rig.until { $0.saved(Rig.accountKey).contains("Vieja") && $0.saved(Rig.pinsKey).contains("Vieja") })

        rig.signOut()
        rig.round()
        #expect(await rig.until { $0.sidebar == SidebarContents() && $0.texts.isEmpty })
        #expect(await rig.until { (try? $0.store.library.accountID()) == .some(nil) })
        #expect(rig.saved(Rig.accountKey) == "nada" && rig.saved(Rig.pinsKey) == "nada")
        #expect(rig.store.state.value(for: .apiContext) == nil)
        rig.stop()

        let relaunched = try Rig(store: rig.store, knowsStorefront: false)
        defer { relaunched.stop() }
        #expect(relaunched.sidebar == SidebarContents() && relaunched.texts.isEmpty)
    }

    /// Lo buscado en «Tu biblioteca» era de la cuenta anterior: ni el texto ni lo encontrado siguen ahí, se
    /// cierre la sesión o se cambie de cuenta, a medio escribir o viendo los resultados.
    @Test(arguments: [false, true], [false, true]) func changingAccountForgetsTheSearch(showsResults: Bool, isSignOut: Bool) async throws {
        let rig = try Rig(route: .search)
        defer { rig.stop() }
        rig.round()
        let search = rig.root.search
        search.setScope(.library)
        // Escribir otra vez busca otra vez: la biblioteca puede no haber llegado aún.
        #expect(await rig.until {
            $0.root.search.setText("")
            $0.root.search.setText("lista")
            return $0.searchTexts == ["lista", "Lista Vieja"]
        })
        if showsResults {
            search.submit()
            guard case .results = search.mode else { return #expect(Bool(false), "no enseña resultados") }
        }

        if isSignOut { rig.signOut() } else { rig.signIn(owner: "Nueva", token: "dos", station: "ra.u-dos") }
        rig.round()
        #expect(await rig.until { $0.searchTexts.isEmpty })
        #expect(search.mode == .landing && search.resultsPage == nil && search.selection == nil)
        #expect(search.scope == .library, "dónde se busca es del Mac, no de la cuenta")
        #expect(rig.root.navigation.current.route == .search)
        guard !isSignOut else { return }
        #expect(await rig.until {
            $0.root.search.setText("")
            $0.root.search.setText("lista")
            return $0.searchTexts == ["lista", "Lista Nueva"]
        })
    }

    /// Cerrarla en Ajustes olvida lo mismo y en el acto, aunque el Mac siga con la suya abierta. Y no vuelve
    /// sola en la siguiente vuelta de la sincronización.
    @Test func signingOutInSettingsForgetsEverythingAtOnce() async throws {
        let rig = try Rig()
        defer { rig.stop() }
        rig.round()
        #expect(await rig.showsEverythingOf("Vieja"))
        #expect(await rig.until { $0.saved(Rig.accountKey).contains("Vieja") })

        rig.sessionHere.signOut()
        #expect(await rig.until { $0.sidebar == SidebarContents() && $0.texts.isEmpty && (try? $0.store.library.accountID()) == .some(nil) })
        #expect(rig.saved(Rig.accountKey) == "nada" && rig.saved(Rig.pinsKey) == "nada" && rig.store.state.value(for: .apiContext) == nil)
        let asked = rig.music.requestCount
        rig.round()
        // La vuelta ha preguntado, y sin sesión no hay respuesta que traiga nada de vuelta.
        #expect(await eventually { rig.music.requestCount > asked })
        await drain()
        #expect(rig.sidebar == SidebarContents() && rig.texts.isEmpty)
        #expect(UserDefaults(suiteName: rig.preferences)!.bool(forKey: AccountSession.key), "se recuerda al volver a abrir la app")
        // Se cerró aquí, y no en el Mac: la página abierta lleva a los ajustes de Presto.
        #expect(await rig.until { $0.page.state.errorFix == .prestoSettings })
    }

    /// Ajustes se puede usar sin la ventana principal. Cerrada, no escucha a nadie; y al reabrirla sigue con
    /// el modelo de antes: el nombre, los fijados, las playlists, el historial y la página.
    @Test(arguments: [false, true]) func signingOutWithTheWindowClosedIsNoticedWhenItReopens(isAnotherAccount: Bool) async throws {
        let rig = try Rig()
        defer { rig.stop() }
        rig.round()
        #expect(await rig.showsEverythingOf("Vieja"))
        rig.root.open(.playlist(id: "p.Vieja", library: true))
        rig.root.search.setText("lista")

        rig.closeWindow()
        #expect(await rig.until { !$0.root.isFollowingSidebar })
        if isAnotherAccount {
            rig.signIn(owner: "Nueva", token: "dos", station: "ra.u-dos")
            rig.round()
            // La cuenta nueva se apunta antes de soltar lo que hubiera en pantalla: hay que esperar a las dos cosas.
            #expect(await rig.until { (try? $0.store.library.accountID()) == .some(AccountIdentity.digest("ra.u-dos")) && $0.source.pageGeneration == 1 })
        } else {
            rig.sessionHere.signOut()
            #expect(await rig.until { (try? $0.store.library.accountID()) == .some(nil) && $0.source.pageGeneration == 1 })
        }

        rig.openWindow()
        // En el acto, antes de pintar nada.
        #expect(!rig.shows("Vieja") && rig.root.navigation.current.route != .playlist(id: "p.Vieja", library: true) && !rig.root.navigation.canGoBack)
        #expect(rig.searchTexts.isEmpty)
        if isAnotherAccount {
            rig.root.select(.section(.madeForYou))
            #expect(await rig.showsEverythingOf("Nueva"))
        } else {
            #expect(await rig.until { $0.root.isFollowingSidebar })
            await drain()
            #expect(rig.sidebar == SidebarContents() && rig.texts.isEmpty)
        }
    }

    /// Cerrar y abrir la ventana con la misma cuenta la deja como estaba.
    @Test func reopeningTheWindowKeepsThePage() async throws {
        let rig = try Rig()
        defer { rig.stop() }
        rig.round()
        #expect(await rig.showsEverythingOf("Vieja"))
        rig.root.open(.playlist(id: "p.Vieja", library: true))
        rig.closeWindow()
        #expect(await rig.until { !$0.root.isFollowingSidebar })
        rig.openWindow()
        #expect(rig.root.navigation.current.route == .playlist(id: "p.Vieja", library: true) && rig.root.navigation.canGoBack)
        #expect(rig.sidebar.account?.name == "Vieja")
    }

    @Test func signingInInSettingsBringsEverythingBack() async throws {
        let rig = try Rig()
        defer { rig.stop() }
        rig.round()
        #expect(await rig.showsEverythingOf("Vieja"))
        rig.sessionHere.signOut()
        #expect(await rig.until { $0.sidebar == SidebarContents() && $0.texts.isEmpty })

        rig.sessionHere.signIn()
        #expect(await rig.showsEverythingOf("Vieja"))
    }

    /// Con la app a medio usar: de lo que había abierto no queda nada, ni sonando ni en pantalla, y al volver
    /// a entrar se puede usar como antes.
    @Test(arguments: OpenPanel.allCases) func signingOutInSettingsClosesWhateverIsOpen(panel: OpenPanel) async throws {
        let rig = try Rig(), wipes = Shared(0), video = FakeVideo(), store = rig.store
        defer { rig.stop() }
        rig.source.forgetArtwork = { wipes.withLock { $0 += 1 } }
        let videos = VideoCoordinator(
            player: rig.player, access: rig.access, state: store.state,
            session: { [userTokens = rig.userTokens] in
                VideoSession(developerToken: "app", userToken: try await userTokens.userToken(developerToken: "app", forceRefresh: $0), storefront: "es")
            },
            makeEngine: { video }
        )
        rig.source.videos = videos
        let settings = SettingsModel(source: rig.source, animatedArtwork: .fixed(true), libraryEditing: .fixed(true), session: rig.sessionHere)
        rig.round()
        #expect(await rig.showsEverythingOf("Vieja"))

        let root = rig.root, bar = rig.player.bar
        videos.open(VideoItem(id: "42", title: "Vídeo"))
        #expect(await rig.until { _ in !video.loads.isEmpty })
        let songs = (1...3).map { TrackRow(id: "\($0)", title: "Canción \($0)", artist: "Alguien", durationMs: 180_000) }
        let page = PageContent.tracks(title: "Lista", songs)
        rig.player.play(songs[0], in: page, routeName: "test")
        #expect(await rig.until { _ in rig.player.engineStatus == .playing })
        root.open(.album(id: "1", library: false))
        root.open(.artist(id: "2", library: false))
        panel.open(in: root)
        let mini = MiniPlayerModel(player: bar, isLyricsShownElsewhere: { false })
        mini.toggle(.queue)
        root.editing.ask(.newPlaylist(.track(songs[0], route: .librarySongs)))
        root.editing.draft = "A medias"
        #expect(videos.isOpen && bar.summary.hasContent && root.navigation.canGoBack && root.editing.prompt != nil && panel.isOpen(in: root) && mini.panel != nil)

        settings.confirmSignOut()
        #expect(settings.account == .signedOut, "se nota en el acto")
        #expect(await rig.until { $0.sidebar == SidebarContents() && $0.texts.isEmpty && !bar.summary.hasContent && !videos.isOpen })
        #expect(await rig.until { !$0.root.navigation.canGoBack && $0.root.editing.prompt == nil && $0.root.editing.draft.isEmpty })
        #expect(bar.queue.upcoming.isEmpty && bar.queue.history.isEmpty && bar.nowPlaying == nil && video.log.last == "close")
        #expect(!root.isQueueVisible && !root.isLyricsVisible && !root.isLyricsFullScreen)
        #expect(!root.canToggleQueue && !root.canToggleLyrics && !root.canToggleLyricsFullScreen)
        #expect(await rig.until { _ in mini.panel == nil }, "el minirreproductor también")
        #expect(await rig.until { _ in wipes.withLock { $0 } == 1 })

        settings.signIn()
        rig.root.select(section: .madeForYou)
        #expect(await rig.showsEverythingOf("Vieja"))
        #expect(!bar.summary.hasContent && !videos.isOpen, "lo de antes no vuelve solo")
        rig.player.play(songs[1], in: page, routeName: "test")
        #expect(await rig.until { _ in rig.player.engineStatus == .playing && bar.nowPlaying?.title == "Canción 2" })
        #expect(root.canToggleQueue && root.canToggleLyrics)
        #expect(wipes.withLock { $0 } == 1)
    }

    /// Un cambio que no toca la música tampoco cierra la cola: solo se vuelve a pedir la página.
    @Test func theQueueStaysOpenWhileTheMusicGoesOn() async throws {
        let rig = try Rig()
        defer { rig.stop() }
        rig.round()
        #expect(await rig.showsEverythingOf("Vieja"))
        rig.player.play(TrackRow(id: "1", title: "Canción", artist: "Alguien", durationMs: 180_000), in: nil, routeName: "test")
        rig.root.toggleQueue()
        rig.root.open(.album(id: "1", library: false))
        await rig.service.didForgetAccount?(.unknown(isNewToken: true))
        #expect(await rig.until { !$0.root.navigation.canGoBack })
        #expect(rig.root.isQueueVisible && rig.player.bar.summary.hasContent)
    }

    /// La sesión se cerró con la app cerrada: se nota con la primera petición.
    @Test func openingTheAppAfterSigningOutForgetsEverything() async throws {
        let before = try Rig()
        before.round()
        #expect(await before.showsEverythingOf("Vieja"))
        #expect(await before.until { $0.saved(Rig.accountKey).contains("Vieja") })
        before.stop()

        let rig = try Rig(store: before.store)
        defer { rig.stop() }
        rig.signOut()
        rig.round()
        #expect(await rig.until { $0.sidebar == SidebarContents() && $0.texts.isEmpty && $0.saved(Rig.accountKey) == "nada" })
    }

    /// Al volver la sesión se pide todo en esa misma vuelta, también la página que se había quedado con el error.
    @Test func signingInAgainAsksForEverythingAtOnce() async throws {
        let rig = try Rig()
        defer { rig.stop() }
        rig.round()
        #expect(await rig.showsEverythingOf("Vieja"))
        rig.signOut()
        rig.round()
        #expect(await rig.until { $0.texts.isEmpty && $0.page.state.errorMessage != nil })

        rig.signIn(owner: "Nueva", token: "dos", station: "ra.u-dos")
        rig.round()
        #expect(await rig.showsEverythingOf("Nueva"))
        #expect(!rig.shows("Vieja"))
    }

    /// Que el sistema no dé un token no quiere decir que no haya sesión: no se borra nada ni se espera.
    @Test func aSystemFailureIsNotASignOut() async throws {
        let rig = try Rig()
        defer { rig.stop() }
        rig.round()
        #expect(await rig.showsEverythingOf("Vieja"))
        rig.session.isBroken.withLock { $0 = true }
        let rounds = Shared(0), onRound = rig.service.onRound
        rig.service.onRound = {
            onRound?()
            rounds.withLock { $0 += 1 }
        }
        rig.source.refreshSidebar()
        rig.round()
        // Una petición que necesita el token, para que el fallo ocurra seguro.
        await #expect(throws: (any Error).self) { try await rig.access.ready().client.fetch(.userStorefront) }
        #expect(await eventually { rounds.withLock { $0 } > 0 })
        await drain()
        #expect(rig.session.refusals.withLock { $0 } > 0)
        #expect(await rig.showsEverythingOf("Vieja"))
        #expect(try rig.store.library.accountID() != nil)
    }

    /// El perfil no llegó a pedirse porque no había token: en cuanto lo hay, se pide.
    @Test func havingNoTokenIsNotAnAnswer() async throws {
        let rig = try Rig()
        defer { rig.stop() }
        rig.session.isBroken.withLock { $0 = true }
        rig.source.refreshSidebar()
        #expect(await eventually { rig.session.refusals.withLock { $0 } >= 3 })
        rig.session.isBroken.withLock { $0 = false }
        // Más de una vez: la petición fallida puede estar acabando.
        #expect(await rig.until {
            $0.source.refreshSidebar()
            return $0.sidebar.account?.name == "Vieja"
        })
    }

    /// El sistema da otro token con la app abierta: se comprueba la cuenta sin esperar a la vuelta siguiente.
    @Test func anotherTokenChecksTheAccountAtOnce() async throws {
        let rig = try Rig()
        defer { rig.stop() }
        rig.round()
        #expect(await rig.showsEverythingOf("Vieja"))
        rig.signIn(owner: "Nueva", token: "dos", station: "ra.u-dos")
        // Una petición cualquiera, como la de abrir una página.
        _ = try await rig.access.ready().client.fetch(.userStorefront)
        #expect(await rig.showsEverythingOf("Nueva"))
        #expect(!rig.shows("Vieja"))
    }

    /// Perfil y fijados de la cuenta anterior que llegan después del cambio.
    @Test func lateAnswersOfThePreviousAccountAreDropped() async throws {
        let rig = try Rig()
        defer { rig.stop() }
        try await rig.service.verifyAccount()
        let paths = ["/v1/me/social/profile", "/v1/me/library/pins"], old = Gate()
        rig.gates.withLock { $0 = [paths[0]: old, paths[1]: old] }
        rig.source.refreshSidebar()
        #expect(await eventually { paths.allSatisfy { rig.server.count(path: $0) == 1 } })
        rig.signIn(owner: "Nueva", token: "dos", station: "ra.u-dos")
        rig.tokens.note("dos")
        try await rig.service.verifyAccount()
        // Las de la cuenta anterior llegan ahora.
        old.open()
        #expect(await eventually { paths.allSatisfy { rig.server.hasSettled($0) } })
        await drain()
        #expect(rig.saved(Rig.accountKey) == "nada" && rig.saved(Rig.pinsKey) == "nada")
        // Con el Mac cargado, la barra tarda más en enterarse. Lo que se hubiera colado no se iría esperando.
        #expect(await rig.until { $0.sidebar.account == .unnamed && $0.sidebar.pins.isEmpty })
    }

    /// La página de Fijados comparte respuesta guardada con la barra, y se estaba pidiendo al cambiar de cuenta
    /// con la tienda tardando en contestar.
    @Test func theLatePinsPageOfThePreviousAccountIsNotSaved() async throws {
        let rig = try Rig()
        defer { rig.stop() }
        try await rig.service.verifyAccount()
        _ = try await rig.access.ready()
        let old = Gate(), storefront = Gate(), asked = rig.server.count(path: "/v1/me/storefront")
        rig.gates.withLock { $0 = ["/v1/me/library/pins": old, "/v1/me/storefront": storefront] }
        rig.source.prefetch(.pins)
        #expect(await eventually { rig.server.count(path: "/v1/me/library/pins") == 1 })
        rig.signIn(owner: "Nueva", token: "dos", station: "ra.u-dos")
        rig.tokens.note("dos")
        let service = rig.service
        let change = Task { try await service.verifyAccount() }
        // Lo de antes ya se ha soltado, y la tienda aún no ha contestado: ahora llega la respuesta vieja.
        #expect(await eventually { rig.server.count(path: "/v1/me/storefront") == asked + 1 })
        old.open()
        #expect(await eventually { rig.server.hasSettled("/v1/me/library/pins") })
        await drain()
        #expect(!rig.saved(Rig.pinsKey).contains("Vieja"))
        #expect(rig.source.cachedState(for: .pins)?.content == nil)
        rig.gates.withLock { $0 = [:] }
        storefront.open()
        try await change.value
        rig.source.refreshSidebar()
        #expect(await rig.until { $0.sidebar.pins.map(\.title) == ["Fijado Nueva"] })
    }

    /// Aunque nadie cancele la carga, lo que se pidió antes de olvidar la cuenta no llega al disco.
    @Test func aLoadStartedBeforeForgettingIsNotSaved() async throws {
        let rig = try Rig(route: .home)
        defer { rig.stop() }
        let ready = try await rig.access.ready(), cache = rig.store.responses
        let held = Gate()
        rig.gates.withLock { $0 = ["/v1/me/library/pins": held] }
        async let old = RecipeRunner.load(Recipes.pins, client: ready.client, context: ready.context, cache: cache)
        #expect(await eventually { rig.server.count(path: "/v1/me/library/pins") == 1 })
        try await cache.removeAll(withPrefix: "/v1/me/")
        rig.gates.withLock { $0 = [:] }
        held.open()
        #expect(try await old?.count == 1)
        await drain()
        #expect(rig.saved(Rig.pinsKey) == "nada")

        _ = try await RecipeRunner.load(Recipes.pins, client: ready.client, context: ready.context, cache: cache)
        #expect(await rig.until { $0.saved(Rig.pinsKey) != "nada" })
    }

    /// La sesión vuelve mientras aún se está borrando: primero se acaba de borrar y luego se comprueba la
    /// cuenta. Al revés, la biblioteca se quedaría sin dueño.
    @Test func signingInWhileForgettingWaits() async throws {
        let rig = try Rig()
        defer { rig.stop() }
        try await rig.service.verifyAccount()
        let forget = rig.service.willForgetAccount, didForget = rig.service.didForgetAccount
        let hasForgotten = Shared(false), isFinished = Shared(false), held = Gate()
        rig.service.willForgetAccount = { change in
            await forget?(change)
            hasForgotten.withLock { $0 = true }
            if change == .closed { await held.wait() }
        }
        rig.service.didForgetAccount = { change in
            await didForget?(change)
            if change == .closed { isFinished.withLock { $0 = true } }
        }
        rig.tokens.noteClosed()
        #expect(await rig.until { _ in hasForgotten.withLock { $0 } })
        rig.tokens.note("uno")
        let service = rig.service
        let back = Task { try await service.verifyAccount() }
        // Ha podido adelantarse al borrado, que sigue a medias.
        await drain()
        held.open()
        try await back.value
        #expect(await eventually { isFinished.withLock { $0 } })
        #expect(try rig.store.library.accountID() != nil)
    }

    /// Antes de terminar la primera sincronización, las playlists salen de la API.
    @Test func theLatePlaylistsOfThePreviousAccountAreNotShown() async throws {
        let rig = try Rig(route: .home)
        defer { rig.stop() }
        let old = Gate()
        rig.gates.withLock { $0 = [Rig.childrenPath: old] }
        let shown = Shared<[String]>([])
        let stream = rig.source.sidebarPlaylists()
        let listening = Task { for await playlists in stream { shown.withLock { $0 += playlists.map(\.name) } } }
        defer { listening.cancel() }
        try await rig.service.verifyAccount()
        #expect(await eventually { rig.server.count(path: Rig.childrenPath) >= 1 })
        rig.signIn(owner: "Nueva", token: "dos", station: "ra.u-dos")
        rig.gates.withLock { $0 = [:] }
        rig.tokens.note("dos")
        try await rig.service.verifyAccount()
        #expect(await eventually { shown.withLock { $0.contains("Lista Nueva") } })
        // La de la cuenta anterior llega ahora, con la nueva ya en pantalla.
        old.open()
        #expect(await eventually { rig.server.hasSettled(Rig.childrenPath) })
        await drain()
        #expect(!shown.withLock { $0.contains("Lista Vieja") })
        #expect(rig.source.cachedSidebar().playlists.map(\.name) == ["Lista Nueva"])
    }

    /// Sin emisora personal no se sabe si es otra cuenta: lo que lleva nombre se vuelve a pedir.
    @Test(arguments: [true, false]) func anAccountWithoutStationDoesNotInheritTheName(isOpen: Bool) async throws {
        let before = try Rig()
        before.round()
        #expect(await before.showsEverythingOf("Vieja"))
        #expect(await before.until { $0.saved(Rig.accountKey).contains("Vieja") && $0.saved(Rig.pinsKey).contains("Vieja") })
        if !isOpen { before.stop() }
        let rig = isOpen ? before : try Rig(store: before.store)
        defer { rig.stop() }
        rig.signIn(owner: "Nueva", token: "dos", station: nil)
        rig.tokens.note("dos")
        rig.round()
        #expect(await rig.until { $0.sidebar.account?.name == "Nueva" && $0.sidebar.pins.map(\.title) == ["Fijado Nueva"] })
        #expect(await rig.until { $0.page.state.content?.cardTitles == ["Lista Nueva"] })
    }
}

@Suite struct UserTokenWatchTests {
    @Test func tellsEachChangeOnce() {
        let watch = UserTokenWatch(), seen = Shared<[UserTokenWatch.Change]>([])
        watch.onChange { change in seen.withLock { $0.append(change) } }
        for token in ["a", "a", "b"] { watch.note(token) }
        #expect(seen.withLock { $0 } == [.another] && watch.changes == 2)
        watch.noteClosed()
        watch.noteClosed()
        // El mismo token de antes: vuelve a haber sesión y hay que comprobar de quién es.
        watch.note("b")
        #expect(seen.withLock { $0 } == [.another, .closed, .another] && watch.changes == 4)
    }
}
