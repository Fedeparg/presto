import Engine
import Foundation
@preconcurrency import MusicKit
import ObjectiveC

/// Las maneras de que una canción arranque en cuanto carga, una detrás de otra con las mismas canciones: cuál suena antes,
/// y si empieza por donde se le ha pedido.
extension Probe {
    private enum Way: String, CaseIterable {
        case steps = "preparar, esperar y sonar"
        case queued = "preparar y sonar seguidos"
        case stepsFrom60 = "al 60: preparar, esperar, mover y sonar"
        case entryFrom60 = "al 60: sitio en la entrada, preparar y sonar seguidos"
        case queuedFrom60 = "al 60: preparar, mover y sonar seguidos"

        var place: Double { self == .steps || self == .queued ? 0 : 60 }
    }

    func loading(_ s: [PlayableTrack]) async {
        // El motor tomaría estas canciones por algo que ha puesto otro, y las pararía. El volumen se queda a cero.
        engine = nil
        let orders = LoadingOrders()
        guard orders.isAvailable else { return log("FALLO: este macOS no deja dar la orden de sonar mientras carga") }
        // La primera vuelta carga las canciones, y no se compara con las demás.
        for round in 0..<4 {
            for (i, way) in Way.allCases.enumerated() {
                let track = s[(i + round) % s.count]
                do { try await start(track, way, orders, round: round) } catch { log("FALLO \(way.rawValue): \(error)") }
                system.pause()
                await pause(0.7)
            }
        }
        await repeatsFromTheEntry(s[0], orders)
    }

    private func start(_ track: PlayableTrack, _ way: Way, _ orders: LoadingOrders, round: Int) async throws {
        guard Shell.isMacMuted else {
            log("MAC SIN SILENCIAR: paro sin reproducir nada más")
            log.finish()
        }
        let song = try JSONDecoder().decode(Song.self, from: JSONSerialization.data(withJSONObject: [
            "id": track.id, "type": "songs", "attributes": ["name": track.title, "playParams": ["id": track.id, "kind": "song"]],
        ]))
        _ = watch.take()
        let began = Date()
        system.queue = ApplicationMusicPlayer.Queue([MusicPlayer.Queue.Entry(song, startTime: way == .entryFrom60 ? 60 : nil)])
        switch way {
        case .steps, .stepsFrom60:
            try await system.onMainThread { try await $0.prepareToPlay() }
            if way.place > 0 { system.playbackTime = way.place }
            try await system.onMainThread { try await $0.play() }
        case .queued, .entryFrom60: try await orders.prepareAndPlay()
        case .queuedFrom60:
            // La orden de mover, detrás de la de preparar y delante de la de sonar.
            try await orders.prepareAndPlay(movingTo: way.place)
        }
        let returned = Date().timeIntervalSince(began) * 1000, stall = watch.take()
        await pause(2)
        let position = system.playbackTime, passed = Date().timeIntervalSince(began)
        measures.append(("\(way.rawValue) (\(round == 0 ? "sin cargar" : "vuelta \(round)"))", began, nil, false))
        // Si no ha empezado donde se le ha pedido, aquí no sale lo que tarda, sino otra cosa.
        log("\(way.rawValue): vuelve a los \(Int(returned)) ms · peor atasco \(Int(stall)) ms · a los \(String(format: "%.2f", passed)) s va por \(String(format: "%.2f", position)) · arrancó a los \(Int((passed - (position - way.place)) * 1000)) ms · \(system.state.playbackStatus)")
        played.append(track.title)
    }

    /// Con «repetir una», ¿vuelve al principio o al sitio de la entrada?
    private func repeatsFromTheEntry(_ track: PlayableTrack, _ orders: LoadingOrders) async {
        guard let duration = track.duration, duration > 90 else { return }
        system.state.repeatMode = .one
        do { try await start(track, .entryFrom60, orders, round: 9) } catch { return log("FALLO repetir: \(error)") }
        system.playbackTime = duration - 3
        await pause(6)
        log("repetir una con el sitio en la entrada: tras el final va por \(String(format: "%.2f", system.playbackTime)) (cerca de 3, del principio; cerca de 63, del sitio)")
        system.state.repeatMode = MusicPlayer.RepeatMode.none
    }
}
