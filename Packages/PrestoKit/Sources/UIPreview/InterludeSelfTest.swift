import AppKit
import Metrics
import PrestoUI

/// Los tres puntos de la introducción, de 9 segundos, en los tres sitios donde sale la letra. `PRESTO_SELFTEST_ONLY=interlude`.
@MainActor
enum InterludeSelfTest {
    private static var player: PreviewPlayer { .shared }
    private static var model: PlayerBarModel { player.model }

    static func run() async {
        UIAutomation.isWindowVisible = true
        UIAutomation.isAppActive = true
        player.prepare(environment: ["PRESTO_PLAYER": "paused"])
        player.lyrics.forced = .word
        UIAutomation.toggleLyrics()
        await SelfTest.pause(2000)
        await look("panel")
        await cost()
        UIAutomation.toggleLyricsFullScreen()
        await SelfTest.pause(1500)
        await look("completa")
        await ending("completa")
        UIAutomation.toggleLyricsFullScreen()
        UIAutomation.toggleLyrics()
        await SelfTest.pause(800)
        await MiniPlayerSelfTest.toggle()
        await SelfTest.pause(900)
        mini = NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.hasPrefix(MiniPlayerScene.id) == true }
        guard mini != nil else { return SelfTest.check("se abre el minirreproductor", false) }
        if UIAutomation.miniPlayerPanel != "lyrics" { UIAutomation.toggleMiniPlayerPanel("lyrics") }
        await SelfTest.pause(1500)
        await look("mini")
        await ending("mini")
        UIAutomation.toggleMiniPlayerPanel("lyrics")
        await MiniPlayerSelfTest.toggle()
    }

    /// La ventana de las capturas: la principal si no hay otra.
    private static var mini: NSWindow?

    /// En pausa se quedan donde les toca: así se ven igual en cada captura.
    private static func look(_ place: String) async {
        for second in [0.5, 2, 4.5, 7, 8.6, 8.9, 9.3] {
            LyricsSelfTest.seek(to: second)
            await SelfTest.pause(700)
            SelfTest.shot("puntos-\(place)-\(second)", of: mini)
        }
    }

    /// Sonando: crecen, se encogen y se van con el verso.
    private static func ending(_ place: String) async {
        LyricsSelfTest.seek(to: 7.5)
        if model.nowPlaying?.isPlaying != true { model.actions.togglePlayPause?() }
        await SelfTest.pause(600)
        for shot in 0..<16 {
            await SelfTest.pause(20)
            SelfTest.shot("puntos-\(place)-final-\(shot)", of: mini)
        }
        model.actions.togglePlayPause?()
        await SelfTest.pause(500)
    }

    /// Mientras se llenan no pinta nadie: los lleva el servidor de ventanas.
    private static func cost() async {
        guard PaintCounter.shared.start() else { return }
        LyricsSelfTest.seek(to: 0.5)
        model.actions.togglePlayPause?()
        await SelfTest.pause(500)
        BodyCount.reset()
        PaintCounter.shared.reset()
        await SelfTest.pause(5000)
        print("  cinco segundos de pausa instrumental: \(PaintCounter.shared.paints.count) envíos, \(BodyCount.counts)")
        PaintCounter.shared.describe("puntos")
        model.actions.togglePlayPause?()
        await SelfTest.pause(500)
        await ending("panel")
    }
}
