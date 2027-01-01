import AppKit
import Metrics
import PrestoUI

/// Lo que pinta Presto al abrir y cerrar la letra y la cola, en una página ligera y en dos pesadas. `PRESTO_SELFTEST_ONLY=panel-paint`.
///
/// Con música sonando, el servidor de ventanas tarda unos 70 ms en recoger cada envío que va pegado a otro: una animación
/// de SwiftUI, que es un envío por fotograma, se queda en 14 por segundo. Aquí no suena nada y salen todos: por eso se
/// cuentan. `PRESTO_PANEL_PAINT=1` dice qué lleva cada uno, y `PRESTO_SELFTEST_SHOTS` guarda fotogramas de la animación.
@MainActor
enum PanelPaintSelfTest {
    private static var player: PreviewPlayer { .shared }
    private static let isVerbose = ProcessInfo.processInfo.environment["PRESTO_PANEL_PAINT"] == "1"
    private static let monitor = FrameMonitor()
    /// Solo algunas: `PRESTO_PANEL_PAGES=Álbumes,estrecha`.
    private static let pages = ProcessInfo.processInfo.environment["PRESTO_PANEL_PAGES"]?.components(separatedBy: ",") ?? ["Buscar", "Álbumes", "Álbum", "Inicio", "estrecha"]

    private struct Reading {
        /// Envíos en el segundo siguiente, y cuándo salieron el primero y el último.
        var paints: Int, first: Double, last: Double
        /// La vuelta más larga del hilo principal, y cuántas no caben en un fotograma de 60 Hz.
        var longest: Double, slow: Int
    }

    static func run() async {
        guard PaintCounter.shared.start() else { return SelfTest.skip("lo que se pinta al abrir un panel", "este macOS ya no tiene lo que se cuenta") }
        UIAutomation.disablesAnimations = false
        UIAutomation.isWindowVisible = true
        UIAutomation.isAppActive = true
        // Con algo sonando, la línea de progreso y la letra pintan por su cuenta.
        player.prepare(environment: ["PRESTO_PLAYER": "paused"])
        player.lyrics.forced = .word
        player.fillQueue(60)
        MotionSettings.shared.lowPowerOverride = true
        for (name, route) in [("Buscar", Route.search), ("Álbumes", .libraryAlbums), ("Álbum", .album(id: "3", library: false)), ("Inicio", .home)] where pages.contains(name) {
            if case .album = route { UIAutomation.open(route) } else { UIAutomation.select(section: route) }
            await SelfTest.pause(3000)
            await pair("\(name), la letra", UIAutomation.toggleLyrics)
            await pair("\(name), la cola", UIAutomation.toggleQueue)
            await pair("\(name), la pantalla completa", UIAutomation.toggleLyricsFullScreen)
        }
        // Aquí no caben las dos columnas: la barra lateral se pliega a la vez.
        guard pages.contains("estrecha") else { return }
        let frame = SelfTest.window.frame
        SelfTest.window.setFrame(NSRect(origin: frame.origin, size: CGSize(width: 900, height: frame.height)), display: true)
        UIAutomation.select(section: .libraryAlbums)
        await SelfTest.pause(2000)
        await pair("Ventana estrecha, la letra", UIAutomation.toggleLyrics)
        SelfTest.window.setFrame(frame, display: true)
        MotionSettings.shared.lowPowerOverride = nil
    }

    private static func pair(_ name: String, _ toggle: @escaping () -> Void) async {
        var opening: [Reading] = [], closing: [Reading] = []
        for round in 0..<4 {
            opening.append(await measure("\(name), abrir", isDescribed: round == 1, toggle))
            closing.append(await measure("\(name), cerrar", isDescribed: round == 1, toggle))
        }
        show("\(name), abrir", opening)
        show("\(name), cerrar", closing)
        if SelfTest.savesShots {
            for action in ["abrir", "cerrar"] { await shots("\(name)-\(action)", toggle) }
        }
    }

    private static func measure(_ name: String, isDescribed: Bool, _ toggle: () -> Void) async -> Reading {
        PaintCounter.shared.reset()
        BodyCount.reset()
        monitor.start(in: SelfTest.window)
        let start = FrameMonitor.now
        toggle()
        await SelfTest.pause(1000)
        monitor.stop()
        let paints = PaintCounter.shared.paints, turns = monitor.turns.filter { $0.end > start }.map(\.milliseconds)
        if isVerbose, isDescribed {
            PaintCounter.shared.describe(name)
            print("      [\(BodyCount.counts.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))]")
        }
        await SelfTest.pause(500)
        return Reading(paints: paints.count, first: paints.first?.time ?? -1, last: paints.last?.time ?? -1, longest: turns.max() ?? 0, slow: turns.count { $0 > 16.7 })
    }

    private static func show(_ name: String, _ readings: [Reading]) {
        func text(_ value: (Reading) -> Double) -> String { readings.map { "\(Int(value($0).rounded()))" }.joined(separator: " ") }
        print("  \(name): envíos [\(text { Double($0.paints) })], del ms [\(text(\.first))] al [\(text(\.last))]; vuelta más larga [\(text(\.longest))] ms, más de 16,7 [\(text { Double($0.slow) })]")
    }

    /// Una captura por apertura: tardan demasiado para hacer varias en una.
    private static func shots(_ name: String, _ toggle: () -> Void) async {
        let isClosing = name.hasSuffix("cerrar")
        for delay in [0, 60, 120, 180, 240, 300, 400, 600] {
            if isClosing { toggle(); await SelfTest.pause(900) }
            toggle()
            await SelfTest.pause(delay)
            SelfTest.shot("\(name)-\(delay)")
            await SelfTest.pause(900)
            if !isClosing { toggle(); await SelfTest.pause(900) }
        }
    }
}
