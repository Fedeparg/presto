import Foundation

/// Lo que necesitan las pruebas y las capturas para mirar y mover el minirreproductor desde código.
extension UIAutomation {
    private static var mini: MiniPlayerModel? { MiniPlayerPresence.shared.model }

    public static var isMiniPlayerOpen: Bool { MiniPlayerPresence.shared.isOpen }
    /// Queda vivo el estado de la ventana. Cerrada, tiene que ser que no.
    public static var isMiniPlayerAlive: Bool { lastMiniPlayer != nil || lastHost != nil }
    private static weak var lastMiniPlayer: MiniPlayerModel?
    private static weak var lastHost: RootModel?
    /// Apunta el que hay ahora, para saber después si se ha soltado.
    public static func trackMiniPlayer() { (lastMiniPlayer, lastHost) = (mini, mini?.host) }

    /// `queue`, `lyrics` o nada.
    public static var miniPlayerPanel: String? { mini?.panel?.rawValue }
    /// Como pulsar el botón de la cola o el de la letra.
    public static func toggleMiniPlayerPanel(_ name: String) { MiniPlayerPanel(rawValue: name).map { mini?.toggle($0) } }
    public static func toggleMiniPlayerVolume() { mini?.isVolumeExpanded.toggle() }

    /// Si su ventana se ve. Como `isWindowVisible`, para probar con la pantalla bloqueada.
    public static var isMiniPlayerVisible: Bool {
        get { mini?.host.isWindowVisible == true }
        set { mini?.host.isWindowVisible = newValue }
    }

    public static var miniPlayerHidesArtwork: Bool {
        get { UserDefaults.standard.bool(forKey: MiniPlayerSettings.hidesArtworkKey) }
        set { UserDefaults.standard.set(newValue, forKey: MiniPlayerSettings.hidesArtworkKey) }
    }
    public static var miniPlayerStaysOnTop: Bool {
        get { UserDefaults.standard.bool(forKey: MiniPlayerSettings.staysOnTopKey) }
        set { UserDefaults.standard.set(newValue, forKey: MiniPlayerSettings.staysOnTopKey) }
    }

    /// Como si no se hubieran abierto nunca: dónde se dejaron las ventanas se guarda de una vez para otra.
    public static func forgetWindowPlaces() {
        for key in [MiniPlayerScene.placeKey, NowPlayingScene.placeKey] { UserDefaults.standard.removeObject(forKey: key) }
    }

    public static var isNowPlayingWindowAlive: Bool { lastNowPlayingModel != nil || lastNowPlayingHost != nil }
    private static weak var lastNowPlayingHost: RootModel?
    private static weak var lastNowPlayingModel: NowPlayingWindowModel?
    /// Elige la cola o la letra en la ventana de «Ahora suena», y apunta su estado para saber después si se ha soltado.
    public static func showInNowPlayingWindow(queue: Bool) {
        let host = NowPlayingPresence.shared.model?.host
        host?.fullScreenPanel = queue ? .queue : .lyrics
        (lastNowPlayingHost, lastNowPlayingModel) = (host, NowPlayingPresence.shared.model)
    }

#if !PRESTO_PUBLICA
    /// En las capturas la ventana principal no llega a abrirse, y de ella salen la estrella y las órdenes de la canción.
    public static func standInForMainWindow(source: any PageSource, player: PlayerBarModel) {
        standIn = RootModel(source: source, initialRoute: .home, player: player, isDebugPanelVisible: false)
        root = standIn
    }
    private static var standIn: RootModel?
#endif

    /// Espera a que no quede ninguna carátula por llegar.
    public static func waitForArtwork() async {
        PaintMonitor.shared.painted(.content)
        _ = await PaintMonitor.shared.waitUntilSettled(.content, quiet: .milliseconds(600), timeout: .seconds(15))
    }
}
