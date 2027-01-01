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
        UIAutomation.toggleLyricsFullScreen()
        UIAutomation.toggleLyrics()
        await SelfTest.pause(800)
    }

    private static func seek(to seconds: Double) { model.actions.seek?(seconds / (model.nowPlaying?.duration ?? 1)) }

    /// En pausa se quedan donde les toca: así se ven igual en cada captura.
    private static func look(_ place: String) async {
        for second in [0.5, 2, 4.5, 7, 8.6, 8.9, 9.3] {
            seek(to: second)
            await SelfTest.pause(700)
            SelfTest.shot("puntos-\(place)-\(second)")
        }
    }

    /// Mientras se llenan no pinta nadie: los lleva el servidor de ventanas.
    private static func cost() async {
        guard PaintCounter.shared.start() else { return }
        seek(to: 0.5)
        model.actions.togglePlayPause?()
        await SelfTest.pause(1500)
        BodyCount.reset()
        PaintCounter.shared.reset()
        await SelfTest.pause(5000)
        print("  cinco segundos de pausa instrumental: \(PaintCounter.shared.paints.count) envíos, \(BodyCount.counts)")
        PaintCounter.shared.describe("puntos")
        for shot in 0..<8 {
            await SelfTest.pause(shot == 0 ? 900 : 60)
            SelfTest.shot("puntos-final-\(shot)")
        }
        model.actions.togglePlayPause?()
        await SelfTest.pause(500)
    }
}
