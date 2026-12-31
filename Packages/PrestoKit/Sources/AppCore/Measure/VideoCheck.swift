// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import AppKit
import Metrics
import MusicAPI
import PrestoUI

/// Prueba de vídeo dentro de la app real: abre un videoclip en su ventana sin sonido, comprueba que avanza y que
/// tiene imagen, pausa, salta, cierra la ventana y deja los tiempos y la memoria en un JSON sin títulos.
/// La lanza `Scripts/video-check.sh`.
///
/// Va con escucha privada, para no entrar en el historial de la cuenta. **Cuenta como un dispositivo sonando:** no
/// se debe lanzar con otras pruebas de reproducción en marcha ni muchas veces seguidas (Apple responde 3062).
@MainActor
enum VideoCheck {
    struct Options {
        let output: URL
        /// Número de catálogo o de biblioteca. Sin él, el primer videoclip de la biblioteca.
        let id: String?

        init?(environment: [String: String]) {
            guard let path = environment["PRESTO_VIDEO_CHECK"], !path.isEmpty else { return nil }
            output = URL(fileURLWithPath: path)
            id = environment["PRESTO_VIDEO_ID"].flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    struct Memory: Codable {
        var appMB: Double
        /// Procesos de WebKit que no estaban antes de abrir el vídeo.
        var webMB: Double
        var totalMB: Double { appMB + webMB }
    }

    struct Report: Codable {
        var clickToWindowMs: Double?
        var clickToPlayingMs: Double?
        /// Segundos que avanza el vídeo en tres de reloj.
        var advanced: Double?
        /// Posición un segundo después de saltar a la mitad, y la mitad.
        var afterSeek: Double?
        var middle: Double?
        var width: Int?
        var height: Int?
        var frames: Int?
        var droppedFrames: Int?
        var before: Memory?
        var playing: Memory?
        var paused: Memory?
        var closed10s: Memory?
        var closed30s: Memory?
        var isReleased: Bool?
        var notes: [String] = []
    }

    private static var knownProcesses: Set<pid_t> = []

    static func run(_ options: Options) async -> Never {
        Task.detached {
            try? await Task.sleep(for: .seconds(90))
            exit(2)
        }
        var report = Report()
        let environment = AppEnvironment.shared, video = environment.videos.video
        let clock = ContinuousClock()
        knownProcesses = Set(webProcesses())

        let item: VideoItem
        do {
            if let id = options.id {
                item = VideoItem(id: id, title: "")
            } else {
                let page = try await environment.access.ready().client.fetch(.libraryMusicVideos(limit: 25))
                guard let first = page.data.lazy.compactMap({ if case .video(let item)? = DisplayMapper.playable($0), item.catalogID != nil { item } else { nil } }).first else {
                    report.notes.append("No hay ningún videoclip reproducible en la biblioteca.")
                    finish(report, options, code: 1)
                }
                item = first
            }
        } catch {
            report.notes.append("No se pudieron leer los videoclips de la biblioteca.")
            finish(report, options, code: 1)
        }
        try? await Task.sleep(for: .seconds(1))
        report.before = memory()

        // Sin sonido desde antes de empezar. Este volumen no se guarda.
        let click = clock.now
        environment.videos.open(item, volume: 0)
        if await wait(.seconds(5), until: { video.surface?.window?.isVisible == true }) { report.clickToWindowMs = ms(clock.now - click) }
        guard await wait(.seconds(30), until: { video.phase == .playing && video.position > 0.5 }) else {
            if case .failed(let message) = video.phase { report.notes.append("Ha fallado: \(message)") } else { report.notes.append("No empezó en 30 s.") }
            await close(video, into: &report, waits: false)
            finish(report, options, code: 1)
        }
        report.clickToPlayingMs = ms(clock.now - click)

        try? await Task.sleep(for: .seconds(8))
        let start = await environment.videos.picture()
        try? await Task.sleep(for: .seconds(3))
        if let start, let end = await environment.videos.picture() {
            report.advanced = end.time - start.time
            (report.width, report.height, report.frames, report.droppedFrames) = (end.width, end.height, end.frames, end.dropped)
        }
        report.playing = memory()

        if let duration = video.duration {
            report.middle = duration / 2
            video.seek(toSeconds: duration / 2)
            try? await Task.sleep(for: .seconds(3))
            report.afterSeek = await environment.videos.picture()?.time
        }
        video.togglePlayPause()
        try? await Task.sleep(for: .seconds(2))
        if video.phase != .paused { report.notes.append("La pausa no se reflejó en la ventana.") }
        report.paused = memory()

        await close(video, into: &report, waits: true)
        let isGood = (report.advanced ?? 0) > 2 && (report.width ?? 0) > 0 && report.isReleased == true
        finish(report, options, code: isGood ? 0 : 1)
    }

    /// Cierra la ventana como el botón rojo: tiene que bastar para soltar el motor.
    private static func close(_ video: VideoPlayerModel, into report: inout Report, waits: Bool) async {
        video.surface?.window?.performClose(nil)
        report.isReleased = await wait(.seconds(3), until: { !AppEnvironment.shared.videos.isOpen })
        guard waits else { return }
        try? await Task.sleep(for: .seconds(10))
        report.closed10s = memory()
        try? await Task.sleep(for: .seconds(20))
        report.closed30s = memory()
    }

    private static func webProcesses() -> [pid_t] {
        ["com.apple.WebKit.WebContent", "com.apple.WebKit.GPU", "com.apple.WebKit.Networking"].flatMap(MemoryProbe.pids(named:))
    }

    private static func memory() -> Memory {
        let web = webProcesses().filter { !knownProcesses.contains($0) }.reduce(0) { $0 + MemoryProbe.footprintMB(pid: $1) }
        return Memory(appMB: MemoryProbe.footprintMB(), webMB: web)
    }

    private static func wait(_ timeout: Duration, until condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    private static func ms(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }

    private static func finish(_ report: Report, _ options: Options, code: Int32) -> Never {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(report).write(to: options.output, options: .atomic)
        try? AppEnvironment.shared.store.flushBlocking()
        exit(code)
    }
}
#endif
