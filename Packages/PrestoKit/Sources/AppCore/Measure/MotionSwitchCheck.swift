// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import AppKit
import Metrics
import PrestoUI

/// Lo que hacen las carátulas animadas al cambiar de app de verdad. Con `PRESTO_MOTION_SWITCH=1`,
/// `PRESTO_MOTION_CHECK=/ruta.json` y `PRESTO_ROUTE`, pone delante el Finder y vuelve, una vez con
/// cada modo de `PRESTO_MOTION_BRAKE`, y después minimiza y oculta la app. Guarda en una carpeta al
/// lado una ráfaga de capturas de cada ida y cada vuelta, y en el informe cuándo cambió cada una.
///
/// Necesita la pantalla: pone ventanas delante.
@MainActor
enum MotionSwitchCheck {
    struct Report: Codable {
        struct Shot: Codable {
            /// Segundos desde la orden de cambiar de app.
            var at: Double
            /// Parte de los píxeles que cambian respecto a la captura anterior, de 0 a 1.
            var change: Double
        }

        struct Speed: Codable {
            var at: Double
            var rate: Double
            var isActive: Bool
            var isVisible: Bool
        }

        struct Move: Codable {
            var name: String
            var shots: [Shot] = []
            var speeds: [Speed] = []
        }

        var moves: [Move] = []
        var notes: [String] = []
    }

    private static var settings: MotionSettings { .shared }
    private nonisolated static let clock = ContinuousClock()

    static func run(output: URL) async -> Never {
        Task.detached {
            try? await Task.sleep(for: .seconds(240))
            exit(2)
        }
        var report = Report()
        let folder = output.deletingPathExtension()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        await come()
        await wait(20) { !settings.videos.isEmpty && settings.videos.allSatisfy { $0.isPlaying && $0.rate == 1 } }
        report.notes.append("vídeos: \(settings.videos.map { "\(Int($0.size.width))x\(Int($0.size.height))" }.joined(separator: ", ")); app delante: \(NSApp.isActive)")
        try? await Task.sleep(for: .seconds(2))
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else { finish(report, output) }

        report.moves.append(await record("quieta", window: window, folder: folder) {})
        for mode in MotionBrake.allCases {
            settings.brake = mode
            report.moves.append(await record("\(mode)-ida", window: window, folder: folder) { await leave() })
            report.moves.append(await record("\(mode)-vuelta", window: window, folder: folder) { await come() })
            try? await Task.sleep(for: .seconds(1))
        }
        settings.brake = .rate
        for (name, hide, show) in [
            ("minimizar", { window.miniaturize(nil) }, { window.deminiaturize(nil) }), ("ocultar", { NSApp.hide(nil) }, { NSApp.unhide(nil) }),
        ] as [(String, () -> Void, () -> Void)] {
            hide()
            try? await Task.sleep(for: .seconds(2))
            let isStopped = settings.videos.allSatisfy { $0.rate == 0 }
            try? await Task.sleep(for: .seconds(3))
            report.notes.append("\(name): a los 2 s parados: \(isStopped); a los 5 s quedan \(settings.videos.count) vídeos")
            show()
            await come()
            await wait(8) { !settings.videos.isEmpty && settings.videos.allSatisfy { $0.rate == 1 } }
            report.notes.append("al volver de \(name): \(settings.videos.count { $0.rate == 1 }) en marcha; app delante: \(NSApp.isActive)")
            try? await Task.sleep(for: .seconds(1))
        }
        await leave()
        try? await Task.sleep(for: .seconds(9))
        report.notes.append("nueve segundos en otra app: quedan \(settings.videos.count) vídeos")
        finish(report, output)
    }

    /// Pasa a otra app como el usuario: el sistema decide y avisa.
    private static func leave() async { await open(URL(filePath: "/System/Library/CoreServices/Finder.app")) }
    private static func come() async { await open(Bundle.main.bundleURL) }

    private static func open(_ app: URL) async {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.addsToRecentItems = false
        _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }

    /// Captura la ventana sin parar durante segundo y medio, alrededor de `action`.
    private static func record(_ name: String, window: NSWindow, folder: URL, action: @escaping @MainActor () async -> Void) async -> Report.Move {
        var move = Report.Move(name: name)
        let number = window.windowNumber, start = clock.now + .milliseconds(200)
        let shots = Task.detached(priority: .userInitiated) {
            var shots: [(at: Double, image: CGImage)] = []
            while clock.now < start + .milliseconds(1500) {
                let at = start.duration(to: clock.now) / .seconds(1)
                if let image = WindowSnapshot.quickImage(windowNumber: number) { shots.append((at, image)) }
            }
            return shots
        }
        try? await clock.sleep(until: start)
        Task { await action() }
        while clock.now < start + .milliseconds(1500) {
            move.speeds.append(.init(at: start.duration(to: clock.now) / .seconds(1), rate: settings.videos.first?.rate ?? -1, isActive: NSApp.isActive, isVisible: UIAutomation.isWindowVisible))
            try? await Task.sleep(for: .milliseconds(15))
        }
        let images = await shots.value
        var previous: [UInt8]?
        for (index, shot) in images.enumerated() {
            let pixels = pixels(shot.image)
            var change = 0.0
            if let previous, previous.count == pixels.count {
                var different = 0
                for i in stride(from: 1, to: pixels.count, by: 4) where abs(Int(pixels[i]) - Int(previous[i])) > 2 { different += 1 }
                change = Double(different) / Double(pixels.count / 4)
            }
            previous = pixels
            move.shots.append(.init(at: shot.at, change: change))
            if change > 0 || index == 0 {
                let file = folder.appending(path: "\(name)-\(index).png")
                try? NSBitmapImageRep(cgImage: shot.image).representation(using: .png, properties: [:])?.write(to: file)
            }
        }
        return move
    }

    private static func pixels(_ image: CGImage) -> [UInt8] {
        let width = image.width / 2, height = image.height / 2
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return pixels
    }

    private static func wait(_ seconds: Int, until condition: () -> Bool) async {
        for _ in 0..<(seconds * 20) where !condition() { try? await Task.sleep(for: .milliseconds(50)) }
    }

    private static func finish(_ report: Report, _ output: URL) -> Never {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(report).write(to: output)
        exit(0)
    }
}
#endif
