import AppKit
import Metrics
import WebKit

/// Lo que hace falta para pedirle a Apple un vídeo en nombre de la cuenta.
public struct VideoSession: Sendable, Hashable {
    public var developerToken: String
    public var userToken: String
    public var storefront: String
    /// Con `false`, Apple no lo apunta en el historial de la cuenta. Para las comprobaciones.
    public var recordsHistory: Bool

    public init(developerToken: String, userToken: String, storefront: String, recordsHistory: Bool = true) {
        self.developerToken = developerToken
        self.userToken = userToken
        self.storefront = storefront
        self.recordsHistory = recordsHistory
    }
}

/// Segundo, tamaño y fotogramas del vídeo que se está pintando.
public struct VideoPicture: Sendable {
    public var time: Double
    public var width: Int
    public var height: Int
    public var frames: Int
    public var dropped: Int
}

/// Quien reproduce vídeos. Es un protocolo para probar lo demás sin vista web.
@MainActor
public protocol VideoPlaying: AnyObject {
    /// Donde se pinta el vídeo.
    var view: NSView { get }
    /// Cada cambio de estado.
    var onChange: ((VideoStatus) -> Void)? { get set }
    /// Empieza un vídeo del catálogo. Si había otro, lo sustituye.
    func load(id: String, session: VideoSession, volume: Double)
    func play()
    func pause()
    func seek(to seconds: Double)
    func setVolume(_ volume: Double)
    /// Suelta la vista web y sus procesos. No se puede volver a usar.
    func close()
}

/// Reproduce videoclips con MusicKit JS dentro de una vista web: MusicKit nativo no enseña vídeo en macOS.
///
/// Es lo único de Presto que usa WebKit. `WKWebView` y no la `WebView` de SwiftUI porque la segunda no deja
/// reproducir sin un clic dentro de la página, y aquí los controles son de fuera. Ocupa unos 120 MB con un
/// vídeo en marcha, así que se crea al abrirlo y se suelta al cerrar la ventana.
@MainActor
public final class VideoEngine: NSObject, VideoPlaying {
    public var onChange: ((VideoStatus) -> Void)?
    public var view: NSView { web }
    public private(set) var status = VideoStatus()

    /// Nada en disco: ni cookies ni el token de la cuenta. Es el mismo para todas las vistas porque Apple
    /// cuenta cada almacén nuevo como otro dispositivo sonando y, al volver a abrir un vídeo, lo rechaza (3062).
    private static let dataStore = WKWebsiteDataStore.nonPersistent()

    private let web: PassiveWebView
    private let page: VideoPage
    /// La página está cargada y `presto` existe.
    private var isReady = false
    /// La carga en curso. Lo que diga una anterior ya no cuenta.
    private var navigation: WKNavigation?
    private var pageNumber = 0
    /// Con qué se abrió la sesión en la página cargada.
    private var pageSession: VideoSession?
    private var pending: (() -> Void)?
    /// El último pedido: puede cambiar mientras se carga la página.
    private var volume = 1.0
    private var isClosed = false
    /// Hay una carga pedida por el motor que aún no se ha visto: es la única navegación que se deja hacer.
    private var isLoadingPage = false
    /// La página que hay ya no es la que se cargó: no se le puede dar ningún token.
    private var isPageForeign = false
    /// Cuántas veces se ha intentado llevar la página a otro sitio. Para las pruebas.
    private(set) var blockedNavigations = 0
    private var watchdog: Task<Void, Never>?
    private let startTimeout: Duration

    /// - Parameter startTimeout: lo que se espera a que un vídeo empiece antes de darlo por fallido.
    public init(page: VideoPage = .apple, startTimeout: Duration = .seconds(25)) {
        self.page = page
        self.startTimeout = startTimeout
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.websiteDataStore = Self.dataStore
        configuration.allowsAirPlayForMediaPlayback = true
        web = PassiveWebView(frame: .zero, configuration: configuration)
        super.init()
        configuration.userContentController.add(MessageRelay(self), name: VideoPage.handler)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.underPageBackgroundColor = .black
        loadPage()
    }

    public func load(id: String, session: VideoSession, volume: Double) {
        guard !isClosed else { return }
        // MusicKit JS se queda con los tokens con los que se configura. Para darle otros se carga la página otra vez
        // en esta misma vista: ni otra vista ni otro almacén, que para Apple sería otro dispositivo.
        if isPageForeign || status.phase.losesPage || pageSession.map({ $0 != session }) == true { loadPage() }
        pageSession = session
        self.volume = volume
        update(VideoStatus())
        startWatchdog()
        whenReady { [weak self] in
            guard let self else { return }
            run(
                "presto.start(app, user, store, id, volume, isPrivate)",
                ["app": session.developerToken, "user": session.userToken, "store": session.storefront, "id": id, "volume": self.volume, "isPrivate": !session.recordsHistory]
            )
        }
    }

    public func play() { run("presto.run(m => m.play())") }
    public func pause() { run("presto.run(m => m.pause())") }

    public func seek(to seconds: Double) {
        // La respuesta tarda; mientras, la posición es la pedida.
        status.position = max(0, seconds)
        run("presto.run(m => m.seekToTime(t))", ["t": max(0, seconds)])
    }

    public func setVolume(_ volume: Double) {
        self.volume = min(max(volume, 0), 1)
        run("presto.setVolume(v)", ["v": self.volume])
    }

    /// Lo que está pintando la página. `nil` si aún no hay vídeo.
    public func picture() async -> VideoPicture? {
        guard !isClosed, isReady else { return nil }
        let script = """
            const v = presto.video(); if (!v) return null;
            const q = v.getVideoPlaybackQuality();
            return [v.currentTime, v.videoWidth, v.videoHeight, q.totalVideoFrames, q.droppedVideoFrames]
            """
        guard let values = try? await web.callAsyncJavaScript(script, contentWorld: .page) as? [Double], values.count == 5 else { return nil }
        return VideoPicture(time: values[0], width: Int(values[1]), height: Int(values[2]), frames: Int(values[3]), dropped: Int(values[4]))
    }

    public func close() {
        guard !isClosed else { return }
        isClosed = true
        watchdog?.cancel()
        pending = nil
        onChange = nil
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        web.stopLoading()
        web.pauseAllMediaPlayback(completionHandler: nil)
        web.removeFromSuperview()
        // Sin página, el proceso suelta el vídeo aunque alguien retuviera la vista un momento.
        web.loadHTMLString("", baseURL: nil)
        Metrics.event("video.closed")
    }

    private func loadPage() {
        isReady = false
        isPageForeign = false
        isLoadingPage = true
        pageSession = nil
        pageNumber += 1
        navigation = web.loadHTMLString(page.html(number: pageNumber), baseURL: page.baseURL)
    }

    private func whenReady(_ order: @escaping () -> Void) {
        if isReady { order() } else { pending = order }
    }

    /// Órdenes a la página. Los valores van como argumentos, nunca dentro del texto.
    private func run(_ script: String, _ arguments: [String: Any] = [:]) {
        guard !isClosed, isReady else { return }
        web.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page, completionHandler: nil)
    }

    /// Solo cuentan los avisos de nuestra página: el número de página se adivina, así que no basta.
    fileprivate func receive(_ body: Any, isMainFrame: Bool, scheme: String, host: String, port: Int) {
        guard !isClosed, isMainFrame, page.isOrigin(scheme: scheme, host: host, port: port),
              (body as? [String: Any])?["page"] as? Int == pageNumber, let message = VideoMessage(body) else { return }
        update(status.applying(message))
    }

    private func update(_ new: VideoStatus) {
        if new.phase != .loading { watchdog?.cancel() }
        guard new != status || new == VideoStatus() else { return }
        status = new
        onChange?(new)
    }

    private func startWatchdog() {
        watchdog?.cancel()
        watchdog = Task { [weak self, startTimeout] in
            try? await Task.sleep(for: startTimeout)
            guard !Task.isCancelled, let self, self.status.phase == .loading else { return }
            self.update(self.status.applying(.failure(.timeout)))
        }
    }
}

extension VideoEngine: WKNavigationDelegate, WKUIDelegate {
    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !isClosed, !isPageForeign, navigation === self.navigation else { return }
        isReady = true
        pending?()
        pending = nil
    }

    public func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard !isClosed else { return }
        if navigation === self.navigation {
            isLoadingPage = false
        } else if !isLoadingPage {
            // No debería pasar, porque la política la cancela. Si aun así la página cambia, deja de estar lista.
            isReady = false
            isPageForeign = true
        }
    }

    /// Esta vista solo enseña su página: no se navega a ningún sitio, ni con un clic ni desde un guion, un
    /// formulario o una redirección. La siguiente carga entregaría los tokens a lo que hubiera.
    public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.navigationType == .linkActivated { return .cancel }
        // Sin marco de destino es una ventana nueva, que se atiende abajo; los marcos interiores son de MusicKit.
        guard action.targetFrame?.isMainFrame == true else { return .allow }
        guard let url = action.request.url else { return .cancel }
        if isClosed { return url.absoluteString == "about:blank" ? .allow : .cancel }
        if isLoadingPage && action.navigationType == .other && url.absoluteString == page.baseURL.absoluteString { return .allow }
        blockedNavigations += 1
        Metrics.event("video.navigationBlocked")
        return .cancel
    }

    /// MusicKit JS solo abre ventanas para iniciar sesión. Nunca se escribe una contraseña aquí: se avisa del fallo.
    public func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        update(status.applying(.failure(.unauthorized)))
        return nil
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard !isClosed else { return }
        isReady = false
        update(status.applying(.failure(.crashed)))
    }
}

extension VideoStatus.Phase {
    /// Tras estos fallos la página no sirve para otro intento: puede faltarle la biblioteca de Apple, que solo se
    /// pide al cargarla, o haberse quedado sin sesión. Con los demás sigue valiendo.
    fileprivate var losesPage: Bool {
        switch self {
        case .failed(.crashed), .failed(.network), .failed(.timeout), .failed(.unauthorized): true
        default: false
        }
    }
}

/// WebKit retiene a quien recibe los avisos: esto evita que el motor se retenga a sí mismo.
private final class MessageRelay: NSObject, WKScriptMessageHandler {
    private weak var engine: VideoEngine?
    init(_ engine: VideoEngine) { self.engine = engine }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let origin = message.frameInfo.securityOrigin
        engine?.receive(message.body, isMainFrame: message.frameInfo.isMainFrame, scheme: origin.protocol, host: origin.host, port: origin.port)
    }
}

/// La vista web solo pinta: el ratón, el teclado y VoiceOver son de los controles de Presto.
private final class PassiveWebView: WKWebView {
    override var acceptsFirstResponder: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }
}
