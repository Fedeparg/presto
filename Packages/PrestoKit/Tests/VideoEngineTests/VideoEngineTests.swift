import Synchronization
import Testing
import WebKit
@testable import VideoEngine

/// El motor de verdad, con su vista web y su puente, y un MusicKit de mentira en la página: sin red ni cuenta.
@MainActor
@Suite("Motor de vídeo con una página de mentira", .serialized)
struct VideoEngineTests {
    /// Reproduce con un reloj propio y apunta lo que se le pide.
    private nonisolated static let fakeLibrary = """
    window.calls = [];
    const listeners = {};
    const emit = (name, e) => (listeners[name] || []).forEach(f => f(e || {}));
    const instance = {
      playbackState: 0, currentPlaybackTime: 0, currentPlaybackDuration: 0, previewOnly: false, volume: 1, known: false,
      addEventListener(name, f) { (listeners[name] = listeners[name] || []).push(f) },
      set(state) { this.playbackState = state; emit('playbackStateDidChange') },
      set musicUserToken(t) { calls.push('token ' + t); this.token = t },
      async me() { calls.push('me'); this.known = true },
      async setQueue(q) {
        calls.push('queue ' + q.musicVideo);
        if (!this.known) throw {reason: 'CONTENT_EQUIVALENT'};
        if (this.token === 'old') throw {reason: 'AUTHORIZATION_ERROR'};
        if (q.musicVideo === 'missing') throw {reason: 'NOT_FOUND'};
        if (q.musicVideo === 'busy') throw {reason: 'UNKNOWN_ERROR', data: {failureType: '3062'}};
        this.previewOnly = q.musicVideo === 'preview';
        this.currentPlaybackTime = 0; this.currentPlaybackDuration = 200; this.set(1);
      },
      async play() {
        calls.push('play');
        if (this.currentPlaybackDuration && calls.includes('queue silent')) return;
        this.set(2);
        clearInterval(this.clock);
        this.clock = setInterval(() => { this.currentPlaybackTime += 0.1; emit('playbackTimeDidChange') }, 20);
      },
      async pause() { calls.push('pause'); clearInterval(this.clock); this.set(3) },
      async seekToTime(t) { calls.push('seek ' + t); this.currentPlaybackTime = t; emit('playbackTimeDidChange') }
    };
    window.MusicKit = {async configure(o) { calls.push('configure ' + o.developerToken + ' ' + o.storefrontId + (o.privateEnabled ? ' private' : '')); return instance }};
    """

    private let session = VideoSession(developerToken: "app", userToken: "user", storefront: "es")

    private func engine(timeout: Duration = .seconds(20)) -> VideoEngine {
        VideoEngine(page: VideoPage(fakeLibrary: Self.fakeLibrary), startTimeout: timeout)
    }

    private func wait(_ what: Comment, until condition: () -> Bool) async {
        let limit = ContinuousClock.now + .seconds(15)
        while !condition(), ContinuousClock.now < limit { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(condition(), what)
    }

    private func calls(_ engine: VideoEngine) async -> [String] {
        let web = engine.view as? WKWebView
        return (try? await web?.callAsyncJavaScript("return window.calls", contentWorld: .page)) as? [String] ?? []
    }

    @Test("Abre, avanza, pausa, salta y sigue")
    func playback() async {
        let engine = engine()
        var phases: [VideoStatus.Phase] = []
        engine.onChange = { if phases.last != $0.phase { phases.append($0.phase) } }
        engine.load(id: "42", session: session, volume: 0.5)
        await wait("avanza") { engine.status.phase == .playing && engine.status.position > 0.3 }
        #expect(engine.status.duration == 200)
        #expect(phases == [.loading, .playing])

        engine.pause()
        await wait("se pausa") { engine.status.phase == .paused }
        engine.seek(to: 90)
        #expect(engine.status.position == 90)
        engine.play()
        await wait("sigue desde el salto") { engine.status.phase == .playing && engine.status.position > 90 }

        // La tienda se averigua antes de poner el vídeo: sin eso Apple lo rechaza.
        #expect(await calls(engine).prefix(5) == ["configure app es", "token user", "me", "queue 42", "play"])
        engine.close()
    }

    @Test("Otro vídeo usa la misma página, sin volver a abrir la sesión")
    func secondVideo() async {
        let engine = engine()
        engine.load(id: "1", session: session, volume: 1)
        await wait("suena el primero") { engine.status.phase == .playing }
        engine.load(id: "2", session: session, volume: 1)
        #expect(engine.status == VideoStatus())
        await wait("suena el segundo") { engine.status.phase == .playing }
        let calls = await calls(engine)
        #expect(calls.filter { $0.hasPrefix("configure") }.count == 1)
        #expect(calls.filter { $0.hasPrefix("queue") } == ["queue 1", "queue 2"])
        engine.close()
    }

    @Test("Con el token caducado y la ventana abierta, el nuevo llega a Apple sin otra vista ni otro almacén")
    func freshToken() async {
        let engine = engine()
        let view = engine.view, store = (view as? WKWebView)?.configuration.websiteDataStore
        var old = session
        old.userToken = "old"
        engine.load(id: "1", session: old, volume: 1)
        await wait("Apple lo rechaza") { engine.status.phase == .failed(.unauthorized) }
        engine.load(id: "1", session: session, volume: 1)
        await wait("suena con el nuevo") { engine.status.phase == .playing }
        #expect(await calls(engine).prefix(3) == ["configure app es", "token user", "me"])
        #expect(engine.view === view && (engine.view as? WKWebView)?.configuration.websiteDataStore === store)
        engine.close()
    }

    @Test("Otra cuenta con un vídeo en marcha: el siguiente va con la suya")
    func anotherAccount() async {
        let engine = engine()
        engine.load(id: "1", session: session, volume: 1)
        await wait("suena el primero") { engine.status.phase == .playing }
        engine.load(id: "2", session: VideoSession(developerToken: "app", userToken: "other", storefront: "us"), volume: 1)
        await wait("suena el segundo") { engine.status.phase == .playing }
        #expect(await calls(engine).prefix(4) == ["configure app us", "token other", "me", "queue 2"])
        engine.close()
    }

    /// Una biblioteca que no se descarga hasta que vuelve la red.
    private final class Network: Sendable {
        let isUp = Mutex(false)
        let downloads = Mutex(0)

        var page: VideoPage {
            VideoPage { [self] in
                downloads.withLock { $0 += 1 }
                return isUp.withLock { $0 } ? "<script>\(VideoEngineTests.fakeLibrary)</script>" : #"<script src="presto-sin-red://musickit.js" async onerror="presto.fail('SCRIPT')"></script>"#
            }
        }
    }

    @Test("Sin red falla en el acto, y al volver, «Reintentar» pide otra vez la biblioteca")
    func downloadsAgain() async {
        let network = Network()
        let engine = VideoEngine(page: network.page)
        engine.load(id: "1", session: session, volume: 1)
        await wait("dice que no hay red") { engine.status.phase == .failed(.network) }
        engine.load(id: "1", session: session, volume: 1)
        await wait("sigue sin haberla") { engine.status.phase == .failed(.network) }
        network.isUp.withLock { $0 = true }
        engine.load(id: "1", session: session, volume: 1)
        await wait("suena") { engine.status.phase == .playing }
        #expect(network.downloads.withLock { $0 } == 3)
        engine.close()
    }

    @Test("Tras un fallo que no es de la página, se sigue con la misma")
    func keepsThePage() async {
        let network = Network()
        network.isUp.withLock { $0 = true }
        let engine = VideoEngine(page: network.page)
        engine.load(id: "busy", session: session, volume: 1)
        await wait("suena en otros dispositivos") { engine.status.phase == .failed(.deviceLimit) }
        engine.load(id: "1", session: session, volume: 1)
        await wait("suena") { engine.status.phase == .playing }
        #expect(network.downloads.withLock { $0 } == 1)
        engine.close()
    }

    @Test("El volumen que se cambia mientras se carga la página también cuenta")
    func volume() async {
        let engine = engine()
        func applied() async -> Double? {
            await (try? (engine.view as? WKWebView)?.callAsyncJavaScript("return presto.music && presto.music.volume", contentWorld: .page)) as? Double
        }
        engine.load(id: "1", session: session, volume: 1)
        engine.setVolume(0.5)
        await wait("suena") { engine.status.phase == .playing }
        #expect(await applied() == 0.5)
        engine.setVolume(0.25)
        #expect(await applied() == 0.25)
        engine.close()
    }

    @Test("Lo que diga una página que ya no está no cuenta")
    func latePage() async {
        let engine = engine()
        engine.load(id: "1", session: session, volume: 1)
        await wait("suena") { engine.status.phase == .playing }
        let web = engine.view as? WKWebView
        for page in [0, 1] {
            _ = try? await web?.callAsyncJavaScript("webkit.messageHandlers.presto.postMessage({page, kind: 'error', reason: 'NOT_FOUND'})", arguments: ["page": page], contentWorld: .page)
            _ = await calls(engine)
            #expect(engine.status.phase == (page == 0 ? .playing : .failed(.notFound)))
        }
        engine.close()
    }

    @Test("Los fallos de Apple llegan con su motivo, y después se puede abrir otro")
    func failures() async {
        let engine = engine()
        engine.load(id: "missing", session: session, volume: 1)
        await wait("no existe") { engine.status.phase == .failed(.notFound) }
        engine.load(id: "busy", session: session, volume: 1)
        await wait("suena en otros dispositivos") { engine.status.phase == .failed(.deviceLimit) }
        engine.load(id: "preview", session: session, volume: 1)
        await wait("solo el avance") { engine.status.phase == .failed(.subscriptionRequired) }
        engine.load(id: "3", session: session, volume: 1)
        await wait("suena") { engine.status.phase == .playing }
        engine.close()
    }

    @Test("Si no empieza a tiempo, se da por fallido")
    func timeout() async {
        let engine = engine(timeout: .seconds(1))
        engine.load(id: "silent", session: session, volume: 1)
        await wait("caduca") { engine.status.phase == .failed(.timeout) }
        engine.close()
    }

    @Test("Al cerrar se suelta la vista web")
    func close() async {
        weak var released: VideoEngine?
        weak var view: NSView?
        do {
            let engine = engine()
            engine.load(id: "42", session: session, volume: 1)
            await wait("suena") { engine.status.phase == .playing }
            engine.close()
            engine.play()
            released = engine
            view = engine.view
        }
        await wait("no queda nada") { released == nil && view == nil }
    }

    @Test("Todas las vistas usan el mismo almacén: Apple cuenta cada uno como un dispositivo")
    func sharedStore() {
        let first = engine(), second = engine()
        let stores = [first, second].map { ($0.view as? WKWebView)?.configuration.websiteDataStore }
        #expect(stores[0] != nil && stores[0] === stores[1])
        #expect(stores[0]?.isPersistent == false)
        first.close()
        second.close()
    }

    @Test("Las comprobaciones no entran en el historial de la cuenta")
    func privateListening() async {
        let engine = engine()
        var session = session
        session.recordsHistory = false
        engine.load(id: "42", session: session, volume: 0)
        await wait("suena") { engine.status.phase == .playing }
        #expect(await calls(engine).first == "configure app es private")
        engine.close()
    }

    @Test("El vídeo no acepta ratón ni teclado: son de los controles")
    func passive() {
        let engine = engine()
        engine.view.frame = NSRect(x: 0, y: 0, width: 100, height: 100)
        #expect(engine.view.hitTest(NSPoint(x: 50, y: 50)) == nil)
        #expect(!engine.view.acceptsFirstResponder)
        engine.close()
    }

    /// Con el origen de la de verdad: así se prueban la política y la procedencia de los avisos tal como van en
    /// la app. Nada se pide a ese servidor.
    private func appleOriginEngine() -> VideoEngine {
        VideoEngine(page: VideoPage(fakeLibrary: Self.fakeLibrary, baseURL: URL(string: "https://music.apple.com/")!), startTimeout: .seconds(20))
    }

    @Test("Ni un guion ni un formulario se llevan la página a otro sitio")
    func staysOnItsPage() async throws {
        let engine = appleOriginEngine()
        engine.load(id: "1", session: session, volume: 1)
        await wait("suena") { engine.status.phase == .playing }
        let web = try #require(engine.view as? WKWebView)
        _ = try? await web.callAsyncJavaScript("location.href = 'about:blank#otra'", contentWorld: .page)
        await wait("se corta la del guion") { engine.blockedNavigations == 1 }
        _ = try? await web.callAsyncJavaScript(
            "const f = document.createElement('form'); f.action = 'about:blank'; f.method = 'get'; document.body.appendChild(f); f.submit()", contentWorld: .page)
        await wait("y la del formulario") { engine.blockedNavigations == 2 }
        engine.load(id: "2", session: session, volume: 1)
        await wait("suena el segundo") { engine.status.phase == .playing }
        #expect(await calls(engine).filter { $0.hasPrefix("queue") } == ["queue 1", "queue 2"])
        engine.close()
    }

    @Test("Los avisos de un marco interior no cuentan, aunque acierte el número de página")
    func framesAreIgnored() async throws {
        let engine = appleOriginEngine()
        engine.load(id: "1", session: session, volume: 1)
        await wait("suena") { engine.status.phase == .playing }
        engine.pause()
        await wait("en pausa") { engine.status.phase == .paused }
        let web = try #require(engine.view as? WKWebView)
        _ = try await web.callAsyncJavaScript("""
            await new Promise(done => {
              addEventListener('message', () => done(), {once: true});
              const frame = document.createElement('iframe');
              frame.srcdoc = `<script>webkit.messageHandlers.presto.postMessage({page: 1, kind: 'error', reason: 'NOT_FOUND'}); parent.postMessage('hecho', '*')<\\/script>`;
              document.body.appendChild(frame);
            })
            """, contentWorld: .page)
        // Uno de la página, enviado después: cuando llega, el del marco ya se ha atendido.
        _ = try await web.callAsyncJavaScript("presto.post({kind: 'time', position: 150, duration: 200})", contentWorld: .page)
        await wait("llega el de la página") { engine.status.position == 150 }
        #expect(engine.status.phase == .paused)
        engine.close()
    }

    @Test("Si aun así la página cambia, deja de estar lista y se carga la nuestra antes de dar ningún token")
    func foreignPageIsNotReady() async throws {
        let engine = appleOriginEngine()
        engine.load(id: "1", session: session, volume: 1)
        await wait("suena") { engine.status.phase == .playing }
        // Una navegación que no es del motor se ha hecho.
        engine.webView(try #require(engine.view as? WKWebView), didCommit: nil)
        #expect(await engine.picture() == nil)
        engine.load(id: "2", session: session, volume: 1)
        await wait("suena el segundo") { engine.status.phase == .playing }
        #expect(await calls(engine).prefix(4) == ["configure app es", "token user", "me", "queue 2"])
        engine.close()
    }

    @Test("Si el proceso de la página se cae, se dice, y el siguiente intento la carga otra vez")
    func processCrash() async throws {
        let engine = engine()
        engine.load(id: "1", session: session, volume: 1)
        await wait("suena") { engine.status.phase == .playing }
        engine.webViewWebContentProcessDidTerminate(try #require(engine.view as? WKWebView))
        #expect(engine.status.phase == .failed(.crashed))
        #expect(await engine.picture() == nil, "la página ya no está lista")
        engine.load(id: "2", session: session, volume: 1)
        await wait("suena el segundo") { engine.status.phase == .playing }
        #expect(await calls(engine).prefix(4) == ["configure app es", "token user", "me", "queue 2"], "en una página nueva")
        engine.close()
    }

    /// MusicKit JS solo abre ventanas para iniciar sesión, y aquí nunca se escribe una contraseña.
    @Test("Un enlace pulsado no lleva a ningún sitio, y una ventana nueva no se abre: se dice que no hay sesión")
    func noWindows() async throws {
        let engine = appleOriginEngine()
        engine.load(id: "1", session: session, volume: 1)
        await wait("suena") { engine.status.phase == .playing }
        let web = try #require(engine.view as? WKWebView)
        _ = try await web.callAsyncJavaScript(
            "const a = document.createElement('a'); a.href = 'about:blank'; a.target = '_blank'; document.body.appendChild(a); a.click()", contentWorld: .page)
        // Unas idas y vueltas a la página: la decisión sobre el enlace ya se habrá tomado.
        for _ in 0..<10 { _ = await calls(engine) }
        #expect(engine.status.phase == .playing, "el enlace se corta antes de llegar a ser una ventana")
        let opened = try await web.callAsyncJavaScript("return window.open('about:blank') !== null", contentWorld: .page) as? Bool
        #expect(opened == false)
        await wait("se dice") { engine.status.phase == .failed(.unauthorized) }
        engine.close()
    }

    @Test("Solo se escucha al origen con el que se carga la página")
    func origins() {
        let apple = VideoPage.apple
        #expect(apple.isOrigin(scheme: "https", host: "music.apple.com", port: 0))
        #expect(!apple.isOrigin(scheme: "http", host: "music.apple.com", port: 0))
        #expect(!apple.isOrigin(scheme: "https", host: "apple.com", port: 0))
        #expect(!apple.isOrigin(scheme: "https", host: "music.apple.com", port: 8443))
        #expect(!apple.isOrigin(scheme: "", host: "", port: 0))
        #expect(VideoPage(fakeLibrary: "").isOrigin(scheme: "", host: "", port: 0))
    }

    @Test("La página de verdad pide MusicKit a Apple y no lleva ningún token dentro")
    func applePage() {
        #expect(VideoPage.apple.html(number: 1).contains("https://js-cdn.music.apple.com/musickit/v3/musickit.js"))
        #expect(VideoPage.apple.baseURL.host() == "music.apple.com")
    }
}
