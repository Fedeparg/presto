import AppKit
import PrestoUI

/// Cuenta lo que, al cambiar de canción, deja lo siguiente que se pinta a la espera del servidor de ventanas.
///
/// Cuando cambia algo de la ventana que guarda el servidor, como la zona por la que se arrastra, AppKit ata lo siguiente
/// que pinta la app a que él conteste. Al cambiar de canción de verdad puede tardar un segundo, y la ventana se queda
/// parada. Aquí no suena nada y contesta enseguida, así que el parón no se ve: se cuentan las veces que se ata, y las que
/// se recalcula la zona de arrastre, que es lo que lo provocaba.
@MainActor
enum DragRegionSelfTest {
    private static var resets = 0, ties = 0
    private static var player: PreviewPlayer { .shared }

    static func run() async {
        guard count() else { return SelfTest.skip("lo que espera al servidor de ventanas", "este macOS ya no tiene los métodos que se cuentan") }
        // Sin animaciones, las filas se quitan de otra manera.
        UIAutomation.disablesAnimations = false
        defer { UIAutomation.disablesAnimations = true }
        player.fillQueue(40)
        await SelfTest.pause(1000)
        await advance("sin haber abierto la cola")
        UIAutomation.toggleQueue()
        await advance("con la cola abierta")
        UIAutomation.toggleQueue()
        await advance("con la cola recién cerrada")
        // La letra pasa por debajo de la barra de título, y la de cada canción es una vista nueva: esa vez no se evita.
        player.lyrics.forced = .word
        UIAutomation.toggleLyrics()
        await advance("con la letra abierta", atMost: 1)
        UIAutomation.toggleLyrics()
        // Las barritas de «sonando» pasan de una fila a otra.
        for (name, route, track) in [("un álbum", Route.album(id: "3", library: false), 42), ("las canciones de la biblioteca", .librarySongs, 1)] {
            UIAutomation.open(route)
            await SelfTest.pause(1500)
            PreviewSource.shared.play(PreviewData.track(track), in: route)
            await advance("viendo \(name) que suena")
        }
        player.fillQueue(40)
        await MiniPlayerSelfTest.toggle()
        for (name, panel) in [("la cola", "queue"), ("la letra", "lyrics")] {
            if UIAutomation.miniPlayerPanel != panel { UIAutomation.toggleMiniPlayerPanel(panel) }
            await advance("con \(name) en el minirreproductor")
        }
        await MiniPlayerSelfTest.toggle()
    }

    /// - Parameter limit: cuántas veces se puede recalcular la zona de arrastre en cada cambio.
    private static func advance(_ name: String, atMost limit: Int = 0) async {
        await SelfTest.pause(1500)
        var each: [(resets: Int, ties: Int)] = []
        for _ in 0..<4 {
            (resets, ties) = (0, 0)
            player.model.actions.next?()
            await SelfTest.pause(1500)
            each.append((resets, ties))
        }
        let counts = each.map { "\($0.resets) y \($0.ties)" }.joined(separator: ", ")
        SelfTest.check(
            "\(name), pasar de canción \(limit == 0 ? "no recalcula la zona de arrastre ni ata nada al servidor" : "recalcula la zona de arrastre \(limit) vez como mucho, y no ata nada más al servidor") (\(counts))",
            // Cada recálculo manda cinco cosas.
            each.allSatisfy { $0.resets <= limit && $0.ties <= limit * 5 }
        )
    }

    /// Se cuelga de los dos métodos privados de AppKit que lo hacen. Solo aquí: la app no los toca. `false` si ya no están.
    private static func count() -> Bool {
        guard let server = NSClassFromString("NSCGSWindow") else { return false }
        return count(NSWindow.self, "_resetDragMargins") { resets += 1 } && count(server, "_entangleContextWithCommit") { ties += 1 }
    }

    private static func count(_ type: AnyClass, _ name: String, _ note: @escaping @MainActor () -> Void) -> Bool {
        let selector = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(type, selector) else { return false }
        typealias Call = @convention(c) (AnyObject, Selector) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Call.self)
        let counting: @convention(block) (AnyObject) -> Void = { target in
            if Thread.isMainThread { MainActor.assumeIsolated { note() } }
            original(target, selector)
        }
        method_setImplementation(method, imp_implementationWithBlock(counting))
        return true
    }
}
