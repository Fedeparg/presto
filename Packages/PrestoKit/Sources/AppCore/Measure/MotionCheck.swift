import AppKit
import Metrics
import PrestoUI

/// Mide lo que cuesta una carátula animada en la app real y comprueba que se mueve. Con
/// `PRESTO_MOTION_CHECK=/ruta.json` y `PRESTO_ROUTE=album:123` (o `artist:`, `playlist:`) abre esa
/// página, la mira medio minuto, deja las cifras y dos capturas separadas un segundo, y sale.
///
/// Para saber lo que cuesta hay que compararla con la misma medición y `PRESTO_ANIMATED_ARTWORK=0`.
/// Solo hace peticiones de lectura y no reproduce música.
@MainActor
enum MotionCheck {
    struct Report: Codable {
        struct Sample: Codable {
            var at: Double
            var appMB: Double
            /// Decodificadores de vídeo que han aparecido desde que empezó la medición.
            var decoderMB: Double
            /// Tiempo de procesador por segundo desde la muestra anterior, de la app y del decodificador.
            var appCPU: Double
            var decoderCPU: Double
            var video: String
            var position: Double?
        }

        var isEnabled = false
        var kind = ""
        var samples: [Sample] = []
        /// Tras soltar el vídeo como si el sistema hubiera avisado de poca memoria.
        var released: Sample?
        var screenLocked = false
    }

    static func run(output: URL) async -> Never {
        // Como si la app estuviera delante: puede que alguien esté usando el Mac.
        MotionSettings.shared.treatsAppAsActive = true
        let known = Set(MemoryProbe.pids(named: "VTDecoderXPCService"))
        var report = Report()
        report.isEnabled = MotionSettings.shared.isEnabled
        report.screenLocked = PrestoAppDelegate.isScreenLocked
        report.kind = UIAutomation.currentRoute?.name.split(separator: ":").first.map(String.init) ?? ""
        // En Inicio las mezclas solo se mueven con el ratón encima: se simula, y gana la última.
        if report.kind == "home" {
            UIAutomation.simulatesHover = true
            // Lo simulado solo afecta a lo que se pinte a partir de ahora.
            UIAutomation.select(section: .search)
            try? await Task.sleep(for: .seconds(2))
            UIAutomation.select(section: .home)
        }
        let start = ContinuousClock.now
        var previous: (at: Double, app: Double, decoder: Double) = (0, MemoryProbe.cpuMilliseconds(), 0)

        func sample() -> Report.Sample {
            let at = start.duration(to: .now) / .seconds(1)
            let decoders = MemoryProbe.pids(named: "VTDecoderXPCService").filter { !known.contains($0) }
            let app = MemoryProbe.cpuMilliseconds(), decoder = decoders.reduce(0) { $0 + MemoryProbe.cpuMilliseconds(pid: $1) }
            defer { previous = (at, app, decoder) }
            let video = MotionSettings.shared.activeVideo
            let elapsed = max(at - previous.at, 0.001)
            return .init(
                at: at, appMB: MemoryProbe.footprintMB(), decoderMB: decoders.reduce(0) { $0 + MemoryProbe.footprintMB(pid: $1) },
                appCPU: (app - previous.app) / elapsed, decoderCPU: max(0, decoder - previous.decoder) / elapsed,
                video: video.map { "\(Int($0.size.width))x\(Int($0.size.height))\($0.isPlaying ? "" : " parado")" } ?? "ninguno", position: video?.seconds
            )
        }

        for step in 1...6 {
            try? await Task.sleep(for: .seconds(5))
            report.samples.append(sample())
            guard step == 3 else { continue }
            for number in 1...2 {
                if let window = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) }) {
                    try? WindowSnapshot.png(of: window).write(to: output.deletingPathExtension().appendingPathExtension("\(number).png"))
                }
                if number == 1 { try? await Task.sleep(for: .seconds(1)) }
            }
        }
        MotionSettings.shared.relieveMemory()
        try? await Task.sleep(for: .seconds(4))
        report.released = sample()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(report).write(to: output)
        try? AppEnvironment.shared.store.flushBlocking()
        exit(0)
    }
}
