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
/// canciones hay a continuación.
@main
struct UIPreviewApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var source = PreviewSource.shared
    @State private var player = PreviewPlayer.shared.model

    var body: some Scene {
        WindowGroup {
            RootView(
                source: source,
                initialRoute: AppDelegate.snapshot?.route ?? .home,
                player: player,
                search: PreviewSearch.shared,
                showsDebugPanel: AppDelegate.snapshot?.showsDebugPanel ?? false
            )
        }
        .defaultSize(width: 1326, height: 826)
        .commands { PrestoCommands() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let snapshot = SnapshotRequest()
    static let isSelfTest = ProcessInfo.processInfo.environment["PRESTO_SELFTEST"] == "1"

    func applicationWillFinishLaunching(_ notification: Notification) {
        ArtworkPipeline.configure()
        UIAutomation.acceptsGesturesWhileInactive = Self.isSelfTest
        PreviewPlayer.shared.prepare(environment: ProcessInfo.processInfo.environment)
        if Self.isSelfTest { SidebarSelfTest.prepare() }
        if Self.snapshot != nil || Self.isSelfTest {
            // Ancho de la barra lateral y tamaño de ventana siempre iguales.
            for key in UserDefaults.standard.dictionaryRepresentation().keys where key.contains("PrestoUI.RootView") {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        // Es un ejecutable suelto, sin paquete .app: hay que pedir ventana y menús. En los
        // modos sin interacción no aparece en el Dock ni quita el foco a nadie.
        NSApp.setActivationPolicy(Self.snapshot == nil ? .regular : .accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainThreadProfiler.startIfRequested()
        if let snapshot = Self.snapshot {
            Task { await WindowSnapshot.run(snapshot) }
        } else if Self.isSelfTest {
            Task { await SelfTest.run(source: PreviewSource.shared) }
        } else {
            NSApp.activate()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
