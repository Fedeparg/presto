import PrestoUI
import SwiftUI

/// La interfaz de Presto con datos inventados: sin red (salvo las carátulas), sin
/// cuenta y sin reproducción.
///
///     swift run UIPreview
///     PRESTO_SNAPSHOT=/tmp/inicio.png PRESTO_ROUTE=home PRESTO_APPEARANCE=dark swift run UIPreview
///     PRESTO_SELFTEST=1 swift run UIPreview
@main
struct UIPreviewApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var source = PreviewSource.shared
    @State private var player = PreviewPlayer.make()

    var body: some Scene {
        WindowGroup {
            RootView(
                source: source,
                initialRoute: AppDelegate.snapshot?.route ?? .home,
                player: player,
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
