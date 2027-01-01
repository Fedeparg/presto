import AppKit
import PrestoUI

/// Captura de la ventana del minirreproductor, sin abrir la principal.
///
///     PRESTO_SNAPSHOT=/tmp/mini.png PRESTO_MINI=1 PRESTO_MINI_HOVER=1 swift run UIPreview
///
/// - `PRESTO_MINI_HOVER=1`: con los controles a la vista, como con el ratón encima.
/// - `PRESTO_MINI_PANEL`: `queue` o `lyrics`.
/// - `PRESTO_MINI_VOLUME=1`: con el deslizador de volumen abierto.
/// - `PRESTO_MINI_COVER`: otra carátula. Un número, la de ese disco; `white` o `black`, lisa. Con `PRESTO_PREVIEW_ARTWORK=generated`.
/// - `PRESTO_MINI_TITLE=long`: un título y un artista que no caben.
/// - `PRESTO_APPEARANCE` y `PRESTO_PLAYER`, como siempre.
/// - Argumentos `-miniPlayer.hidesArtwork YES` (tamaño pequeño) y `-textSizePercent 200`.
@MainActor
enum MiniPlayerSnapshot {
    private static let environment = ProcessInfo.processInfo.environment
    static let isRequested = environment["PRESTO_MINI"] == "1"

    /// Antes de crear la ventana.
    static func prepare() {
        UIAutomation.simulatesHover = environment["PRESTO_MINI_HOVER"] == "1"
        let model = PreviewPlayer.shared.model
        UIAutomation.standInForMainWindow(source: PreviewSource.shared, player: model)
        if let cover = environment["PRESTO_MINI_COVER"] {
            model.nowPlaying?.artwork = GeneratedArtwork.spec(cover == "white" ? .blank(100) : cover == "black" ? .blank(0) : .cover(Int(cover) ?? 0))
        }
        if environment["PRESTO_MINI_TITLE"] == "long" {
            model.nowPlaying?.title = "Una canción con un título que no cabe de ninguna manera"
            model.nowPlaying?.artist = "Alguien y sus amigos de toda la vida"
        }
    }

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
