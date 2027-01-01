import AppKit
import PrestoUI

/// «Ahora suena» sube desde abajo y baja por donde vino, sin enseñar antes cómo queda. `PRESTO_SELFTEST_ONLY=now-playing`.
///
/// Con ⌘, en su propia ventana.
///
/// Se mira en capturas seguidas de la ventana, que es lo que se ve: hasta qué fila sigue igual que antes de abrirla, o que
/// después de cerrarla. Con `PRESTO_SELFTEST_SHOTS` se guardan todas.
@MainActor
enum NowPlayingSelfTest {
    private struct Shot: Sendable {
        /// Segundos desde la orden.
        let at: Double
        let image: CGImage
    }

    private static var latencies: [String: [Double]] = [:]

    static func run() async {
        UIAutomation.disablesAnimations = false
        UIAutomation.isWindowVisible = true
        UIAutomation.isAppActive = true
        defer { UIAutomation.isAppActive = nil }
        // Con algo sonando, la línea de progreso cambia entre captura y captura.
        PreviewPlayer.shared.prepare(environment: ["PRESTO_PLAYER": "paused"])
        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(2500)
        await hovering()
        await ownWindow()
        for (name, panel) in [("la página", nil), ("con el panel de la letra", UIAutomation.toggleLyrics), ("con la cola", UIAutomation.toggleQueue)] as [(String, (() -> Void)?)] {
            panel?()
            await SelfTest.pause(1200)
            for round in 0..<3 {
                check(await record(UIAutomation.toggleLyricsFullScreen), isOpening: true, "\(name), abrir", round)
                check(await record(UIAutomation.toggleLyricsFullScreen), isOpening: false, "\(name), cerrar", round)
            }
            panel?()
            await SelfTest.pause(900)
        }
        for (name, times) in latencies.sorted(by: { $0.key < $1.key }) { print("  de la orden al primer movimiento, \(name): \(times.map { "\(Int($0 * 1000))" }.joined(separator: " ")) ms") }
        await justOpened()
        await turningAround()
    }

    private static var own: NSWindow? { NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.hasPrefix(NowPlayingScene.id) == true } }

    /// El centro de la carátula de la cápsula, contado desde arriba. Con otra app a pantalla completa el sistema no da la ventana
    /// a la accesibilidad, y entonces va por su sitio en un álbum, con la ventana de las pruebas.
    static func coverCenter() -> CGPoint? {
        let elements = SelfTest.accessibleElements()
        guard !elements.isEmpty else {
            SelfTest.skip("la carátula dice adónde lleva", "el sistema no da la ventana a la accesibilidad")
            return CGPoint(x: 639, y: 779)
        }
        let cover = elements.first { $0.role == kAXButtonRole && ["Now Playing", "Ahora suena"].contains($0.label) }
        SelfTest.check("la carátula de la barra es un botón que dice adónde lleva", cover != nil)
        return cover.map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }
    }

    /// ⌘ sobre la carátula: el símbolo cambia sin mover el ratón, y el clic abre una ventana aparte.
    private static func ownWindow() async {
        guard let cover = coverCenter() else { return }
        let (x, y) = (cover.x, cover.y)
        SelfTest.point(x: x, y: y)
        await SelfTest.pause(500)
        for isDown in [true, false, true] {
            press(isDown)
            await SelfTest.pause(400)
            SelfTest.shot("raton-\(isDown ? "con" : "sin")-comando")
        }
        press(false)
        SelfTest.check("cerrada, no hay ventana ni nada vivo", own == nil && !UIAutomation.isNowPlayingWindowAlive)
        let start = CACurrentMediaTime()
        SelfTest.click(x: x, y: y, modifiers: .command)
        while own == nil, CACurrentMediaTime() < start + 3 { await SelfTest.pause(5) }
        print("  del ⌘ clic a la ventana: \(Int((CACurrentMediaTime() - start) * 1000)) ms")
        await SelfTest.pause(1200)
        guard let window = own else { return SelfTest.check("⌘ clic abre la ventana de «Ahora suena»", false) }
        SelfTest.check("⌘ clic abre la ventana de «Ahora suena», y la principal se queda como está", !UIAutomation.isLyricsFullScreen && SelfTest.window.isVisible)
        SelfTest.check("nace con su medida (\(window.frame.size))", window.frame.size == CGSize(width: 1100, height: 700))
        SelfTest.shot("ventana-letra", of: window)
        UIAutomation.showInNowPlayingWindow(queue: true)
        await SelfTest.pause(700)
        SelfTest.shot("ventana-cola", of: window)
        SelfTest.shot("principal-al-lado")
        SelfTest.click(x: x, y: y, modifiers: .command)
        await SelfTest.pause(700)
        SelfTest.check("otro ⌘ clic no abre otra", NSApp.windows.count { $0.isVisible && $0.identifier?.rawValue.hasPrefix(NowPlayingScene.id) == true } == 1)
        window.setContentSize(CGSize(width: 820, height: 520))
        await SelfTest.pause(700)
        SelfTest.shot("ventana-pequena", of: window)
        let size = window.frame.size
        window.performClose(nil)
        await SelfTest.pause(900)
        SelfTest.check("al cerrarla no queda nada vivo", own == nil && !UIAutomation.isNowPlayingWindowAlive)
        SelfTest.click(x: x, y: y, modifiers: .command)
        await SelfTest.pause(1200)
        SelfTest.check("vuelve con la medida que se le dio (\(own?.frame.size ?? .zero), era \(size))", own?.frame.size == size)
        own?.performClose(nil)
        await SelfTest.pause(500)
    }

    private static func press(_ isDown: Bool) {
        guard let event = NSEvent.keyEvent(
            with: .flagsChanged, location: .zero, modifierFlags: isDown ? .command : [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: SelfTest.window.windowNumber,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55
        ) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// Desde la carátula de la cápsula, con el ratón encima.
    private static func hovering() async {
        guard let cover = coverCenter() else { return }
        SelfTest.shot("raton-fuera")
        SelfTest.point(x: cover.x, y: cover.y)
        await SelfTest.pause(500)
        SelfTest.shot("raton-encima")
        SelfTest.click(x: cover.x, y: cover.y)
        await SelfTest.pause(900)
        SelfTest.check("pulsarla abre «Ahora suena»", UIAutomation.isLyricsFullScreen)
        UIAutomation.toggleLyricsFullScreen()
        await SelfTest.pause(900)
    }

    /// Los botones de una página llegan a la barra después que ella: con la hoja subiendo, y con la hoja bajando.
    private static func justOpened() async {
        for (round, id) in ["5", "3", "5"].enumerated() {
            let rising = await record {
                UIAutomation.open(.album(id: id, library: false))
                UIAutomation.toggleLyricsFullScreen()
            }
            save(rising, "recién abierta, subiendo-\(round)")
            if let end = rising.last.map({ Rows($0.image) }), let open { SelfTest.check("con la página recién abierta, los controles de arriba quedan en su sitio", end.edge(against: open) > 60) }
            let falling = await record { UIAutomation.open(.album(id: id == "5" ? "3" : "5", library: false)) }
            save(falling, "recién abierta, bajando-\(round)")
            await SelfTest.pause(900)
            guard let end = falling.last.map({ Rows($0.image) }), let later = WindowSnapshot.quickImage(windowNumber: SelfTest.window.windowNumber).map(Rows.init) else { return SelfTest.skip("abrir una página desde «Ahora suena»", "el sistema no da capturas") }
            SelfTest.check("abrir una página desde «Ahora suena» lo baja, y la barra queda como va a estar", !UIAutomation.isLyricsFullScreen && end.edge(against: later) > 60)
        }
    }

    /// A medio camino, otra vez: vuelve desde donde está.
    private static func turningAround() async {
        guard let before = WindowSnapshot.quickImage(windowNumber: SelfTest.window.windowNumber).map(Rows.init) else { return SelfTest.skip("cambiar de idea a medio camino", "el sistema no da capturas") }
        let shots = await record {
            UIAutomation.toggleLyricsFullScreen()
            Task {
                await SelfTest.pause(130)
                UIAutomation.toggleLyricsFullScreen()
            }
        }
        save(shots, "media-vuelta")
        let edges = shots.map { Rows($0.image).edge(against: before) }
        let highest = edges.min() ?? 0
        let turn = edges.firstIndex(of: highest) ?? 0
        print("  media vuelta: \(edges)")
        SelfTest.check("a medio camino vuelve sin llegar arriba ni saltar (\(highest) de \(before.height))", highest > 0 && highest < before.height && isSorted(edges[...turn].reversed()) && isSorted(Array(edges[turn...])) && edges.last == before.height)
    }

    /// Cómo queda abierta la primera vez, sin ningún panel.
    private static var open: Rows?

    private static func check(_ shots: [Shot], isOpening: Bool, _ name: String, _ round: Int) {
        save(shots, "\(name)-\(round)")
        // Lo que había al abrir, y lo que queda al cerrar: por encima del borde de la hoja, nada puede ser distinto.
        guard let page = (isOpening ? shots.first : shots.last).map({ Rows($0.image) }) else { return SelfTest.skip(name, "el sistema no da capturas") }
        let edges = shots.map { Rows($0.image).edge(against: page) }
        let starts = isOpening ? page.height : 0
        SelfTest.check("\(name): la hoja va de un borde al otro sin saltos ni nada suelto", isSorted(isOpening ? edges.reversed() : edges) && edges.first == starts && edges.last == page.height - starts)
        if edges.last != page.height - starts || !isSorted(isOpening ? edges.reversed() : edges) { print("    \(zip(shots, edges).map { "\(Int($0.at * 1000)):\($1)" }.joined(separator: " "))") }
        if let moved = zip(shots, edges).first(where: { $1 != starts })?.0 { latencies[name, default: []].append(moved.at) }
        guard isOpening, let end = shots.last.map({ Rows($0.image) }) else { return }
        // Con un panel debajo o sin él, arriba queda lo mismo: el volumen no se corre.
        if let open { SelfTest.check("\(name): los controles de arriba quedan en su sitio", end.edge(against: open) > 60) } else { open = end }
        guard let arrived = shots.first(where: { $0.at > 0.8 }), let last = shots.last else { return }
        // Al llegar, sus controles pasan de la hoja a la barra de título.
        SelfTest.check("\(name): al llegar no cambia nada de la barra de título", Rows(arrived.image).edge(against: Rows(last.image)) > 60)
    }

    private static func isSorted(_ edges: [Int]) -> Bool { zip(edges, edges.dropFirst()).allSatisfy { $0 <= $1 + 1 } }

    private static func save(_ shots: [Shot], _ name: String) {
        guard SelfTest.savesShots else { return }
        for shot in shots {
            if let data = NSBitmapImageRep(cgImage: shot.image).representation(using: .png, properties: [:]) { SelfTest.save(data, as: "\(name)-\(String(format: "%04d", Int(shot.at * 1000)))") }
        }
    }

    /// Capturas sin parar desde la orden.
    private static func record(_ order: () -> Void) async -> [Shot] {
        let number = SelfTest.window.windowNumber
        let first = WindowSnapshot.quickImage(windowNumber: number)
        let start = CACurrentMediaTime()
        let shots = Task.detached(priority: .userInitiated) {
            var shots: [Shot] = first.map { [Shot(at: 0, image: $0)] } ?? []
            while CACurrentMediaTime() < start + 1 {
                if let image = WindowSnapshot.quickImage(windowNumber: number) { shots.append(Shot(at: CACurrentMediaTime() - start, image: image)) }
            }
            return shots
        }
        order()
        let result = await shots.value
        await SelfTest.pause(400)
        return result
    }

    /// Los píxeles de una captura, para compararla con otra por filas.
    private struct Rows {
        let width: Int, height: Int
        private let pixels: [UInt8]

        init(_ image: CGImage) {
            let width = image.width, height = image.height
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            pixels.withUnsafeMutableBytes { buffer in
                CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                    .draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            (self.width, self.height, self.pixels) = (width, height, pixels)
        }

        /// La primera fila distinta, desde arriba. Una lo es si cambia uno de cada diez puntos, o veinte seguidos: un botón.
        func edge(against other: Rows) -> Int {
            guard width == other.width, height == other.height else { return -1 }
            return pixels.withUnsafeBufferPointer { mine in
                return other.pixels.withUnsafeBufferPointer { its in
                    for y in 0..<height {
                        let row = y * width * 4
                        // Casi todas son iguales del todo.
                        if memcmp(mine.baseAddress! + row, its.baseAddress! + row, width * 4) == 0 { continue }
                        var changed = 0, run = 0
                        for at in stride(from: row, to: row + width * 4, by: 4) {
                            let isSame = abs(Int(mine[at]) - Int(its[at])) <= 12 && abs(Int(mine[at + 1]) - Int(its[at + 1])) <= 12 && abs(Int(mine[at + 2]) - Int(its[at + 2])) <= 12
                            if isSame { run = 0 } else { (changed, run) = (changed + 1, run + 1) }
                            if run >= 20 || changed * 10 > width { return y }
                        }
                    }
                    return height
                }
            }
        }
    }
}
