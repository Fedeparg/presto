import AppKit
import PrestoUI

/// La letra del panel sobre un álbum con color: cómo se apaga hacia los bordes, en claro y en oscuro, y lo que cuesta mientras
/// suena. `PRESTO_SELFTEST_ONLY=lyrics-fade`.
@MainActor
enum LyricsFadeSelfTest {
    private static var player: PreviewPlayer { .shared }

    static func run() async {
        UIAutomation.isWindowVisible = true
        UIAutomation.isAppActive = true
        player.prepare(environment: ["PRESTO_PLAYER": "paused"])
        player.lyrics.forced = .word
        UIAutomation.open(.album(id: "3", library: false))
        UIAutomation.toggleLyrics()
        await SelfTest.pause(2000)
        LyricsSelfTest.seek(to: 74)
        let appearance = NSApp.appearance
        for (name, look) in [("claro", NSAppearance.Name.aqua), ("oscuro", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: look)
            await SelfTest.pause(1500)
            SelfTest.shot("letra-\(name)")
        }
        // El verso que suena sigue en su sitio con otras medidas.
        let frame = SelfTest.window.frame
        SelfTest.window.setFrame(NSRect(origin: frame.origin, size: CGSize(width: 760, height: 560)), display: true)
        await SelfTest.pause(1200)
        SelfTest.shot("letra-estrecha")
        SelfTest.window.setFrame(frame, display: true)
        UIAutomation.textSize = 200
        await SelfTest.pause(1500)
        SelfTest.shot("letra-200")
        // Los puntos, con el reloj de la canción en pausa.
        let frozen = stopped(in: SelfTest.window.contentView?.superview?.layer)
        SelfTest.check("al crecer la letra en pausa, nada se queda a medio mover (\(frozen.count) paradas)", !frozen.isEmpty && !frozen.contains { $0.animationKeys()?.contains { $0.hasPrefix("bounds") || $0 == "position" } == true })
        UIAutomation.textSize = 100
        await SelfTest.pause(1200)
        for second in [0.5, 2.25, 4] {
            LyricsSelfTest.seek(to: second)
            await SelfTest.pause(900)
            SelfTest.shot("puntos-\(second)")
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        await SelfTest.pause(1000)
        SelfTest.shot("puntos-claro")
        LyricsSelfTest.seek(to: 74)
        NSApp.appearance = appearance
        await SelfTest.pause(500)
        player.model.actions.togglePlayPause?()
        await SelfTest.pause(1000)
        if PaintCounter.shared.start() { PaintCounter.shared.reset() }
        print("  sonando, procesador: \(await LyricsSelfTest.processor(during: 15))")
        print("  sonando, envíos en 15 s: \(PaintCounter.shared.paints.count)")
        player.model.actions.togglePlayPause?()
        UIAutomation.toggleLyrics()
        await SelfTest.pause(600)
    }
    /// Las capas con el reloj parado, y lo que llevan dentro.
    private static func stopped(in layer: CALayer?, isInside: Bool = false) -> [CALayer] {
        guard let layer else { return [] }
        let isStopped = isInside || layer.speed == 0
        return (isStopped ? [layer] : []) + (layer.sublayers ?? []).flatMap { stopped(in: $0, isInside: isStopped) }
    }
}
