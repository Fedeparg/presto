// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import AppKit
import Metrics
import PrestoUI

/// Mide lo que cuestan las carátulas animadas en la app real y comprueba que se mueven. Con
/// `PRESTO_MOTION_CHECK=/ruta.json` y `PRESTO_ROUTE=album:123` (o `artist:`, `playlist:`, `home`) abre esa
/// página, la mira medio minuto, deja las cifras y dos capturas separadas un segundo, y sale.
///
/// Para saber lo que cuesta hay que compararla con la misma medición y `PRESTO_ANIMATED_ARTWORK=0`.
/// Solo hace peticiones de lectura. Para medirla con música, `PRESTO_MOTION_PLAY=1` reproduce mientras
/// mide la canción más reciente del historial (con el Mac silenciado: ver `Scripts/playback-check.sh`),
/// y `PRESTO_MOTION_WAIT=60` espera esos segundos antes de empezar, para poner otra a mano.
/// `PRESTO_MOTION_SAMPLES=60` toma esas muestras, una cada cinco segundos, en vez de seis: para ver si con el
/// tiempo se sigue bajando algo.
///
/// Con `PRESTO_MOTION_SWITCH=1` hace otra cosa: ver `MotionSwitchCheck`.
@MainActor
enum MotionCheck {
    struct Report: Codable {
        struct Sample: Codable {
            var at: Double
            var appMB: Double
            /// Los decodificadores de vídeo que el sistema ha abierto para esta app.
            var decoderMB: Double
            /// Proceso del sistema que reproduce la música. Cero si no ha sonado nada.
            var audioMB: Double
            /// Todo junto. El audio varía por su cuenta: para saber lo que cuestan los vídeos, sin él.
            var totalMB: Double
            /// Tiempo de procesador por segundo desde la muestra anterior, de la app y del decodificador.
            var appCPU: Double
            var decoderCPU: Double
            /// Tamaño de cada vídeo que hay, y por dónde va.
            var videos: [String]
            var positions: [Double]
            /// Lo que se ha bajado de la red para esos vídeos, en KB.
            var videoKB: Double
        }

        var isEnabled = false
        var kind = ""
        var samples: [Sample] = []
        /// Unos segundos después de irse a una página sin vídeos.
        var left: Sample?
        /// Tras soltar el vídeo como si el sistema hubiera avisado de poca memoria.
        var released: Sample?
        var screenLocked = false
        var isPlayingMusic = false
    }

    static func run(output: URL) async -> Never {
        if ProcessInfo.processInfo.environment["PRESTO_MOTION_SWITCH"] == "1" { await MotionSwitchCheck.run(output: output) }
        // Como si la app estuviera delante y a la vista: puede que alguien esté usando el Mac.
        MotionSettings.shared.treatsAppAsActive = true
        MotionSettings.shared.treatsWindowAsVisible = true
        if let wait = ProcessInfo.processInfo.environment["PRESTO_MOTION_WAIT"].flatMap(Double.init) {
            try? await Task.sleep(for: .seconds(wait))
        }
        var report = Report()
        report.isEnabled = MotionSettings.shared.isEnabled
        report.screenLocked = PrestoAppDelegate.isScreenLocked
        report.kind = UIAutomation.currentRoute?.name.split(separator: ":").first.map(String.init) ?? ""
        if ProcessInfo.processInfo.environment["PRESTO_MOTION_PLAY"] == "1" { report.isPlayingMusic = await play() }
        let start = ContinuousClock.now
        var previous: (at: Double, app: Double, decoder: Double) = (0, MemoryProbe.cpuMilliseconds(), 0)

        func sample() -> Report.Sample {
            let at = start.duration(to: .now) / .seconds(1)
            let decoders = MemoryProbe.pids(named: "VTDecoderXPCService").filter(isOurs)
            let app = MemoryProbe.cpuMilliseconds(), decoder = decoders.reduce(0) { $0 + MemoryProbe.cpuMilliseconds(pid: $1) }
            defer { previous = (at, app, decoder) }
            let memory = MemoryProbe.read()
            let decoderMB = decoders.reduce(0) { $0 + MemoryProbe.footprintMB(pid: $1) }
            let videos = MotionSettings.shared.videos
            let elapsed = max(at - previous.at, 0.001)
            return .init(
                at: at, appMB: memory.appMB, decoderMB: decoderMB, audioMB: memory.audioServiceMB, totalMB: memory.appMB + memory.audioServiceMB + decoderMB,
                appCPU: (app - previous.app) / elapsed, decoderCPU: max(0, decoder - previous.decoder) / elapsed,
                videos: videos.map { "\(Int($0.size.width))x\(Int($0.size.height))\($0.isPlaying ? "" : " parado")" }, positions: videos.map(\.seconds),
                videoKB: Double(videos.reduce(0) { $0 + $1.bytes }) / 1024
            )
        }

        let samples = ProcessInfo.processInfo.environment["PRESTO_MOTION_SAMPLES"].flatMap(Int.init) ?? 6
        for step in 1...max(1, samples) {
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
        UIAutomation.select(section: .search)
        try? await Task.sleep(for: .seconds(8))
        report.left = sample()
        MotionSettings.shared.relieveMemory()
        try? await Task.sleep(for: .seconds(4))
        report.released = sample()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(report).write(to: output)
        try? AppEnvironment.shared.store.flushBlocking()
        exit(0)
    }

    /// Si el sistema tiene ese proceso por parte de esta app, como lo agrupa Monitor de Actividad. La
    /// función no está en el SDK; sin ella se cuentan los de todas las apps.
    private static func isOurs(_ pid: pid_t) -> Bool {
        typealias Responsible = @convention(c) (pid_t) -> pid_t
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return true }
        return unsafeBitCast(symbol, to: Responsible.self)(pid) == getpid()
    }

    /// Reproduce la canción más reciente del historial: volver a oírla no le añade nada nuevo.
    private static func play() async -> Bool {
        let environment = AppEnvironment.shared
        guard let ready = try? await environment.access.ready(), let recent = try? await ready.client.fetch(.recentlyPlayedTracks(limit: 5)),
              let row = recent.data.lazy.compactMap({ DisplayMapper.track($0, showsArtwork: true, showsNumber: false) }).first(where: \.isPlayable) else { return false }
        environment.player.play(row, in: .tracks(title: "", [row]), routeName: "motion-check")
        for _ in 0..<200 where environment.player.engineStatus != .playing { try? await Task.sleep(for: .milliseconds(100)) }
        return environment.player.engineStatus == .playing
    }
}
#endif
