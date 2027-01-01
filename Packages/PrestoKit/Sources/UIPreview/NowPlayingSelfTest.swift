import AppKit
import PrestoUI

/// «Ahora suena» sube desde abajo y baja por donde vino, sin enseñar antes cómo queda. `PRESTO_SELFTEST_ONLY=now-playing`.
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
        await turningAround()
    }

    /// Desde la carátula de la cápsula, con el ratón encima.
    private static func hovering() async {
        let names = ["Now Playing", "Ahora suena"]
        let elements = SelfTest.accessibleElements()
        guard !elements.isEmpty else { return SelfTest.skip("la carátula de la barra", "el sistema no da la ventana a la accesibilidad") }
        guard let cover = elements.first(where: { $0.role == kAXButtonRole && names.contains($0.label) }) else {
            return SelfTest.check("la carátula de la barra es un botón que dice adónde lleva", false)
        }
        SelfTest.shot("raton-fuera")
        SelfTest.point(x: cover.frame.midX, y: cover.frame.midY)
        await SelfTest.pause(500)
        SelfTest.shot("raton-encima")
        SelfTest.click(x: cover.frame.midX, y: cover.frame.midY)
        await SelfTest.pause(900)
        SelfTest.check("pulsarla abre «Ahora suena»", UIAutomation.isLyricsFullScreen)
        UIAutomation.toggleLyricsFullScreen()
        await SelfTest.pause(900)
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

    private static func check(_ shots: [Shot], isOpening: Bool, _ name: String, _ round: Int) {
        save(shots, "\(name)-\(round)")
        // Lo que había al abrir, y lo que queda al cerrar: por encima del borde de la hoja, nada puede ser distinto.
        guard let page = (isOpening ? shots.first : shots.last).map({ Rows($0.image) }) else { return SelfTest.skip(name, "el sistema no da capturas") }
        let edges = shots.map { Rows($0.image).edge(against: page) }
        let starts = isOpening ? page.height : 0
        SelfTest.check("\(name): la hoja va de un borde al otro sin saltos ni nada suelto", isSorted(isOpening ? edges.reversed() : edges) && edges.first == starts && edges.last == page.height - starts)
        if edges.last != page.height - starts || !isSorted(isOpening ? edges.reversed() : edges) { print("    \(zip(shots, edges).map { "\(Int($0.at * 1000)):\($1)" }.joined(separator: " "))") }
        if let moved = zip(shots, edges).first(where: { $1 != starts })?.0 { latencies[name, default: []].append(moved.at) }
        guard isOpening, let arrived = shots.first(where: { $0.at > 0.8 }), let last = shots.last else { return }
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
