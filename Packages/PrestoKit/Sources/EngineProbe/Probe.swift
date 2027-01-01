import Engine
import Foundation
import Metrics
@preconcurrency import MusicKit

@MainActor
final class Probe {
    let log: ProbeLog
    private let tokenFile: String
    var engine: PlayerEngine!
    private var api: ProbeAPI!
    var measures: [(name: String, start: Date, engineMS: Double?, isSeek: Bool)] = []
    let watch = MainThreadWatch()
    var played: [String] = []
    let system = ApplicationMusicPlayer.shared

    init(log: ProbeLog, tokenFile: String) {
        self.log = log
        self.tokenFile = tokenFile
    }

    func run(_ scenarios: Set<String>) async {
        let session = MusicSession()
        guard session.access == .authorized else { return log("SIN PERMISO de Apple Music: \(session.access). No se reproduce nada.") }
        guard let data = FileManager.default.contents(atPath: tokenFile),
              let token = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["t"] as? String
        else { return log("FALLO: no hay token de app") }
        do {
            let userToken = try await session.userToken(developerToken: token)
            api = ProbeAPI(appToken: token, userToken: userToken)
        } catch { return log("FALLO: token de usuario") }

        memory("al abrir")
        engine = PlayerEngine(developerToken: { token })
        engine.volume = 0
        log("volumen propio disponible: \(engine.isVolumeControlAvailable) · puesto a \(engine.volume)")

        let recent = (try? await api.recentTracks()) ?? []
        log("historial antes: \(recent.map(\.name))")
        // Siempre en el mismo orden, para que dos pasadas usen las mismas canciones.
        // Sin repetidas: el historial puede traer la misma canción de dos discos.
        var seen = Set<String>()
        let songs = Array(recent.filter { seen.insert($0.name).inserted }.compactMap(\.track).filter(\.isPlayable).prefix(4)).sorted { $0.id < $1.id }
        guard songs.count == 4 else { return log("FALLO: no hay cuatro canciones en el historial") }

        if scenarios.contains("formatos") { await formats(songs) }
        if scenarios.contains("principal") { await main(songs) }
        if scenarios.contains("anticipo") { await leads(songs) }
        if scenarios.contains("cola") { await queueOperations(songs) }
        if scenarios.contains("volumen") { await volume(songs) }
        if scenarios.contains("biblioteca") { await library(songs) }
        if scenarios.contains("emisora") { await station() }
        // El último: se queda sin motor.
        if scenarios.contains("arranque") { await loading(songs) }

        memory("al final, con la cola cargada")
        if let engine { engine.stop() } else { system.stop() }
        await pause(2)
        await report()
    }

    // MARK: Escenarios

    private func main(_ s: [PlayableTrack]) async {
        await measure("clic en frío") { $0.play(s) }
        memory("sonando la primera")
        await pause(1)
        await measure("siguiente de la cola") { $0.skipToNext() }
        await measure("anterior") { $0.skipToPrevious() }
        await measure("clic sin preparar") { $0.play([s[1], s[3], s[0]], startingAt: 1) }

        await measure("clic con el ratón encima 1,2 s", preparing: s[2], for: 1.2) { $0.play([s[2], s[0], s[1]]) }
        for t in [s[2], s[3], s[0]] {
            engine.prepare(t)
            await pause(0.2)
        }
        await pause(1.2)
        log("tres preparadas a 200 ms, en el sistema: \(systemQueue)")
        await measure("clic en la última de tres preparadas") { $0.play([s[0], s[1]]) }

        engine.pause()
        await pause(0.7)
        await measure("reanudar") { $0.resume() }
        await measure("salto al segundo 60", metric: "player.seek") { $0.seek(to: 60) }

        await naturalEnd()
        engine.clearUpcoming()
        await pause(0.7)
        engine.seek(to: (engine.duration ?? 200) - 3)
        await pause(5.5)
        log("fin de lista: estado \(engine.status) · actual \(engine.currentTrack?.title ?? "ninguna") · historial \(engine.queue.history.map(\.track.title))")

        // Parado y sin nada en la cola: el ratón pasa por tres filas y se pulsa la última.
        engine.stop()
        await pause(0.5)
        for t in [s[1], s[3], s[2]] {
            engine.prepare(t)
            await pause(0.2)
        }
        await pause(2)
        log("preparada estando parado: \(systemQueue) · cola visible vacía: \(engine.queue.isEmpty)")
        await measure("clic preparado estando parado") { $0.play([s[2], s[3]]) }
    }

    /// Canciones que este proceso todavía no ha cargado: es el caso real de pasar el ratón por una lista.
    private func leads(_ s: [PlayableTrack]) async {
        await measure("empezar") { $0.play([s[0]]) }
        await pause(1.5)
        await measure("ratón encima 0,8 s", preparing: s[1], for: 0.8) { $0.play([s[1]]) }
        await pause(1.5)
        await measure("ratón encima 0,5 s", preparing: s[2], for: 0.5) { $0.play([s[2]]) }
        await pause(1.5)
        await measure("ratón encima 0,3 s", preparing: s[3], for: 0.3) { $0.play([s[3]]) }
        await pause(1.5)
        log("  (la siguiente ya se ha cargado antes en este proceso)")
        await measure("ratón encima 0,15 s", preparing: s[1], for: 0.15) { $0.play([s[1]]) }
    }

    private func naturalEnd() async {
        let before = engine.currentTrack?.title
        engine.seek(to: (engine.duration ?? 200) - 4)
        await engine.waitForPendingOrder()
        var last = system.playbackTime, lastMoved = Date(), stall = 0.0
        let deadline = Date().addingTimeInterval(8)
        var end: Date?
        while Date() < deadline {
            let now = system.playbackTime
            if now != last {
                stall = max(stall, Date().timeIntervalSince(lastMoved))
                if now < last - 10 { end = lastMoved }
                last = now
                lastMoved = Date()
            }
            if end != nil, now > 1.2 { break }
            await pause(0.004)
        }
        if let end { measures.append(("fin natural → siguiente", end, stall * 1000, false)) }
        log("fin natural: \(before ?? "?") → \(engine.currentTrack?.title ?? "?") · mayor parón del reloj \(Int(stall * 1000)) ms · \(engine.status)")
        if let title = engine.currentTrack?.title { played.append(title) }
        await pause(0.8)
        log("  ventana tras el cambio: \(systemQueue)")
    }

    private func queueOperations(_ s: [PlayableTrack]) async {
        await measure("cola: empezar") { $0.play([s[0], s[1], s[2], s[3]]) }
        await pause(0.6)
        await edit("reproducir a continuación") { $0.playNext([s[3]]) }
        await edit("quitar la primera pendiente") { $0.remove($0.queue.upcoming[0].id) }
        await edit("mover la última al principio") { $0.moveUpcoming($0.queue.upcoming.last!.id, to: 0) }
        await edit("añadir al final") { $0.append([s[0]]) }
        await edit("aleatorio puesto") { $0.setShuffled(true) }
        await edit("aleatorio quitado") { $0.setShuffled(false) }
        await edit("repetir todo, sin pendientes") { $0.clearUpcoming(); $0.setRepeatMode(.all) }
        await edit("sin repetir, vacía") { $0.setRepeatMode(.off) }

        engine.playNext([s[1]])
        engine.setRepeatMode(.one)
        await pause(0.7)
        engine.seek(to: (engine.duration ?? 200) - 3)
        await pause(5)
        log("repetir una: tras el final suena \(system.queue.currentEntry?.title ?? "?") en \(String(format: "%.1f", system.playbackTime)) s · motor: \(engine.currentTrack?.title ?? "?") \(engine.status)")
        await measure("siguiente con repetir una") { $0.skipToNext() }
        engine.setRepeatMode(.off)

        // Una pista que Apple no reconoce en mitad de la cola.
        let ghost = PlayableTrack(id: "1", kind: .song, playParams: .init(id: "1", kind: "song"), title: "Inexistente", duration: 100)
        await edit("pista inexistente a continuación") { $0.playNext([ghost]); $0.append([s[0]]) }
        engine.skipToNext()
        await engine.waitForPendingOrder()
        await pause(0.5)
        log("saltar a la inexistente: \(engine.status) · error \(engine.lastError.map { "\($0)" } ?? "ninguno") · \(systemQueue)")
        await measure("siguiente tras el error") { $0.skipToNext(); if $0.status == .paused { $0.resume() } }
    }

    /// Edita la cola y comprueba que el sistema la refleja sin que la actual deje de sonar.
    private func edit(_ name: String, _ change: (PlayerEngine) -> Void) async {
        let before = system.playbackTime, start = Date()
        _ = watch.take()
        change(engine)
        await pause(1.1)
        let drift = (system.playbackTime - before) - Date().timeIntervalSince(start)
        let expected = [engine.queue.current?.track.title].compactMap(\.self) + engine.queue.next(2).map(\.track.title)
        let entries = system.queue.entries
        let index = entries.firstIndex { $0.id == system.queue.currentEntry?.id } ?? 0
        let actual = entries[index...].map(\.title)
        log("\(actual == expected ? "BIEN" : "MAL ") \(name): \(systemQueue) · desfase del reloj \(Int(drift * 1000)) ms · peor atasco \(String(format: "%.0f", watch.take())) ms\(actual == expected ? "" : " · esperado \(expected)")")
    }

    private func volume(_ s: [PlayableTrack]) async {
        await measure("volumen: empezar a 0") { $0.play([s[1], s[2], s[0]]) }
        guard Shell.isMacMuted else { return log("MAC SIN SILENCIAR: no se toca el volumen") }
        let system = Shell.run("/usr/bin/osascript", ["-e", "output volume of (get volume settings)"])
        log("volumen propio a 0,02 (volumen del sistema \(system))")
        engine.volume = 0.02
        await pause(1)
        await measure("volumen: siguiente") { $0.skipToNext() }
        await measure("volumen: cola nueva") { $0.play([s[3]]) }
        log("volumen propio a 0 (volumen del sistema \(Shell.run("/usr/bin/osascript", ["-e", "output volume of (get volume settings)"])))")
        engine.volume = 0
        await pause(0.7)
    }

    private func library(_ s: [PlayableTrack]) async {
        // Se busca en las 50 últimas del historial una que además esté en la biblioteca.
        var recent: [ProbeAPI.Resource] = []
        for offset in stride(from: 0, to: 50, by: 10) {
            recent += (try? await api.get("/v1/me/recent/played/tracks?limit=10&offset=\(offset)")) ?? []
        }
        let ids = recent.filter { $0.type == "songs" }.map(\.id).joined(separator: ",")
        let resources = (try? await api.get("/v1/catalog/es/songs?ids=\(ids)&relate=library")) ?? []
        var candidate: PlayableTrack?
        for r in resources {
            let related = ((r.json["relationships"] as? [String: Any])?["library"] as? [String: Any])?["data"] as? [[String: Any]]
            guard let id = related?.first?["id"] as? String, let t = r.track else { continue }
            candidate = PlayableTrack(id: id, kind: .librarySong, playParams: .init(id: id, kind: "song", catalogID: t.id, isLibrary: true),
                                      title: t.title, artist: t.artist, album: t.album, duration: t.duration)
        }
        guard let candidate else { return log("biblioteca: ninguna de las \(recent.count) últimas del historial está en la biblioteca; no se reproduce ninguna") }
        log("biblioteca: \(candidate.title) (\(candidate.id))")
        await measure("canción de la biblioteca") { $0.play([candidate, s[0]]) }
        log("  en el sistema: \(systemQueue)")
    }

    private func station() async {
        guard let station = (try? await api.get("/v1/catalog/es/stations/ra.978194965"))?.first?.track else { return log("emisora: no la da la API") }
        await measure("emisora en directo") { $0.play([station]) }
        for _ in 0..<4 {
            log("  reloj \(String(format: "%.2f", system.playbackTime)) · estado \(system.state.playbackStatus) · entradas \(system.queue.entries.count) · «\(engine.stationNowPlaying ?? "—")»")
            await pause(0.7)
        }
        engine.pause()
        await pause(0.7)
        log("  en pausa: \(engine.status)")
    }

    /// Qué JSON mínimo acepta MusicKit. Solo prepara: no suena nada ni entra en el historial.
    private func formats(_ s: [PlayableTrack]) async {
        func attempt(_ name: String, _ json: [String: Any], station: Bool = false) async {
            do {
                let data = try JSONSerialization.data(withJSONObject: json)
                let entry: MusicPlayer.Queue.Entry = station
                    ? .init(try JSONDecoder().decode(Station.self, from: data)) : .init(try JSONDecoder().decode(Song.self, from: data))
                system.queue = ApplicationMusicPlayer.Queue([entry])
                let start = Date()
                try await system.onMainThread { try await $0.prepareToPlay() }
                let item = system.queue.currentEntry?.item?.id.rawValue ?? "sin elemento"
                log("SÍ \(name) (\(Int(Date().timeIntervalSince(start) * 1000)) ms) → «\(system.queue.currentEntry?.title ?? "?")» \(item)")
            } catch { log("NO \(name): \(String("\(error)".prefix(140)))") }
        }
        func resource(_ id: String, _ type: String, _ attributes: [String: Any]) -> [String: Any] { ["id": id, "type": type, "attributes": attributes] }
        let c = s[0]
        await attempt("songs {playParams{id,kind}} sin name", resource(c.id, "songs", ["playParams": ["id": c.id, "kind": "song"]]))
        await attempt("songs {name, playParams{id}} sin kind", resource(c.id, "songs", ["name": c.title, "playParams": ["id": c.id]]))
        await attempt("songs {name, playParams{id,kind}}", resource(c.id, "songs", ["name": c.title, "playParams": ["id": c.id, "kind": "song"]]))
        if let l = (try? await api.get("/v1/me/library/songs?limit=5"))?.first(where: { $0.track?.playParams?.catalogID != nil })?.track, let catalog = l.playParams?.catalogID {
            await attempt("library-songs {name, playParams{id,kind}}", resource(l.id, "library-songs", ["name": l.title, "playParams": ["id": l.id, "kind": "song"]]))
            await attempt("library-songs {… isLibrary}", resource(l.id, "library-songs", ["name": l.title, "playParams": ["id": l.id, "kind": "song", "isLibrary": true]]))
            await attempt("library-songs {… isLibrary, catalogId}", resource(l.id, "library-songs", ["name": l.title, "playParams": ["id": l.id, "kind": "song", "isLibrary": true, "catalogId": catalog]]))
        }
        let radio = "ra.978194965"
        await attempt("stations {name, playParams{id,kind}}", resource(radio, "stations", ["name": "Radio", "playParams": ["id": radio, "kind": "radioStation"]]), station: true)
        await attempt("stations {name, isLive, playParams{id,kind,format,stationHash,hasDrm,mediaType}}", resource(radio, "stations", ["name": "Radio", "isLive": true, "playParams": ["id": radio, "kind": "radioStation", "format": "stream", "stationHash": "CgkIBRoFlaS40gMQBA", "hasDrm": true, "mediaType": 0]]), station: true)
    }

    // MARK: Medir

    /// Da una orden, espera a que suene y apunta lo que dice el motor. Lo que dice el servicio
    /// de audio se añade al final, cuando se lee su registro.
    private func measure(
        _ name: String, metric: String = "player.timeToSound", preparing track: PlayableTrack? = nil, for lead: Double = 0,
        _ order: (PlayerEngine) -> Void
    ) async {
        guard Shell.isMacMuted else {
            log("MAC SIN SILENCIAR: paro sin reproducir «\(name)»")
            engine.stop()
            log.finish()
        }
        if let track {
            engine.prepare(track)
            await pause(lead)
        }
        await pause(0.05)
        Metrics.reset()
        _ = watch.take()
        let start = Date()
        order(engine)
        let returned = Date().timeIntervalSince(start) * 1000
        await engine.waitForPendingOrder()
        let samples = Metrics.recent
        measures.append((name, start, samples.last { $0.name == metric }?.milliseconds, metric == "player.seek"))
        let path = samples.filter { $0.name == metric || $0.name.contains("Failed") || $0.name.contains("error") }.map { "\($0.name) \($0.detail)" }
        log("\(name): \(engine.currentTrack?.title ?? "—") · \(engine.status) · la orden vuelve en \(String(format: "%.1f", returned)) ms · peor atasco \(String(format: "%.0f", watch.take())) ms · \(path)\(engine.lastError.map { " · ERROR \($0)" } ?? "")")
        if let title = engine.currentTrack?.title { played.append(title) }
        await pause(0.5)
    }

    private func report() async {
        log("leyendo el registro del servicio de audio…")
        let service = AudioServiceLog(since: log.started)
        log("TIEMPOS: escenario | primer audio según el servicio (ms) | reloj asentado según el motor (ms)")
        for m in measures {
            let real = service.milliseconds(after: m.start, seek: m.isSeek).map { String(Int($0)) } ?? "—"
            log("  \(m.name) | \(real) | \(m.engineMS.map { String(Int($0)) } ?? "—")")
        }
        log("VOLUMEN según el servicio:")
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        var last = ""
        for v in service.volumes where v.text != last {
            log("  \(formatter.string(from: v.date)) \(v.text)")
            last = v.text
        }
        log("arranques de audio: \(service.firstFrames.count) · canciones pedidas: \(played)")
        await pause(15)
        log("historial después: \(((try? await api.recentTracks()) ?? []).map(\.name))")
    }

    private var systemQueue: String {
        let current = system.queue.currentEntry?.id
        return system.queue.entries.map { $0.id == current ? "[\($0.title)]" : $0.title }.joined(separator: " · ")
    }

    private func memory(_ moment: String) {
        let r = MemoryProbe.read()
        log(String(format: "memoria \(moment): app %.1f MB + servicio de audio %.1f MB = %.1f MB", r.appMB, r.audioServiceMB, r.totalMB))
    }

    func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
}
