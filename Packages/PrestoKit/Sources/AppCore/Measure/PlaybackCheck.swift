// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import AppKit
import Lyrics
import Metrics
import MusicAPI
import PrestoUI

/// Prueba de reproducción dentro de la app real: reproduce unos segundos la canción más reciente
/// del historial de escucha, pausa, reanuda y salta, y deja los tiempos y la memoria en un JSON.
/// La lanza `Scripts/playback-check.sh` con `PRESTO_PLAYBACK_CHECK=/ruta.json`.
///
/// Usa la canción más reciente del historial a propósito: volver a escucharla no añade nada
/// nuevo al historial del usuario ni cambia su orden.
@MainActor
enum PlaybackCheck {
    struct Report: Codable {
        struct Timing: Codable {
            var name: String
            var detail: String
            var ms: Double
        }

        /// Con `PRESTO_PLAYBACK_PREPARE=<ms con el ratón encima>`: lo que tarda en estar lista la canción.
        var prepareMs: Double?
        /// Mayor rato seguido con el hilo principal ocupado mientras se preparaba.
        var prepareStallMs: Double?
        /// Con `PRESTO_PLAYBACK_LYRICS=1`: la letra de la canción que suena, sin su texto.
        var lyrics: LyricsReport?
        /// Con `PRESTO_PLAYBACK_LYRICS=only`: la letra de las últimas canciones del historial, sin
        /// reproducir ninguna.
        var lyricsSample: [LyricsReport]?
        /// Del clic a que la barra enseña la canción (respuesta visual).
        var clickToBarMs: Double?
        /// Del clic a que el motor confirma que suena.
        var clickToPlayingMs: Double?
        /// Lo que ocupa el hilo principal la orden de pausar (la barra cambia dentro de ella).
        var pauseMs: Double?
        /// De la orden de reanudar a que el motor confirma que vuelve a sonar.
        var resumeMs: Double?
        /// Parte de la canción que marca la barra medio segundo después de saltar a la mitad.
        var progressAfterSeek: Double?
        var memoryBefore: MeasureRun.Report.Memory?
        var memoryPlaying: MeasureRun.Report.Memory?
        /// Medidas internas del motor (`player.*`), sin títulos de canciones.
        var engine: [Timing] = []
        var screenLocked = false
        var notes: [String] = []
    }

    struct LyricsReport: Codable {
        /// `word`, `line`, `unsynced`, `unavailable`, `failed` o `timeout`.
        var kind: String
        var lines = 0
        /// De abrir el panel a tener la letra (de la red o de la caché).
        var loadMs: Double?
        /// De abrir el panel a la letra pintada.
        var paintMs: Double?
        /// Peticiones de letra que salieron a la red (0 si estaba en caché).
        var requests = 0
        /// Cómo respondió cada una (`HTTP 200, 7120 B`), sin la ruta.
        var responses: [String] = []
        /// Lo que dice el catálogo de esa canción (`hasLyrics`).
        var songHasLyrics: Bool?
        var language: String?
        /// Las que trae: idioma y líneas con texto; en la pronunciación, también cuántas con tiempos por sílaba.
        var translations: [String] = []
        var pronunciations: [String] = []

        init(kind: String, lines: Int = 0) { (self.kind, self.lines) = (kind, lines) }

        init(_ lyrics: Lyrics) {
            let kind = switch lyrics.timing { case .word: "word"; case .line: "line"; case .unsynced: "unsynced" }
            self.init(kind: kind, lines: lyrics.lines.count)
            language = lyrics.language
            func describe(_ text: Lyrics.Localization) -> String {
                let found = lyrics.lines.indices.compactMap { text[line: $0] }
                return "\(text.language ?? "?") \(text.type ?? "")\(text.isAutomatic ? " automática" : ""): \(found.count) líneas, \(found.count { !$0.main.syllables.isEmpty }) con sílabas"
            }
            translations = lyrics.translations.map(describe)
            pronunciations = lyrics.pronunciations.map(describe)
        }
    }

    /// Pide la letra de varias canciones como lo hace el panel, sin reproducirlas. Solo lee.
    private static func sampleLyrics(_ songs: [(id: String, hasLyrics: Bool?)], environment: AppEnvironment) async -> [LyricsReport] {
        let repository = LyricsRepository(access: environment.access, cache: environment.store.responses)
        let clock = ContinuousClock()
        var reports: [LyricsReport] = []
        for song in songs {
            guard let id = LyricsSongID(trackIDs: [song.id]) else { continue }
            let lastID = Metrics.recent.last?.id ?? 0
            let start = clock.now
            var report: LyricsReport
            do {
                switch try await repository.load(id) {
                case .lyrics(let lyrics): report = LyricsReport(lyrics)
                case .none: report = LyricsReport(kind: "unavailable")
                }
            } catch {
                report = LyricsReport(kind: "failed")
            }
            report.loadMs = ms(clock.now - start)
            let requests = Metrics.recent.filter { $0.id > lastID && $0.name == "api.request" }
            report.requests = requests.count
            report.responses = requests.map { $0.detail.replacing(/\d{5,}/, with: "{id}") }
            report.songHasLyrics = song.hasLyrics
            reports.append(report)
        }
        return reports
    }

    /// Abre el panel de la letra, como el botón de la barra, y apunta qué llega. El texto no se guarda.
    private static func checkLyrics(bar: PlayerBarModel) async -> LyricsReport {
        let clock = ContinuousClock()
        let lastID = Metrics.recent.last?.id ?? 0
        let start = clock.now
        UIAutomation.toggleLyrics()
        func loaded() -> Bool { if case .loading = bar.lyrics.state { false } else { true } }
        guard await wait(.seconds(10), until: loaded) else { return LyricsReport(kind: "timeout") }
        var report: LyricsReport
        switch bar.lyrics.state {
        case .ready(let lyrics): report = LyricsReport(lyrics)
        case .unavailable: report = LyricsReport(kind: "unavailable")
        case .failed: report = LyricsReport(kind: "failed")
        case .loading: report = LyricsReport(kind: "timeout")
        }
        report.loadMs = ms(clock.now - start)
        try? await Task.sleep(for: .milliseconds(1500))
        let recent = Metrics.recent.filter { $0.id > lastID }
        report.paintMs = recent.last { $0.name == "lyrics.paint" }?.milliseconds
        let requests = recent.filter { $0.name == "api.request" && $0.detail.contains("lyrics") }
        report.requests = requests.count
        // La ruta sin el número de la canción: sirve para ver la tienda y la relación pedidas.
        report.responses = requests.map { $0.detail.replacing(/\d{5,}/, with: "{id}") }
        UIAutomation.toggleLyrics()
        return report
    }

    static func run(output: URL) async -> Never {
        var report = Report()
        report.screenLocked = PrestoAppDelegate.isScreenLocked
        Task.detached {
            try? await Task.sleep(for: .seconds(90))
            exit(2)
        }
        let environment = AppEnvironment.shared
        let bar = environment.player.bar

        let row: TrackRow
        var hasLyrics: Bool?
        do {
            let ready = try await environment.access.ready()
            let recent = try await ready.client.fetch(.recentlyPlayedTracks(limit: 5))
            guard let first = recent.data.lazy.compactMap({ DisplayMapper.track($0, showsArtwork: true, showsNumber: false) }).first(where: \.isPlayable) else {
                report.notes.append("El historial de escucha está vacío: no hay con qué probar.")
                finish(report, output: output, code: 1)
            }
            if ProcessInfo.processInfo.environment["PRESTO_PLAYBACK_LYRICS"] == "only" {
                let songs = recent.data.compactMap { if case .song(let song) = $0 { (id: song.id, hasLyrics: song.hasLyrics) } else { nil } }
                // Canciones de control (`PRESTO_LYRICS_IDS=1,2`): números de catálogo, por ejemplo de otros idiomas.
                let controls = (ProcessInfo.processInfo.environment["PRESTO_LYRICS_IDS"] ?? "").split(separator: ",").map { (id: String($0), hasLyrics: Bool?.none) }
                report.lyricsSample = await sampleLyrics(songs + controls, environment: environment)
                finish(report, output: output, code: 0)
            }
            row = first
            if case .song(let song)? = recent.data.first(where: { $0.id == first.id }) { hasLyrics = song.hasLyrics }
        } catch {
            report.notes.append("No se pudo leer el historial de escucha.")
            finish(report, output: output, code: 1)
        }
        try? await Task.sleep(for: .seconds(1))
        report.memoryBefore = memory()

        let clock = ContinuousClock()
        if let hoverMs = ProcessInfo.processInfo.environment["PRESTO_PLAYBACK_PREPARE"].flatMap(Int.init), hoverMs > 0 {
            // Como dejar el ratón sobre la fila ese rato antes de pulsarla.
            let hover = clock.now
            environment.player.prepare(row)
            var last = clock.now, stall = Duration.zero
            while clock.now - hover < .milliseconds(hoverMs) {
                try? await Task.sleep(for: .milliseconds(2))
                stall = max(stall, clock.now - last)
                last = clock.now
            }
            report.prepareStallMs = ms(stall)
            report.prepareMs = Metrics.recent.last { $0.name == "player.prepare" }?.milliseconds
            if report.prepareMs == nil { report.notes.append("Se pulsó a los \(hoverMs) ms, antes de que la canción estuviera preparada.") }
        }

        // Una sola canción en la cola: al terminar la prueba no puede sonar otra.
        let click = clock.now
        environment.player.play(row, in: .tracks(title: "", [row]), routeName: "playback-check")
        if await wait(.seconds(2), until: { bar.nowPlaying != nil }) { report.clickToBarMs = ms(clock.now - click) }
        let player = environment.player
        // La barra dice «reproduciendo» desde el clic: cuándo suena de verdad lo sabe el motor.
        guard await wait(.seconds(20), until: { player.engineStatus == .playing && bar.nowPlaying?.isLoading == false }) else {
            report.notes.append("No llegó a sonar en 20 s.")
            collect(into: &report)
            finish(report, output: output, code: 1)
        }
        report.clickToPlayingMs = ms(clock.now - click)

        try? await Task.sleep(for: .seconds(2))
        report.memoryPlaying = memory()

        if ProcessInfo.processInfo.environment["PRESTO_PLAYBACK_LYRICS"] == "1" {
            report.lyrics = await checkLyrics(bar: bar)
            report.lyrics?.songHasLyrics = hasLyrics
        }

        var start = clock.now
        bar.actions.togglePlayPause?()
        report.pauseMs = ms(clock.now - start)
        if bar.nowPlaying?.isPlaying != false || player.engineStatus != .paused { report.notes.append("La pausa no se reflejó en la barra o en el motor.") }
        try? await Task.sleep(for: .milliseconds(600))

        start = clock.now
        bar.actions.togglePlayPause?()
        if bar.nowPlaying?.isPlaying != true { report.notes.append("La reanudación no se reflejó en la barra.") }
        if await wait(.seconds(5), until: { player.engineStatus == .playing }) { report.resumeMs = ms(clock.now - start) } else { report.notes.append("El motor no volvió a sonar tras reanudar.") }

        bar.actions.seek?(0.5)
        try? await Task.sleep(for: .milliseconds(500))
        report.progressAfterSeek = bar.nowPlaying?.progress(at: .now)
        try? await Task.sleep(for: .milliseconds(700))

        bar.actions.togglePlayPause?()
        _ = await wait(.seconds(5), until: { player.engineStatus == .paused })
        collect(into: &report)
        finish(report, output: output, code: 0)
    }

    private static func collect(into report: inout Report) {
        // El detalle de las medidas del motor es el título de la canción: no se guarda.
        report.engine = Metrics.recent.filter { $0.name.hasPrefix("player.") }.map { .init(name: $0.name, detail: $0.name == "player.barUpdate" || $0.name == "player.error" ? $0.detail : "", ms: $0.milliseconds) }
    }

    private static func wait(_ timeout: Duration, until condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(4))
        }
        return condition()
    }

    private static func ms(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }

    private static func memory() -> MeasureRun.Report.Memory {
        let reading = MemoryProbe.read()
        return .init(appMB: reading.appMB, audioServiceMB: reading.audioServiceMB, totalMB: reading.totalMB)
    }

    private static func finish(_ report: Report, output: URL, code: Int32) -> Never {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(report).write(to: output, options: .atomic)
        try? AppEnvironment.shared.store.flushBlocking()
        exit(code)
    }
}
#endif
