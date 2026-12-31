import AppKit
import MusicAPI
import PrestoUI
import Store
import Testing

@testable import AppCore
@testable import Engine
@testable import EngineTestSupport
@testable import VideoEngine

/// Motor de vídeo de mentira: apunta lo que se le pide y cuenta lo que la prueba le diga.
@MainActor
final class FakeVideo: VideoPlaying {
    let view = NSView()
    var onChange: ((VideoStatus) -> Void)?
    private(set) var log: [String] = []

    func load(id: String, session: VideoSession, volume: Double) { log.append("load \(id) \(session.storefront) \(session.userToken) \(volume)") }
    func play() { log.append("play") }
    func pause() { log.append("pause") }
    func seek(to seconds: Double) { log.append("seek \(seconds)") }
    func setVolume(_ volume: Double) { log.append("volume \(volume)") }
    func close() { log.append("close") }
    func say(_ phase: VideoStatus.Phase, at position: Double = 0) { onChange?(VideoStatus(phase: phase, position: position, duration: 200)) }
    var loads: [String] { log.filter { $0.hasPrefix("load") } }
}

/// Con el motor de verdad y su vista web, y un MusicKit de mentira en la página. Sin red ni cuenta.
@MainActor
@Suite("Abrir vídeos con el motor de verdad", .serialized)
struct VideoCoordinatorEngineTests {
    /// Solo acepta el token «nuevo».
    private nonisolated static let library = """
    <script>
    const listeners = {}, music = {
      playbackState: 0, currentPlaybackTime: 0, currentPlaybackDuration: 200, volume: 1,
      addEventListener(name, f) { listeners[name] = f },
      async me() {},
      async setQueue() { if (this.musicUserToken !== 'nuevo') throw {reason: 'AUTHORIZATION_ERROR'} },
      async play() { this.playbackState = 2; listeners.playbackStateDidChange() }
    };
    window.MusicKit = {async configure() { return music }};
    </script>
    """
    private nonisolated static let missingLibrary = #"<script src="presto-sin-red://musickit.js" async onerror="presto.fail('SCRIPT')"></script>"#

    @MainActor private final class Rig {
        let videos: VideoCoordinator

        init(tag: @escaping @Sendable () -> String, session: @escaping VideoCoordinator.SessionProvider) {
            let store = LocalStore.inMemory(), backend = FakeBackend(), made = Shared<[VideoEngine]>([])
            videos = VideoCoordinator(
                player: PlayerCoordinator { PlayerEngine(backend: backend) }, access: makeAccess(StubServer { _, _ in .init() }, store: store), session: session,
                makeEngine: {
                    let engine = VideoEngine(page: VideoPage(fakeTag: tag))
                    made.withLock { $0.append(engine) }
                    return engine
                }
            )
            self.made = made
        }

        private let made: Shared<[VideoEngine]>
        var engine: VideoEngine? { made.withLock { $0.last } }
        var count: Int { made.withLock { $0.count } }
    }

    private func wait(_ what: Comment, until condition: () -> Bool) async {
        let limit = ContinuousClock.now + .seconds(12)
        while !condition(), ContinuousClock.now < limit { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(condition(), what)
    }

    @Test("El token caduca con la ventana abierta: se pide otro y el vídeo suena, con el mismo motor")
    func expiredToken() async {
        let rig = Rig(tag: { Self.library }) { VideoSession(developerToken: "app", userToken: $0 ? "nuevo" : "viejo", storefront: "es") }
        rig.videos.open(VideoItem(id: "42", title: "Vídeo"))
        await wait("suena") { rig.videos.video.phase == .playing }
        #expect(rig.count == 1)
        rig.videos.video.actions.close()
    }

    /// Lo que tarda la cuenta en contestar lo decide la prueba.
    @Test("Si la biblioteca falla mientras se pide la sesión, se dice que no hay conexión; y «Reintentar» funciona cuando vuelve")
    func failsWhileAskingForTheSession() async {
        let isUp = Shared(false), (answers, answer) = AsyncStream<Void>.makeStream()
        let rig = Rig(tag: { isUp.withLock { $0 } ? Self.library : Self.missingLibrary }) { _ in
            for await _ in answers { break }
            return VideoSession(developerToken: "app", userToken: "nuevo", storefront: "es")
        }
        rig.videos.open(VideoItem(id: "42", title: "Vídeo"))
        await wait("la biblioteca falla antes de que haya sesión") { rig.engine?.status.phase == .failed(.network) }
        #expect(rig.videos.video.phase == .loading)
        answer.yield()
        let message = Strings.text("error.offline")
        await wait("lo dice sin agotar la espera") { rig.videos.video.phase == .failed(message: message) }

        isUp.withLock { $0 = true }
        rig.videos.video.actions.retry()
        answer.yield()
        await wait("suena") { rig.videos.video.phase == .playing }
        #expect(rig.count == 1)
        rig.videos.video.actions.close()
    }
}

@MainActor
@Suite("Abrir vídeos y repartir el sonido con la música")
struct VideoCoordinatorTests {
    private final class Box {
        var engines: [FakeVideo] = []
        var refreshes: [Bool] = []
        var sessionError: (any Error)?
        /// Con valor, los permisos no llegan hasta que avisa.
        var sessionGate: AsyncStream<Void>?
    }

    private let box = Box()
    private let clock = ManualClock()
    private let store = LocalStore.inMemory()
    private let server: StubServer
    private let player: PlayerCoordinator
    private let videos: VideoCoordinator
    private let song = TrackRow(id: "77", title: "Canción", artist: "Alguien", durationMs: 180_000)

    init() {
        server = StubServer { url, _ in
            switch url.path {
            case "/v1/me/storefront": .json(["data": [["id": "es", "type": "storefronts", "attributes": ["defaultLanguageTag": "es-ES", "supportedLanguageTags": ["es-ES"]]]]])
            case "/v1/me/library/music-videos/i.1/catalog": .json(["data": [["id": "100", "type": "music-videos", "attributes": ["name": "Vídeo"]]]])
            case "/v1/me/library/music-videos/i.404/catalog": .init(status: 404)
            case "/v1/catalog/es/music-videos" where url.query()?.contains("200") == true: .json(["data": [["id": "201", "type": "music-videos", "attributes": ["name": "Vídeo"]]]])
            default: .init()
            }
        }
        let box = box
        player = PlayerCoordinatorTests.makeCoordinator(backend: FakeBackend(clock: clock), store: store, box: .init(), clock: clock)
        videos = VideoCoordinator(
            player: player, access: makeAccess(server, store: store), state: store.state,
            session: { forced in
                box.refreshes.append(forced)
                if let gate = box.sessionGate { for await _ in gate { break } }
                if let error = box.sessionError { throw error }
                return VideoSession(developerToken: "app", userToken: forced ? "nuevo" : "user", storefront: "es")
            },
            makeEngine: {
                box.engines.append(FakeVideo())
                return box.engines.last!
            }
        )
    }

    private var model: VideoPlayerModel { videos.video }

    private func wait(_ what: Comment, until condition: () -> Bool) async {
        await clock.wait(until: condition)
        #expect(condition(), what)
    }

    private func open(_ item: VideoItem = VideoItem(id: "42", title: "Vídeo")) async throws -> FakeVideo {
        videos.open(item)
        let engine = try #require(box.engines.last)
        let before = engine.loads.count
        await wait("se carga") { engine.loads.count > before }
        return engine
    }

    private func isFailed(_ key: String) -> Bool { model.phase == .failed(message: Strings.text(key)) }

    @Test("El motor nace con el primer vídeo y se suelta al cerrar la ventana")
    func lifetime() async throws {
        #expect(!videos.isOpen && box.engines.isEmpty)
        let engine = try await open()
        #expect(videos.isOpen && model.surface === engine.view && model.phase == .loading)
        #expect(engine.loads == ["load 42 es user 1.0"])
        engine.say(.playing, at: 3)
        #expect(model.phase == .playing && model.position >= 3)

        // Otro vídeo usa el mismo motor.
        _ = try await open(VideoItem(id: "43", title: "Otro"))
        #expect(box.engines.count == 1 && engine.loads.count == 2)

        model.actions.close()
        #expect(!videos.isOpen && engine.log.last == "close" && model.surface == nil && model.item == nil)
        _ = try await open()
        #expect(box.engines.count == 2)
    }

    @Test("Cerrar mientras se carga no deja nada detrás")
    func closingWhileLoading() async throws {
        let (gate, answer) = AsyncStream<Void>.makeStream()
        box.sessionGate = gate
        videos.open(VideoItem(id: "42", title: "Vídeo"))
        let engine = try #require(box.engines.first)
        await wait("se han pedido los permisos") { !box.refreshes.isEmpty }
        model.actions.close()
        answer.yield()
        await clock.advance(milliseconds: 200)
        #expect(engine.loads.isEmpty && !videos.isOpen)
    }

    @Test("Abrir un vídeo calla la música, y no la reanuda al cerrar")
    func silencesMusic() async throws {
        player.play(song, in: nil, routeName: "test")
        await wait("suena la canción") { player.engineStatus == .playing }
        _ = try await open()
        #expect(player.bar.nowPlaying?.isPlaying == false)
        await wait("el motor de música se para") { player.engineStatus == .paused }
        model.actions.close()
        #expect(player.bar.nowPlaying?.isPlaying == false)
    }

    @Test("Si la música vuelve a sonar, el vídeo se pausa; y al darle al vídeo, calla la música")
    func takesTurns() async throws {
        player.play(song, in: nil, routeName: "test")
        let engine = try await open()
        engine.say(.playing, at: 10)
        player.bar.actions.togglePlayPause?()
        await wait("el vídeo se pausa") { model.phase == .paused }
        #expect(engine.log.last == "pause")
        #expect(player.bar.nowPlaying?.isPlaying == true)

        model.togglePlayPause()
        #expect(engine.log.last == "play")
        #expect(player.bar.nowPlaying?.isPlaying == false)
        await clock.advance(milliseconds: 100)
        #expect(model.phase == .playing)
    }

    /// Una página con la música y los vídeos conectados.
    private func pages(_ music: FakeAppleMusic) -> LivePageSource {
        let access = makeAccess(music.server, store: store)
        let source = LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
        source.player = player
        source.videos = videos
        return source
    }

    /// Las canciones del álbum han llegado, y quien las esperase ya ha podido ponerlas.
    private func albumArrives(_ source: LivePageSource, _ album: Route) async {
        for await state in source.states(for: album) where state.content != nil && !state.isRefreshing { break }
        for _ in 0..<50 { await Task.yield() }
    }

    @Test("Una tarjeta que se estaba cargando no interrumpe el vídeo al que se da a reproducir")
    func pendingCardDoesNotInterrupt() async throws {
        let music = FakeAppleMusic(), source = pages(music), album = Route.album(id: "l.1", library: true)
        let engine = try await open()
        engine.say(.playing, at: 10)
        source.play(MediaCard(id: "c", title: "Lenta", route: album))
        // Lo pausa la tarjeta; se vuelve a dar al vídeo antes de que lleguen sus canciones.
        if model.phase == .playing { model.togglePlayPause() }
        model.togglePlayPause()
        #expect(model.phase == .playing && player.bar.nowPlaying == nil)
        await albumArrives(source, album)
        #expect(model.phase == .playing && engine.log.last == "play" && player.bar.nowPlaying == nil)
    }

    @Test("Ni suena si lo que se pulsa después es un vídeo", arguments: [true, false])
    func openingAVideoCancelsThePendingCard(isCard: Bool) async {
        let music = FakeAppleMusic(), source = pages(music), album = Route.album(id: "l.1", library: true)
        source.play(MediaCard(id: "c", title: "Lenta", route: album))
        if isCard {
            source.play(MediaCard(id: "v", title: "", playable: .video(VideoItem(id: "43", title: "Vídeo"))))
        } else {
            source.play(TrackRow(id: "43", title: "Vídeo", artist: "", isVideo: true), in: .librarySongs)
        }
        await albumArrives(source, album)
        #expect(player.bar.nowPlaying == nil && model.phase == .loading && model.item?.id == "43")
    }

    @Test("Al cerrar la sesión o cambiar de cuenta no queda nada de la anterior: ni música, ni cola, ni vídeo", arguments: [LibraryService.AccountChange.closed, .another])
    func forgettingTheAccount(change: LibraryService.AccountChange) async throws {
        let access = makeAccess(server, store: store), library = makeLibrary(store, access: access)
        let source = LivePageSource(access: access, cache: store.responses, library: library)
        source.player = player
        source.videos = videos
        for id in ["77", "78"] { player.play(TrackRow(id: id, title: "Canción", artist: "Alguien", durationMs: 180_000), in: nil, routeName: "test") }
        player.enqueue(song, in: nil, next: true)
        await wait("suena la canción") { player.engineStatus == .playing }
        player.bar.actions.next?()
        #expect(!player.bar.queue.history.isEmpty)
        let engine = try await open()
        engine.say(.playing, at: 10)
        #expect(videos.isOpen)
        await library.didForgetAccount?(change)
        #expect(!videos.isOpen && engine.log.last == "close" && model.item == nil)
        #expect(player.engineStatus == .stopped && player.bar.nowPlaying == nil)
        #expect(player.bar.queue.upcoming.isEmpty && player.bar.queue.history.isEmpty && player.bar.queue.sourceTitle == nil)
    }

    @Test("Ni empieza a sonar después la tarjeta que se estaba cargando")
    func forgettingTheAccountDropsThePendingCard() async {
        let music = FakeAppleMusic(), access = makeAccess(music.server, store: store), library = makeLibrary(store, access: access)
        let source = LivePageSource(access: access, cache: store.responses, library: library), album = Route.album(id: "l.1", library: true)
        source.player = player
        source.play(MediaCard(id: "c", title: "Lenta", route: album))
        await library.didForgetAccount?(.closed)
        #expect(player.bar.nowPlaying == nil)
        await albumArrives(source, album)
        #expect(player.bar.nowPlaying == nil)
    }

    /// Al arrancar es lo normal en una cuenta sin emisora; con la app abierta, puede ser solo un token renovado:
    /// el que se pide al caducar el del propio vídeo.
    @Test("Si no se sabe si la cuenta es otra, no se corta nada", arguments: [true, false])
    func unknownAccount(isNewToken: Bool) async throws {
        let access = makeAccess(server, store: store), library = makeLibrary(store, access: access)
        let source = LivePageSource(access: access, cache: store.responses, library: library)
        source.player = player
        source.videos = videos
        player.play(song, in: nil, routeName: "test")
        _ = try await open()
        await library.didForgetAccount?(.unknown(isNewToken: isNewToken))
        #expect(videos.isOpen && player.bar.nowPlaying != nil)
    }

    @Test("Pausar un vídeo que aún se carga lo deja parado cuando empieza")
    func pausedWhileLoading() async throws {
        let engine = try await open()
        model.togglePlayPause()
        engine.say(.loading)
        #expect(model.phase == .paused)
        engine.say(.playing)
        #expect(model.phase == .paused && engine.log.last == "pause")
    }

    @Test("Un vídeo pausado desde fuera no arranca al poner música ni al abrirlo en Música", arguments: [true, false])
    func pausedFromOutside(opensInMusic: Bool) async throws {
        let engine = try await open()
        engine.say(.playing, at: 10)
        // Tecla multimedia o auriculares: Presto no lo ha pedido.
        engine.say(.paused, at: 11)
        #expect(model.phase == .paused)
        if opensInMusic {
            #expect(model.actions.openInMusic() != nil)
        } else {
            player.play(song, in: nil, routeName: "test")
            await wait("se le dice que pare") { engine.log.last == "pause" }
            #expect(player.bar.nowPlaying?.isPlaying == true, "la música recién pedida sigue")
        }
        await clock.advance(milliseconds: 100)
        #expect(!engine.log.contains("play"))
        #expect(model.phase == .paused)
    }

    @Test("Pausado con el botón, reanudarlo desde fuera vale y calla la música")
    func resumedFromOutside() async throws {
        let engine = try await open()
        engine.say(.playing, at: 10)
        model.togglePlayPause()
        // Un aviso de antes de la pausa que llega tarde no la deshace.
        engine.say(.playing, at: 10)
        #expect(model.phase == .paused && engine.log.last == "pause")
        engine.say(.paused, at: 10)
        // Pausar otra vez algo que ya está parado no cambia nada.
        model.pause()
        player.play(song, in: nil, routeName: "test")
        #expect(player.bar.nowPlaying?.isPlaying == true)
        let pauses = engine.log.count { $0 == "pause" }
        engine.say(.playing, at: 10)
        #expect(model.phase == .playing)
        #expect(engine.log.count { $0 == "pause" } == pauses, "no se vuelve a pausar")
        #expect(player.bar.nowPlaying?.isPlaying == false)
        // Y desde ahí el botón lo pausa, también con un aviso atrasado: la pausa de antes ya no cuenta.
        model.togglePlayPause()
        engine.say(.playing, at: 11)
        #expect(model.phase == .paused && engine.log.last == "pause")
    }

    @Test("Un vídeo en pausa que se recarga solo tras un fallo sigue en pausa y no calla la música", arguments: [VideoError.unauthorized, .needsEquivalent])
    func reloadedWhilePaused(error: VideoError) async throws {
        let engine = try await open(VideoItem(id: "200", title: "Vídeo"))
        engine.say(.playing, at: 10)
        model.togglePlayPause()
        engine.say(.paused, at: 10)
        player.play(song, in: nil, routeName: "test")
        engine.say(.failed(error))
        await wait("se recarga") { engine.loads.count == 2 }
        engine.say(.loading)
        engine.say(.playing)
        #expect(model.phase == .paused && engine.log.last == "pause")
        #expect(player.bar.nowPlaying?.isPlaying == true)
    }

    @Test("Volver a verlo desde fuera cuando ya había acabado")
    func replayedFromOutside() async throws {
        let engine = try await open()
        engine.say(.playing, at: 199)
        engine.say(.ended, at: 200)
        #expect(model.phase == .ended)
        engine.say(.playing, at: 0)
        #expect(model.phase == .playing && engine.log.last != "pause")
    }

    @Test("El número de catálogo: el que ya se sabe, el de las playlists o el que diga Apple", arguments: [
        (VideoItem(id: "i.9", catalogID: "5", title: ""), "5"), (VideoItem(id: "a.6", title: ""), "6"), (VideoItem(id: "7", title: ""), "7"), (VideoItem(id: "i.1", title: ""), "100"),
    ])
    func resolvesTheCatalogID(item: VideoItem, id: String) async throws {
        let engine = try await open(item)
        #expect(engine.loads == ["load \(id) es user 1.0"])
        #expect(server.received.contains { $0.path.contains("music-videos") } == (item.id == "i.1"))
    }

    @Test("Un vídeo que ya no está en el catálogo lo dice")
    func notInTheCatalog() async {
        videos.open(VideoItem(id: "i.404", title: "Vídeo"))
        await wait("lo dice") { isFailed("error.notFound") }
        #expect(box.engines.first?.loads.isEmpty == true)
    }

    @Test("Si en esta tienda tiene otro número, se prueba con él una vez")
    func equivalent() async throws {
        let engine = try await open(VideoItem(id: "200", title: "Vídeo"))
        engine.say(.failed(.needsEquivalent))
        await wait("prueba el otro") { engine.loads.count == 2 }
        #expect(engine.loads.last == "load 201 es user 1.0" && model.phase == .loading)
        engine.say(.failed(.notFound))
        #expect(isFailed("error.notFound"))
    }

    @Test("Con el token caducado se pide otro una vez")
    func freshTokens() async throws {
        let engine = try await open()
        engine.say(.failed(.unauthorized))
        await wait("prueba con otro") { engine.loads.count == 2 }
        #expect(engine.loads.last == "load 42 es nuevo 1.0" && box.refreshes == [false, true])
        engine.say(.failed(.unauthorized))
        #expect(isFailed("error.account"))
    }

    @Test("Cada fallo con su frase, y Reintentar vuelve a empezar")
    func failures() async throws {
        let engine = try await open()
        engine.say(.failed(.deviceLimit))
        #expect(isFailed("error.deviceLimit"))
        model.actions.retry()
        #expect(model.phase == .loading)
        await wait("lo pide otra vez") { engine.loads.count == 2 }
        #expect(VideoErrorText.key(for: VideoError.restricted) == "error.videoRestricted")
        #expect(VideoErrorText.key(for: VideoError.timeout) == "error.generic")
        #expect(VideoErrorText.key(for: URLError(.notConnectedToInternet)) == "error.offline")
        for key in ["error.deviceLimit", "error.videoRestricted"] { #expect(Strings.text(key) != key) }
    }

    @Test("Sin permiso no se abre nada, y se dice")
    func noSession() async {
        box.sessionError = MusicAccessDenied()
        videos.open(VideoItem(id: "42", title: "Vídeo"))
        await wait("lo dice") { isFailed("error.access") }
    }

    @Test("«Abrir en Música» lleva a ese vídeo en la tienda de la cuenta y pausa el de aquí")
    func openInMusic() async throws {
        let engine = try await open(VideoItem(id: "i.1", title: "Vídeo"))
        engine.say(.playing)
        #expect(model.actions.openInMusic()?.absoluteString == "music://music.apple.com/es/music-video/100")
        #expect(model.phase == .paused)
    }

    @Test("El volumen es el de la app, y se recuerda")
    func volume() async throws {
        let engine = try await open()
        #expect(engine.loads == ["load 42 es user 1.0"])
        model.actions.setVolume(0.25)
        #expect(player.bar.volume == 0.25, "la barra enseña el mismo")
        videos.open(VideoItem(id: "43", title: "Otro"))
        await wait("el siguiente empieza con él") { engine.loads.last == "load 43 es user 0.25" }
        model.actions.setVolume(0.75)
        #expect(engine.log.last == "volume 0.75")
        #expect(player.bar.volume == 0.75)
        await wait("se recuerda") { store.state.value(for: .playerVolume) == 0.75 }
    }

    @Test("Mover el volumen en la barra cambia el del vídeo, y no vuelve de rebote")
    func volumeFromTheBar() async throws {
        let engine = try await open()
        player.bar.volume = 0.5
        player.bar.actions.setVolume?(0.5)
        await wait("llega al vídeo") { engine.log.last == "volume 0.5" }
        #expect(model.volume == 0.5 && player.bar.volume == 0.5)
        // Y al revés: la barra se mueve y el vídeo no recibe la orden otra vez.
        model.actions.setVolume(0.75)
        model.show(volume: 0.75)
        player.bar.volume = 0.25
        await wait("llega el último") { model.volume == 0.25 }
        #expect(engine.log.filter { $0.hasPrefix("volume") } == ["volume 0.5", "volume 0.75", "volume 0.25"])
        #expect(player.bar.volume == 0.25)

        model.actions.close()
        player.bar.volume = 1
        for _ in 0..<50 { await Task.yield() }
        #expect(engine.log.last == "close")
    }

    @Test("Un vídeo abierto sin sonido sigue así aunque la barra tenga otro volumen")
    func mutedForChecks() async throws {
        videos.open(VideoItem(id: "42", title: "Vídeo"), volume: 0)
        let engine = try #require(box.engines.first)
        await wait("se carga") { engine.loads.count == 1 }
        for _ in 0..<50 { await Task.yield() }
        #expect(model.volume == 0 && engine.loads == ["load 42 es user 0.0"] && !engine.log.contains { $0.hasPrefix("volume") })
    }

    @Test("Un vídeo de una lista abre la ventana y no entra en la cola")
    func rows() async {
        let source = LivePageSource(access: makeAccess(server, store: store), cache: store.responses, library: makeLibrary(store, access: makeAccess(server, store: store)))
        source.player = player
        source.videos = videos
        let row = TrackRow(id: "42", title: "Vídeo", artist: "Alguien", isVideo: true)
        #expect(PlayableMapper.track(row) == nil)
        #expect(PlayableMapper.tracks(in: .tracks(title: "", [song, row])).map(\.id) == ["77"])
        source.play(row, in: .librarySongs)
        #expect(model.item?.id == "42" && player.bar.nowPlaying == nil)
        model.actions.close()

        source.play(TrackRow(id: "42", title: "", artist: "", isPlayable: false, isVideo: true), in: .librarySongs)
        #expect(!videos.isOpen)
        source.play(MediaCard(id: "c", title: "", playable: .video(VideoItem(id: "43", title: "Tarjeta"))))
        #expect(model.item?.title == "Tarjeta")
        model.actions.close()
    }

    @Test("Solo se pueden abrir los videoclips, no los vídeos que suben los artistas")
    func cards() throws {
        func card(_ type: String, playParams: Bool = true) throws -> MediaCard? {
            var attributes: [String: Any] = ["name": "Vídeo", "artistName": "Alguien"]
            if playParams { attributes["playParams"] = ["id": "8", "kind": "musicVideo"] }
            return DisplayMapper.card(try Sample.decode(Resource.self, ["id": "8", "type": type, "attributes": attributes] as [String: Any]))
        }
        #expect(try card("music-videos")?.playable == .video(VideoItem(id: "8", catalogID: "8", title: "Vídeo", artist: "Alguien")))
        #expect(try card("music-videos", playParams: false)?.playable == nil)
        #expect(try card("uploaded-videos")?.playable == nil)
    }
}
