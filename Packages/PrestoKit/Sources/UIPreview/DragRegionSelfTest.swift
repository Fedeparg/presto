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
    /// Quién la recalculó la primera vez de cada cuenta: suelto no se repite, y sin esto no se sabe de dónde sale.
    private static var origin: [String] = []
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
        // La letra pasa por debajo de la barra de título. Por sílabas, por líneas y sin tiempos; y de la que tiene a la que no.
        UIAutomation.toggleLyrics()
        for (name, kind) in [("la letra", PreviewLyrics.Kind.word), ("la letra sin tiempos", .static), ("la letra de unas sí y otras no", nil)] {
            player.lyrics.forced = kind
            await advance("con \(name) abierta")
        }
        player.lyrics.forced = .word
        UIAutomation.toggleLyricsFullScreen()
        await advance("con la letra a pantalla completa")
        UIAutomation.toggleLyricsFullScreen()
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
        await librarySync()
    }

    /// El aviso de la primera lectura de la biblioteca cambia con cada página leída, y puede caer al cambiar de canción.
    private static func librarySync() async {
        let model = PreviewFirstRun.shared.model!
        defer { model.sync = nil }
        model.sync = .reading(.albums, completed: 0, total: 312)
        let steps: [LibrarySyncStatus] = [
            .reading(.albums, completed: 100, total: 312), .reading(.playlists, completed: 7, total: 48),
            .reading(.songs, completed: 100, total: 3050), .reading(.songs, completed: 1200, total: 3050),
        ]
        var left = steps[...]
        await count("leyendo la biblioteca por primera vez, cada página leída") { model.sync = left.popFirst() }
    }

    private static func advance(_ name: String) async {
        await count("\(name), pasar de canción") { player.model.actions.next?() }
    }

    private static func count(_ name: String, _ change: () -> Void) async {
        await SelfTest.pause(1500)
        origin = []
        var each: [(resets: Int, ties: Int)] = []
        for _ in 0..<4 {
            (resets, ties) = (0, 0)
            change()
            await SelfTest.pause(1500)
            each.append((resets, ties))
        }
        let counts = each.map { "\($0.resets) y \($0.ties)" }.joined(separator: ", ")
        SelfTest.check(
            "\(name) no recalcula la zona de arrastre ni ata nada al servidor (\(counts))",
            each.allSatisfy { $0.resets == 0 && $0.ties == 0 }
        )
        for line in origin { print("    \(line)") }
    }

    /// Se cuelga de los dos métodos privados de AppKit que lo hacen. Solo aquí: la app no los toca. `false` si ya no están.
    private static func count() -> Bool {
        guard let server = NSClassFromString("NSCGSWindow") else { return false }
        return count(NSWindow.self, "_resetDragMargins") {
            resets += 1
            if origin.isEmpty { origin = Thread.callStackSymbols.dropFirst(4).prefix(40).map { $0.split(separator: " ", maxSplits: 3).dropFirst().joined(separator: " ") } }
        } && count(server, "_entangleContextWithCommit") { ties += 1 }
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
