import AppKit
import Metrics
import PrestoUI
import SwiftUI

/// La ventana de Presto. La app solo tiene que devolverla desde su `body`.
public struct PrestoScene: Scene {
    public init() {}

    public var body: some Scene {
        Window("Presto", id: MiniPlayerScene.mainWindowID) {
            FirstRunGate(model: AppEnvironment.shared.firstRun) {
                RootView(
                    source: AppEnvironment.shared.pages,
                    initialRoute: LaunchOptions.current.route ?? .home,
                    player: AppEnvironment.shared.player.bar,
                    search: AppEnvironment.shared.search,
                    updates: AppEnvironment.shared.updates.model,
                    showsDebugPanel: LaunchOptions.current.showsDebugPanel
                )
            }
            .onAppear { AppBootstrap.markWindowVisible() }
            .opensVideos(of: AppEnvironment.shared.videos.video)
        }
        .defaultSize(width: 1326, height: 826)
        // Sin esto, si la última vez se cerró la ventana antes de salir, la app arranca sin ventana.
        .defaultLaunchBehavior(.presented)
        // Como en Música: ⌘0 trae la ventana de vuelta si se ha cerrado.
        .keyboardShortcut("0", modifiers: .command)
        .commands { PrestoCommands(settings: AppEnvironment.shared.settings, updates: AppEnvironment.shared.updates.model) }
        MiniPlayerScene(player: AppEnvironment.shared.player.bar)
        NowPlayingScene(player: AppEnvironment.shared.player.bar)
        DebugPanelScene()
        VideoScene(video: AppEnvironment.shared.videos.video)
        PrestoSettingsScene(model: AppEnvironment.shared.settings)
        UpdateScene(model: AppEnvironment.shared.updates.model)
    }
}

/// Lo que se le pide a la app desde fuera al abrirla, por variables de entorno.
///
/// Es solo para desarrollar y medir. En la compilación de publicación (`PRESTO_PUBLICA`) no se lee ninguna:
/// cualquier proceso del Mac puede abrir una app con las variables que quiera, y estas escriben en la cuenta,
/// reproducen música y sobrescriben archivos con el permiso que el usuario le dio a Presto.
@MainActor
struct LaunchOptions {
    static let current = LaunchOptions(environment: ProcessInfo.processInfo.environment)

    /// `PRESTO_ROUTE=library-albums`: sección con la que se abre.
    let route: Route?
    /// `PRESTO_DEBUG_PANEL=1`: abrir con el panel de rendimiento.
    let showsDebugPanel: Bool
#if !PRESTO_PUBLICA
    /// `PRESTO_SNAPSHOT=/ruta.png`: abrir, guardar una captura de la ventana y salir.
    let snapshot: SnapshotRequest?
    /// `PRESTO_MEASURE=/ruta.json`: recorrer el guion de medición, guardar las cifras y salir.
    let measureOutput: URL?
    /// Con `PRESTO_PLAYBACK_CHECK=/ruta.json`, reproduce unos segundos, mide y sale.
    let playbackCheckOutput: URL?
    /// Con `PRESTO_EDIT_CHECK=/ruta.json` y la edición activada, prueba la edición contra la
    /// cuenta con cosas de prueba, lo deshace todo y sale.
    let editCheckOutput: URL?
    /// Con `PRESTO_API_PROBE=/ruta.json`, prueba llamadas de la API que la app aún no usa, lo deshace todo y sale.
    let apiProbeOutput: URL?
    /// Con `PRESTO_MOTION_CHECK=/ruta.json` y `PRESTO_ROUTE`, mide las carátulas animadas de esa página y sale.
    let motionCheckOutput: URL?
    /// Con `PRESTO_VIDEO_CHECK=/ruta.json`, abre un videoclip sin sonido, mide y sale.
    let videoCheck: VideoCheck.Options?
    /// Con `PRESTO_QUEUE_CHECK=/ruta.json` y `PRESTO_QUEUE_STEPS`, recorre una cola de verdad en silencio y sale.
    let queueCheck: QueueCheck.Options?
    /// `PRESTO_UPDATE_CHECK=<port>`: updates itself from a server on this Mac, and quits. With a copy of the app, never with the one in use.
    let updateCheckPort: UInt16?
    /// With `PRESTO_UPDATE_REOPEN=1`, as “Install and Reopen” does. Otherwise, as “Install When I Quit”.
    let updateCheckReopens: Bool
#endif

    init(environment: [String: String]) {
#if PRESTO_PUBLICA
        route = nil
        showsDebugPanel = false
#else
        snapshot = SnapshotRequest(environment: environment)
        route = snapshot?.route ?? environment["PRESTO_ROUTE"].flatMap(Route.init(name:))
        showsDebugPanel = snapshot?.showsDebugPanel ?? (environment["PRESTO_DEBUG_PANEL"] == "1")
        measureOutput = environment["PRESTO_MEASURE"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        playbackCheckOutput = environment["PRESTO_PLAYBACK_CHECK"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        editCheckOutput = environment["PRESTO_EDIT_CHECK"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        apiProbeOutput = environment["PRESTO_API_PROBE"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        motionCheckOutput = environment["PRESTO_MOTION_CHECK"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
        videoCheck = VideoCheck.Options(environment: environment)
        queueCheck = QueueCheck.Options(environment: environment)
        updateCheckPort = UpdateCoordinator.checkPort(environment)
        updateCheckReopens = environment["PRESTO_UPDATE_REOPEN"] == "1"
#endif
    }

    /// Las comprobaciones de vídeo no deben entrar en el historial de la cuenta.
    var recordsVideoHistory: Bool {
#if PRESTO_PUBLICA
        true
#else
        videoCheck == nil
#endif
    }
}

/// Ciclo de vida de la app.
@MainActor
public final class PrestoAppDelegate: NSObject, NSApplicationDelegate {
    public func applicationWillFinishLaunching(_ notification: Notification) { ClickOrder.keep(); PlayerKeyGuard.shared.start() }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        AppBootstrap.watchFirstContent()
#if !PRESTO_PUBLICA
        runRequestedMode()
#endif
    }

#if !PRESTO_PUBLICA
    /// El modo de prueba o de medida que se haya pedido al abrir la app, si se ha pedido alguno.
    private func runRequestedMode() {
        let options = LaunchOptions.current
        guard options.snapshot != nil || options.measureOutput != nil || options.playbackCheckOutput != nil || options.editCheckOutput != nil || options.apiProbeOutput != nil || options.motionCheckOutput != nil || options.videoCheck != nil || options.queueCheck != nil || options.updateCheckPort != nil else { return }
        // Con la pantalla bloqueada el sistema lanza la app sin ventana. Pedirle que «se reabra»
        // es lo mismo que hace un clic en su icono del Dock.
        if ScreenLock.isLocked { Self.reopen() }
        if let snapshot = options.snapshot {
            Task { await WindowSnapshot.run(snapshot) }
        } else if let output = options.measureOutput {
            MainThreadProfiler.startIfRequested()
            Task { await MeasureRun.run(output: output) }
        } else if let output = options.playbackCheckOutput {
            Task { await PlaybackCheck.run(output: output) }
        } else if let output = options.editCheckOutput {
            Task { await EditCheck.run(output: output) }
        } else if let output = options.apiProbeOutput {
            Task { await APIProbe.run(output: output) }
        } else if let output = options.motionCheckOutput {
            Task { await MotionCheck.run(output: output) }
        } else if let check = options.videoCheck {
            Task { await VideoCheck.run(check) }
        } else if let check = options.queueCheck {
            Task { await QueueCheck.run(check) }
        } else if options.updateCheckPort != nil {
            AppEnvironment.shared.updates.installUnattended(options.updateCheckReopens ? .now : .whenQuitting)
        }
    }

    private static func reopen() {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
            targetDescriptor: .currentProcess(), returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID)
        )
        _ = try? event.sendEvent(options: .noReply, timeout: 1)
    }
#endif

    /// Lo que se acaba de marcar, añadir o quitar se guarda y se envía sin esperarlo: si aún no ha salido, se espera antes de
    /// cerrar. Poco, que sin red no va a salir.
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let editor = AppEnvironment.shared.pages.editor, updates = AppEnvironment.shared.updates
        guard editor?.isBusy == true || updates.installsWhenQuitting else { return .terminateNow }
        Task {
            await editor?.idle(atMost: .seconds(3))
            await updates.prepareToQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    public func applicationWillTerminate(_ notification: Notification) {
        AppEnvironment.shared.library.stop()
        // Lo último que se cambió (ancho de la barra lateral, tienda) aún puede estar solo en memoria.
        try? AppEnvironment.shared.store.flushBlocking()
        // The last thing: from here on, what is read from the app's folder is from the new version.
        AppEnvironment.shared.updates.installBeforeExit()
    }

    /// El reproductor del menú del Dock. Las pruebas ponen uno de mentira.
    var dockPlayer: @MainActor () -> PlayerBarModel = { AppEnvironment.shared.player.bar }

    /// Lo que suena y sus botones, en el icono del Dock.
    public func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { DockMenu.make(for: dockPlayer()) }

    /// Como en Música: cerrar la ventana no cierra la app ni para lo que suena.
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { !MiniPlayerScene.showMainWindow() }
}
