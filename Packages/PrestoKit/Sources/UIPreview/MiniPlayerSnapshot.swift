import AppKit
import PrestoUI

/// Captura de la ventana del minirreproductor, sin abrir la principal.
///
///     PRESTO_SNAPSHOT=/tmp/mini.png PRESTO_MINI=1 PRESTO_MINI_HOVER=1 swift run UIPreview
///
/// - `PRESTO_MINI_HOVER=1`: con los controles a la vista, como con el ratón encima.
/// - `PRESTO_MINI_PANEL`: `queue` o `lyrics`.
/// - `PRESTO_MINI_VOLUME=1`: con el deslizador de volumen abierto.
/// - `PRESTO_APPEARANCE` y `PRESTO_PLAYER`, como siempre.
/// - Argumentos `-miniPlayer.hidesArtwork YES` (tamaño pequeño) y `-textSizePercent 200`.
@MainActor
enum MiniPlayerSnapshot {
    private static let environment = ProcessInfo.processInfo.environment
    static let isRequested = environment["PRESTO_MINI"] == "1"

    /// Antes de crear la ventana.
    static func prepare() { UIAutomation.simulatesHover = environment["PRESTO_MINI_HOVER"] == "1" }

    static func run(_ request: SnapshotRequest) async -> Never {
        if let isDark = request.isDark { NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua) }
        while !UIAutomation.isMiniPlayerOpen { try? await Task.sleep(for: .milliseconds(25)) }
        if let panel = environment["PRESTO_MINI_PANEL"] { UIAutomation.toggleMiniPlayerPanel(panel) }
        if environment["PRESTO_MINI_VOLUME"] == "1" { UIAutomation.toggleMiniPlayerVolume() }
        if Showcase.isOn { Showcase.paintAsActive() }
        await UIAutomation.waitForArtwork()
        try? await Task.sleep(for: .milliseconds(600))
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }), let png = try? WindowSnapshot.png(of: window) else { exit(1) }
        do { try png.write(to: request.file) } catch { exit(1) }
        print("\(request.file.lastPathComponent): \(Int(window.frame.width))×\(Int(window.frame.height))")
        exit(0)
    }
}
