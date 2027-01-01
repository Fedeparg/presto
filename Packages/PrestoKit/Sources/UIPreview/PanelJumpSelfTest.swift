import AppKit
import Metrics
import PrestoUI
import Synchronization

/// Que al abrir y cerrar un panel no se vea antes cómo va a quedar, ni se mueva el botón de volver. `PRESTO_SELFTEST_ONLY=panel-jump`.
///
/// Mira lo que pinta el servidor de ventanas, a ráfagas: una entrega de más, o un fotograma de antes de que empiece la
/// animación, no se nota en el modelo. `PRESTO_SELFTEST_SHOTS` guarda los fotogramas.
@MainActor
enum PanelJumpSelfTest {
    private final class Burst: Sendable {
        let isOn = Mutex(true)
        let frames = Mutex<[(time: Double, image: CGImage)]>([])
    }

    static func run() async {
        guard !ScreenLock.isLocked else { return SelfTest.skip("el salto al abrir un panel", "la pantalla está bloqueada") }
        UIAutomation.disablesAnimations = false
        UIAutomation.isWindowVisible = true
        UIAutomation.isAppActive = true
        PreviewPlayer.shared.prepare(environment: ["PRESTO_PLAYER": "playing"])
        PreviewPlayer.shared.lyrics.forced = .line
        PreviewPlayer.shared.fillQueue(60)
        MotionSettings.shared.lowPowerOverride = true
        defer { MotionSettings.shared.lowPowerOverride = nil }
        // Con historial, para que esté el botón de volver, y con la página bajada: lo que pasa por debajo de la barra cambia su cristal.
        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(2000)
        SelfTest.scrollPage(to: 120)
        await SelfTest.pause(1000)
        for round in 0..<3 {
            for (name, toggle) in [("letra-abrir", UIAutomation.toggleLyrics), ("letra-cerrar", UIAutomation.toggleLyrics), ("cola-abrir", UIAutomation.toggleQueue), ("cola-cerrar", UIAutomation.toggleQueue)] {
                await measure("\(name)-\(round)", toggle)
            }
        }
    }

    private static func measure(_ name: String, _ toggle: () -> Void) async {
        let number = SelfTest.window.windowNumber, burst = Burst()
        let thread = Thread {
            while burst.isOn.withLock({ $0 }) {
                autoreleasepool {
                    let time = CACurrentMediaTime()
                    if let image = WindowSnapshot.quickImage(windowNumber: number) { burst.frames.withLock { $0.append((time, image)) } }
                }
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
        await SelfTest.pause(100)
        let start = CACurrentMediaTime()
        toggle()
        await SelfTest.pause(700)
        burst.isOn.withLock { $0 = false }
        await SelfTest.pause(300)
        let frames = burst.frames.withLock { $0 }.map { (time: ($0.time - start) * 1000, pixels: pixels($0.image), image: $0.image) }
        guard let first = frames.first?.pixels, let last = frames.last?.pixels, frames.count > 10 else { return SelfTest.check("\(name): hay fotogramas (\(frames.count))", false) }
        // Cuánto se parece al final, de 0 a 1, en la barra de herramientas y la cápsula.
        let steps = frames.map { frame -> Double in
            let (a, b) = (distance(frame.pixels, first), distance(frame.pixels, last))
            return a + b > 0 ? a / (a + b) : 0
        }
        let drop = zip(steps, steps.dropFirst()).map { $0 - $1 }.max() ?? 0
        print("  \(name): \(zip(frames, steps).map { "\(Int($0.time)):\(String(format: "%.2f", $1))" }.joined(separator: " "))")
        SelfTest.check("\(name): avanza sin volver atrás (\(String(format: "%.2f", drop)))", drop < 0.1)
        let button = frames.map { back($0.image, frames[0].image) }.max() ?? 0
        SelfTest.check("\(name): el botón de volver no se mueve (\(String(format: "%.1f", button)))", button < 6)
        for (index, frame) in frames.enumerated() where SelfTest.savesShots && frame.time > -20 && frame.time < 450 {
            if let data = NSBitmapImageRep(cgImage: frame.image).representation(using: .png, properties: [:]) { SelfTest.save(data, as: "salto-\(name)-\(String(format: "%02d", index))-\(Int(frame.time))") }
        }
    }

    private static func pixels(_ image: CGImage, _ area: CGRect? = nil) -> [UInt8] {
        let source = area.flatMap { image.cropping(to: $0) } ?? image
        let (width, height) = (source.width / (area == nil ? 4 : 1), source.height / (area == nil ? 4 : 1))
        var bytes = [UInt8](repeating: 0, count: width * height)
        bytes.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)?
                .draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return bytes
    }

    private static func distance(_ a: [UInt8], _ b: [UInt8]) -> Double { zip(a, b).reduce(0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(max(a.count, 1)) }

    /// Lo que cambia de un fotograma a otro donde está el botón de volver.
    private static func back(_ image: CGImage, _ other: CGImage) -> Double {
        guard let view = SelfTest.window.toolbar?.items.compactMap(\.view).filter({ $0.window != nil }).min(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }) else { return .infinity }
        let frame = view.convert(view.bounds, to: nil)
        let area = CGRect(x: frame.minX, y: SelfTest.window.frame.height - frame.maxY, width: frame.width, height: frame.height).integral
        return distance(pixels(image, area), pixels(other, area))
    }
}
