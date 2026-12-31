// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import AppKit
import CoreAudio
import Engine
import Metrics
import MusicAPI
import PrestoUI
import os

/// Recorre una cola de verdad en la app real, paso a paso, y apunta varias veces por segundo lo que dicen el motor,
/// la barra y el reproductor del sistema. La lanza `Scripts/queue-check.sh` con `PRESTO_QUEUE_CHECK=/ruta.json`.
///
/// Usa las canciones más recientes del historial, y las pone de la más antigua a la más nueva: al acabar, el
/// historial queda en el mismo orden. No suena nada: solo arranca con el Mac silenciado, pone a cero el volumen
/// propio y, si alguien quita el silencio a mitad, para y sale. Al primer error de reproducción también para, sin
/// reintentar: Apple limita cuántos dispositivos suenan a la vez (error 3062).
///
/// El informe no lleva títulos: las canciones son su número en la prueba.
@MainActor
enum QueueCheck {
    struct Options {
        let output: URL
        let steps: [Step]
        /// Cuántas canciones del historial (`PRESTO_QUEUE_SONGS`, 5 si no se dice).
        let songs: Int
        /// `PRESTO_QUEUE_LIBRARY=1`: las que estén en la biblioteca se ponen desde ella, como al pulsarlas en Canciones.
        let usesLibrary: Bool
        /// Cada cuánto se mira (`PRESTO_QUEUE_PERIOD`, en milisegundos; 50 si no se dice).
        let period: Duration
        /// `PRESTO_QUEUE_THREADS=/ruta.txt`: qué hacía cada hilo de la app a mitad de cada parón. Los detiene un momento.
        let threads: URL?
        /// Desde cuántos milisegundos cuenta un parón (`PRESTO_QUEUE_STALL`, 100 si no se dice).
        let stall: Double

        init?(environment: [String: String]) {
            guard let path = environment["PRESTO_QUEUE_CHECK"], !path.isEmpty else { return nil }
            output = URL(fileURLWithPath: path)
            steps = Step.parse(environment["PRESTO_QUEUE_STEPS"] ?? "")
            let asked = environment["PRESTO_QUEUE_SONGS"].flatMap(Int.init) ?? 5
            songs = steps.contains { $0.name == "saltos" } ? max(asked, JumpCheck.songs) : asked
            usesLibrary = environment["PRESTO_QUEUE_LIBRARY"] == "1"
            period = .milliseconds(environment["PRESTO_QUEUE_PERIOD"].flatMap(Int.init) ?? 50)
            threads = environment["PRESTO_QUEUE_THREADS"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            stall = environment["PRESTO_QUEUE_STALL"].flatMap(Double.init) ?? 100
        }
    }

    /// Un paso del guion: `play:0`, `wait:3`, `next`… Van separados por comas. La lista está en `perform`.
    struct Step: Equatable {
        var name: String
        var value: String

        static func parse(_ script: String) -> [Step] {
            script.split(separator: ",").map { part in
                let pieces = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                return Step(name: pieces[0], value: pieces.count > 1 ? pieces[1] : "")
            }
        }

        var number: Double { Double(value) ?? 0 }
    }

    struct Report: Codable {
        struct Mark: Codable {
            var at: Double
            var what: String
        }

        /// Duración de cada canción, en segundos.
        var durations: [Double] = []
        var fromLibrary: [Bool] = []
        var steps: [Mark] = []
        /// Medidas y avisos del motor (`player.*`).
        var engine: [Mark] = []
        /// Una fila por muestra, con las columnas de `columns`.
        var samples: [[Double]] = []
        var columns = QueueCheck.columns
        /// Segundo, memoria de la app, la del servicio de audio y procesador gastado (ms), cada diez segundos.
        var memory: [[Double]] = []
        /// Cada rato de más de 100 ms seguidos (o `PRESTO_QUEUE_STALL`) con el hilo principal ocupado: cuándo empieza y
        /// cuántos milisegundos.
        var stalls: [[Double]] = []
        /// Desde qué hilo se ha tocado el reproductor de MediaPlayer y cuánto ha tardado cada llamada.
        var calls: [PlayerTrace.Entry] = []
        /// La hora del segundo cero, para situar esas llamadas.
        var startDate = 0.0
        var failures: [String] = []
        /// Los casos del paso «saltos», y si ha salido cada uno. `nil`: no se ha pedido. Vacío: no ha llegado a acabar.
        var cases: [JumpCheck.Result]?
        var notes: [String] = []
    }

    /// Estados: 0 parado, 1 cargando, 2 suena, 3 pausa. Canciones: su número, o -1 si ninguna.
    nonisolated static let columns = ["t", "motor", "canciónMotor", "posiciónMotor", "canciónBarra", "posiciónBarra", "suenaSistema", "canciónSistema", "posiciónSistema", "entradaSistema", "entradasSistema", "pendientes"]

    /// Lo último que se supo, por si el hilo principal se queda colgado: el vigilante lo escribe desde fuera.
    private nonisolated static let heartbeat = OSAllocatedUnfairLock(initialState: (at: ContinuousClock.now, step: ""))

    private static var report = Report()
    private static var rows: [TrackRow] = []
    private static var start = ContinuousClock.now
    private static var options: Options!
    private static var player: PlayerCoordinator { AppEnvironment.shared.player }
    private static var bar: PlayerBarModel { player.bar }
    private static var elapsed: Double { ms(ContinuousClock.now - start) / 1000 }

    static func run(_ options: Options) async -> Never {
        self.options = options
        watchForHangs(output: options.output)
        guard isMuted() else {
            report.notes.append("El Mac no está silenciado: no se reproduce nada.")
            finish(code: 3)
        }
        // Antes de que exista el reproductor.
        PlayerTrace.start()
        do {
            rows = try await chooseSongs(options)
        } catch {
            report.notes.append("No se pudo leer el historial de escucha.")
            finish(code: 1)
        }
        let isJumping = options.steps.contains { $0.name == "saltos" }
        if isJumping { report.cases = [] }
        guard rows.count >= (isJumping ? JumpCheck.songs : 2) else {
            report.notes.append("No hay bastantes canciones en el historial.")
            finish(code: 1)
        }
        report.durations = rows.map { Double($0.durationMs ?? 0) / 1000 }
        report.fromLibrary = rows.map { $0.id.hasPrefix(MusicID.song) }
        bar.actions.setVolume?(0)
        bar.volume = 0
        try? await Task.sleep(for: .seconds(1))

        start = .now
        report.startDate = Date.now.timeIntervalSince1970
        let sampler = Task { await sample() }
        let watcher = StallWatcher(threshold: options.stall, snapshotsAfter: options.threads == nil ? nil : 250)
        let offset = elapsed
        for step in options.steps {
            heartbeat.withLock { $0.step = "\(step.name):\(step.value)" }
            let began = elapsed
            let result = await perform(step)
            report.steps.append(.init(at: began, what: "\(step.name)\(step.value.isEmpty ? "" : ":" + step.value) → \(result)"))
            if !report.failures.isEmpty { break }
        }
        sampler.cancel()
        watcher.stop()
        report.stalls = watcher.stalls.map { [$0.at + offset, $0.milliseconds].map { ($0 * 1000).rounded() / 1000 } }
        if let file = options.threads {
            try? watcher.stalls.map { "== \(Int($0.milliseconds)) ms ==\n" + $0.threads.joined(separator: "\n") }.joined(separator: "\n\n").write(to: file, atomically: true, encoding: .utf8)
        }
        if player.engineStatus == .playing || player.engineStatus == .loading { bar.actions.togglePlayPause?() }
        try? await Task.sleep(for: .milliseconds(500))
        collectMetrics()
        report.calls = PlayerTrace.report
        // Es una carrera que cierra la app: ver `MusicKitBackend.player`.
        report.failures += report.calls.filter { !$0.isMain }.map { "\($0.method): \($0.count) veces fuera del hilo principal" }
        if let cases = report.cases, !cases.isEmpty { report.cases = cases + JumpCheck.overall(events: report.engine.map(\.what), calls: report.calls) }
        finish(code: report.failures.isEmpty && report.cases?.contains { !$0.problems.isEmpty } != true ? 0 : 1)
    }

    /// Las canciones más recientes del historial, distintas y con duración, de la más antigua a la más nueva.
    private static func chooseSongs(_ options: Options) async throws -> [TrackRow] {
        let environment = AppEnvironment.shared
        let recent = try await environment.access.ready().client.fetch(.recentlyPlayedTracks(limit: 30))
        var titles: Set<String> = []
        let songs = recent.data.compactMap { DisplayMapper.track($0, showsArtwork: true, showsNumber: false) }
            .filter { $0.isPlayable && !$0.isVideo && ($0.durationMs ?? 0) > 60_000 && titles.insert($0.title).inserted }
        let chosen = Array(songs.prefix(options.songs).reversed())
        guard options.usesLibrary else { return chosen }
        let saved = try environment.library.store.songs().filter { $0.catalogID != nil && $0.isPlayable }
        return chosen.map { row in
            saved.first { $0.catalogID == row.id }.map { LibraryMapper.track($0, showsArtwork: true, showsNumber: false) } ?? row
        }
    }

    // MARK: Pasos

    private static func perform(_ step: Step) async -> String {
        switch step.name {
        case "play":
            player.play(rows[min(max(Int(step.number), 0), rows.count - 1)], in: .tracks(title: "", rows), routeName: "queue-check")
            return await sounds(within: 20)
        // Todos los casos de `JumpCheck`, con su resultado.
        case "saltos":
            let check = JumpCheck(player: player, world: .init(
                play: { player.play(rows[$0], in: .tracks(title: "", rows), routeName: "queue-check") },
                song: { title in rows.firstIndex { $0.title == title } },
                system: {
                    let system = PlayerProbe.read()
                    return .init(isPlaying: system.isPlaying, song: rows.firstIndex { $0.title == system.title }, position: system.position)
                },
                pauseOutside: { PlayerProbe.pauseFromOutside() },
                movesSent: { PlayerTrace.report.filter { $0.method == "setCurrentPlaybackTime:" }.reduce(0) { $0 + $1.count } },
                mustStop: { !report.failures.isEmpty }
            ))
            await check.run()
            report.cases = check.results
            return "\(check.results.count { $0.problems.isEmpty }) bien de \(check.results.count)"
        case "sounds": return await sounds(within: step.number)
        case "wait":
            try? await Task.sleep(for: .seconds(step.number))
        // Como `wait`, y cuenta los repintados. Con el muestreador en marcha si se ha pedido
        // (`PRESTO_PROFILE_METRICS=queue.watch`).
        case "watch":
            BodyCount.countsInRelease = true
            BodyCount.reset()
            let interval = Metrics.begin("queue.watch")
            try? await Task.sleep(for: .seconds(step.number))
            interval.end()
            return BodyCount.counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        case "toggle": bar.actions.togglePlayPause?()
        case "next":
            bar.actions.next?()
        // Como el Centro de Control: el motor se entera por los avisos del sistema.
        case "outsidenext":
            do { try await PlayerProbe.skipFromOutside() } catch { return "error" }
        case "previous": bar.actions.previous?()
        case "seek": seek(to: step.number * (bar.nowPlaying?.duration ?? 0))
        // A tantos segundos del final, como al soltar la barra allí.
        case "tail": seek(to: (bar.nowPlaying?.duration ?? 0) - step.number)
        // Hasta que el motor pase a otra canción sin que nadie lo pida.
        case "changes":
            let before = player.engine?.queue.current?.id, began = elapsed
            let changed = await wait(step.number) { player.engine?.queue.current?.id != before }
            return changed ? String(format: "cambia a los %.2f s", elapsed - began) : "NO cambia"
        case "stops":
            let began = elapsed
            return await wait(step.number) { player.engineStatus == .stopped } ? String(format: "acaba a los %.2f s", elapsed - began) : "NO acaba"
        // Al motor directamente: por el ajuste quedaría guardado en las preferencias.
        case "crossfade": player.engine?.crossfade = step.number > 0 ? step.number : nil
        case "shuffle": bar.actions.toggleShuffle?()
        case "repeat": bar.actions.cycleRepeat?()
        case "autoplay": bar.isAutoplayOn = step.number > 0
        case "remove":
            guard let first = bar.queue.upcoming.first else { return "nada que quitar" }
            bar.actions.removeEntry?(first.id)
        case "append": player.enqueue(rows[Int(step.number)], in: .tracks(title: "", rows), next: false)
        case "playnext": player.enqueue(rows[Int(step.number)], in: .tracks(title: "", rows), next: true)
        case "last":
            guard let last = bar.queue.upcoming.last else { return "nada pendiente" }
            bar.actions.playEntry?(last.id)
        case "queue":
            UIAutomation.toggleQueue()
            return UIAutomation.isQueueVisible ? "abierta" : "cerrada"
        case "lyrics": UIAutomation.toggleLyrics()
        case "lyricsfull": UIAutomation.toggleLyricsFullScreen()
        // Sin animaciones, para saber si lo que se nota viene de ellas.
        case "still": UIAutomation.disablesAnimations = step.number > 0
        // El primer videoclip de la biblioteca, sin sonido y con escucha privada, tantos segundos; y se cierra.
        case "video": return await playVideo(for: step.number)
        case "route":
            guard let route = Route(name: step.value) else { return "no existe" }
            UIAutomation.select(section: route)
        // Una ventana tapada se compone más despacio: los tiempos de lo que se anima no valen igual.
        case "seen":
            let window = NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
            return "a la vista: \(window?.occlusionState.contains(.visible) == true); app delante: \(NSApp.isActive); pantalla bloqueada: \(PrestoAppDelegate.isScreenLocked)"
        case "snapshot":
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return "sin ventana" }
            let file = options.output.deletingPathExtension().appendingPathExtension("\(step.value).png")
            do { try WindowSnapshot.png(of: window).write(to: file) } catch { return "sin captura" }
        default: return "PASO DESCONOCIDO"
        }
        return "hecho"
    }

    /// Lo mismo que hace la barra al soltarla: enseña el sitio nuevo y luego lo pide.
    private static func seek(to seconds: Double) {
        guard var now = bar.nowPlaying, let duration = now.duration, duration > 0 else { return }
        let target = min(max(seconds, 0), duration)
        (now.position, now.positionDate) = (target, .now)
        bar.nowPlaying = now
        bar.actions.seek?(target / duration)
    }

    private static func playVideo(for seconds: Double) async -> String {
        let videos = AppEnvironment.shared.videos, video = videos.video
        guard let page = try? await AppEnvironment.shared.access.ready().client.fetch(.libraryMusicVideos(limit: 25)),
              let item = page.data.lazy.compactMap({ if case .video(let item)? = DisplayMapper.playable($0), item.catalogID != nil { item } else { nil } }).first else { return "no hay vídeos" }
        let began = elapsed
        videos.open(item, volume: 0)
        guard await wait(30, until: { video.phase == .playing && video.position > 0.5 }) else {
            videos.close()
            return "NO empieza"
        }
        let started = elapsed - began
        try? await Task.sleep(for: .seconds(seconds))
        let music = player.engineStatus.map { "\($0)" } ?? "sin motor"
        video.surface?.window?.performClose(nil)
        let closed = await wait(3) { !videos.isOpen }
        return String(format: "avanza a los %.2f s; mientras, la música: \(music); motor suelto al cerrar: \(closed)", started)
    }

    private static func sounds(within seconds: Double) async -> String {
        let began = elapsed
        let sounds = await wait(seconds) { player.engineStatus == .playing && player.engine?.hasPendingOrder == false }
        return sounds ? String(format: "suena a los %.2f s", elapsed - began) : "NO suena"
    }

    private static func wait(_ seconds: Double, until condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline, report.failures.isEmpty {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    // MARK: Lo que se apunta

    private static func sample() async {
        var nextMemory = 0.0, failureCount = 0
        while !Task.isCancelled {
            heartbeat.withLock { $0.at = .now }
            if !isMuted() {
                player.engine?.pause()
                report.notes.append("Se ha quitado el silencio del Mac: se para la prueba.")
                finish(code: 3)
            }
            if let engine = player.engine {
                if engine.failureCount != failureCount {
                    failureCount = engine.failureCount
                    report.failures.append(anonymous(engine.lastError.map { "\($0)" } ?? "sin detalle"))
                }
                let system = PlayerProbe.read()
                let shown = bar.nowPlaying
                let status: Double = switch engine.status { case .stopped: 0; case .loading: 1; case .playing: 2; case .paused: 3 }
                var row: [Double] = [elapsed, status, song(engine.currentTrack?.title), engine.position]
                row += [song(shown?.title), shown.map(position) ?? -1]
                row += [system.isPlaying ? 1 : 0, song(system.title), system.position ?? -1, Double(system.index ?? -1), Double(system.count)]
                row.append(Double(bar.queue.upcoming.count))
                report.samples.append(row.map { ($0 * 1000).rounded() / 1000 })
            }
            collectMetrics()
            if elapsed >= nextMemory {
                nextMemory += 10
                let reading = MemoryProbe.read()
                let row: [Double] = [elapsed, reading.appMB, reading.audioServiceMB, MemoryProbe.cpuMilliseconds()]
                report.memory.append(row.map { ($0 * 10).rounded() / 10 })
            }
            try? await Task.sleep(for: options.period)
        }
    }

    private static func position(_ shown: NowPlaying) -> Double {
        let elapsed = shown.isPlaying && !shown.isLoading ? shown.position + Date.now.timeIntervalSince(shown.positionDate) : shown.position
        return min(elapsed, shown.duration ?? elapsed)
    }

    private static func song(_ title: String?) -> Double { Double(rows.firstIndex { $0.title == title } ?? -1) }

    private static var lastMetric: UInt64 = 0

    /// `Metrics` solo recuerda las 300 últimas.
    private static func collectMetrics() {
        for sample in Metrics.recent where sample.id > lastMetric {
            lastMetric = sample.id
            guard sample.name.hasPrefix("player."), !["player.barUpdate", "player.paint"].contains(sample.name) else { continue }
            let at = elapsed - Date.now.timeIntervalSince(sample.date)
            report.engine.append(.init(at: (at * 1000).rounded() / 1000, what: "\(sample.name) \(anonymous(sample.detail)) \(sample.milliseconds.rounded()) ms"))
        }
    }

    private static func anonymous(_ text: String) -> String {
        rows.indices.reduce(text) { $0.replacingOccurrences(of: rows[$1].title, with: "canción \($1)") }
    }

    /// El dispositivo por el que sonaría está en silencio. Si no se puede saber, no lo está.
    private static func isMuted() -> Bool {
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return false }
        var muted = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted) == noErr && muted == 1
    }

    /// Un cuelgue del hilo principal no se puede contar desde él. A los quince segundos sin señales, se apunta
    /// dónde se quedó y se sale: la música no puede seguir sola.
    private static func watchForHangs(output: URL) {
        heartbeat.withLock { $0.at = .now }
        Task.detached {
            while true {
                try? await Task.sleep(for: .seconds(1))
                let last = heartbeat.withLock { $0 }
                guard ContinuousClock.now - last.at > .seconds(15) else { continue }
                try? Data(#"{"hung": true, "step": "\#(last.step)"}"#.utf8).write(to: output)
                exit(4)
            }
        }
    }

    private nonisolated static func ms(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }

    private static func finish(code: Int32) -> Never {
        MainThreadProfiler.writeReport()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try? encoder.encode(report).write(to: options.output, options: .atomic)
        try? AppEnvironment.shared.store.flushBlocking()
        exit(code)
    }
}
#endif
