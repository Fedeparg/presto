import PrestoUI
import Metrics
import SwiftUI

/// La interfaz de Presto con datos inventados: sin red (salvo las carátulas), sin
/// cuenta y con un reproductor que hace todo menos sonar.
///
///     swift run UIPreview
///     PRESTO_SNAPSHOT=/tmp/inicio.png PRESTO_ROUTE=home PRESTO_APPEARANCE=dark swift run UIPreview
///     PRESTO_SELFTEST=1 swift run UIPreview
///
/// `PRESTO_PLAYER` elige con qué se abre el reproductor: `playing` (lo normal), `paused`,
/// `loading` (no termina nunca de cargar), `live` o `idle` (nada). `PRESTO_QUEUE_COUNT`, cuántas
/// canciones hay a continuación. Las capturas del minirreproductor, en `MiniPlayerSnapshot`, y las de
/// Ajustes, en `SettingsSnapshot`. La primera ejecución, en `PreviewFirstRun`.
@main
struct UIPreviewApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var source = PreviewSource.shared
    @State private var player = PreviewPlayer.shared.model

    init() {
        // Con otra app a pantalla completa, la ventana de una app normal abierta en segundo plano se queda
        // en el escritorio: el sistema la da por tapada, no la pinta y no la da a la accesibilidad. La de
        // una accesoria nace en el espacio que se está viendo. Tiene que serlo antes de crear la ventana.
        if AppDelegate.isParked { NSApplication.shared.setActivationPolicy(.accessory) }
    }

    var body: some Scene {
        Window("Presto", id: MiniPlayerScene.mainWindowID) {
            FirstRunGate(model: PreviewFirstRun.shared.model) {
                RootView(
                    source: source,
                    initialRoute: AppDelegate.snapshot?.route ?? .home,
                    player: player,
                    search: PreviewSearch.shared,
                    updates: PreviewUpdates.model,
                    showsDebugPanel: AppDelegate.snapshot?.showsDebugPanel ?? false
                )
            }
            // Las pruebas no abren otras apps.
            .environment(\.openURL, OpenURLAction {
                PreviewFirstRun.shared.opened.append($0)
                return .handled
            })
            .opensVideos(of: PreviewVideo.shared.model)
        }
        .defaultSize(width: 1326, height: 826)
        .defaultLaunchBehavior(AppDelegate.showsOnlyMiniPlayer ? .suppressed : .presented)
        .keyboardShortcut("0", modifiers: .command)
        .commands { PrestoCommands(settings: PreviewSettings.shared.model, updates: PreviewUpdates.model) }
        MiniPlayerScene(player: player, opensAtLaunch: AppDelegate.showsOnlyMiniPlayer)
        NowPlayingScene(player: player)
        DebugPanelScene()
        VideoScene(video: PreviewVideo.shared.model)
        PrestoSettingsScene(model: PreviewSettings.shared.model)
        UpdateScene(model: PreviewUpdates.model)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let snapshot = SnapshotRequest()
    static let isSelfTest = ProcessInfo.processInfo.environment["PRESTO_SELFTEST"] == "1"
    /// En las pruebas y las capturas la ventana se aparca fuera de la pantalla: quien esté usando
    /// el Mac no la ve aparecer. `PRESTO_SELFTEST_FRONT=1` la deja a la vista y delante.
    static let isParked = (snapshot != nil || isSelfTest) && ProcessInfo.processInfo.environment["PRESTO_SELFTEST_FRONT"] != "1"
    static let showsOnlyMiniPlayer = snapshot != nil && MiniPlayerSnapshot.isRequested
    static let parkingX: CGFloat = -30000
    /// Off while a test has a window where it needs it.
    static var parksWindows = true
    private var parking: (any NSObjectProtocol)?
    private var parked: [Int: CGPoint] = [:]

    func applicationWillFinishLaunching(_ notification: Notification) {
        // AppKit se traga las excepciones de Objective-C y la app sigue como si nada. Seis cierres de esta app salieron
        // de algo que había fallado antes, y no se sabe qué: si era una excepción, así se cierra donde falla y lo dice.
        UserDefaults.standard.register(defaults: ["NSApplicationCrashOnExceptions": true])
        if FluidityData.isOn { FluidityArtworkProtocol.configurePipeline() } else { GeneratedArtworkProtocol.configurePipeline() }
        PlayerKeyGuard.shared.start()
        UIAutomation.acceptsGesturesWhileInactive = Self.isSelfTest
        PreviewPlayer.shared.prepare(environment: ProcessInfo.processInfo.environment)
        if Self.isSelfTest {
            SidebarSelfTest.prepare()
            SettingsSelfTest.prepare()
        }
        if Self.showsOnlyMiniPlayer { MiniPlayerSnapshot.prepare() }
        let isAutomated = Self.snapshot != nil || Self.isSelfTest
        if isAutomated {
            UIAutomation.forgetSorts()
            UIAutomation.forgetWindowPlaces()
        }
        for (key, value) in UserDefaults.standard.dictionaryRepresentation() where key.hasPrefix("NSWindow Frame ") || key.hasPrefix("NSSplitView Subview Frames ") {
            // En las pruebas, ancho de la barra lateral y tamaño de ventana siempre iguales. A mano
            // solo se olvida una posición aparcada, para que la ventana no nazca fuera de la pantalla.
            if isAutomated || (value as? String)?.hasPrefix("-") == true { UserDefaults.standard.removeObject(forKey: key) }
        }
        if Self.isParked {
            UIAutomation.windowScreens = [CGRect(x: -100_000, y: -100_000, width: 200_000, height: 200_000)]
            // Tras cada vuelta del bucle de eventos y antes de que se pinte: la ventana que SwiftUI
            // acaba de crear se va fuera de la pantalla sin llegar a verse.
            parking = NotificationCenter.default.addObserver(forName: NSApplication.didUpdateNotification, object: nil, queue: nil) { _ in
                MainActor.assumeIsolated {
                    for window in NSApp.windows where Self.parksWindows && window.styleMask.contains(.titled) && window.frame.origin != self.parked[window.windowNumber] {
                        // El sistema no deja sacarla del todo: la arrima a la esquina inferior
                        // izquierda y deja a la vista una esquina de la ventana. Mejor así: sigue
                        // contando como visible y se pinta y se captura como siempre.
                        window.setFrameOrigin(NSPoint(x: Self.parkingX, y: Self.parkingX))
                        self.parked[window.windowNumber] = window.frame.origin
                    }
                }
            }
        }
        // Es un ejecutable suelto, sin paquete .app: hay que pedir ventana y menús. En los
        // modos sin interacción no aparece en el Dock ni quita el foco a nadie.
        NSApp.setActivationPolicy(Self.isParked ? .accessory : .regular)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainThreadProfiler.startIfRequested()
        if let snapshot = Self.snapshot, Self.showsOnlyMiniPlayer {
            Task { await MiniPlayerSnapshot.run(snapshot) }
        } else if let snapshot = Self.snapshot, SettingsSnapshot.isRequested {
            Task { await SettingsSnapshot.run(snapshot) }
        } else if let snapshot = Self.snapshot, PreviewUpdates.isRequested {
            Task { await PreviewUpdates.runSnapshot(snapshot) }
        } else if let snapshot = Self.snapshot, InfoSnapshot.isRequested {
            Task { await InfoSnapshot.run(snapshot) }
        } else if let snapshot = Self.snapshot {
            Task { await Showcase.prepareSnapshot(); await WindowSnapshot.run(snapshot) }
        } else if Self.isSelfTest {
            Task { await SelfTest.run(source: PreviewSource.shared) }
        } else {
            NSApp.activate()
        }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { DockMenu.make(for: PreviewPlayer.shared.model) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { !MiniPlayerScene.showMainWindow() }

    /// La prueba automática cierra ventanas y, como en la app, no debe cerrarse todo con ellas.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !Self.isSelfTest }
}
