import Engine
import Foundation
import Metrics
import Observation
import PrestoUI

/// Une el motor del reproductor con la barra que lo enseña.
@MainActor
public final class PlayerCoordinator {
    /// Lo que pinta la barra del reproductor.
    public let bar = PlayerBarModel()

    private let makeEngine: @MainActor () -> PlayerEngine
    /// El motor se crea con la primera reproducción: crearlo arranca el servicio de audio del
    /// sistema, y no tiene sentido pagar ese arranque si solo se va a mirar la biblioteca.
    private var engine: PlayerEngine?

    init(makeEngine: @escaping @MainActor () -> PlayerEngine) {
        self.makeEngine = makeEngine
    }

    /// Reproduce una fila dentro de su página: la cola es el resto de la página.
    func play(_ row: TrackRow, in content: PageContent?, routeName: String) {
        let queue = PlayableMapper.queue(startingAt: row, in: content)
        Metrics.event("player.requested", "\(routeName) · \(queue.tracks.count)")
        guard !queue.tracks.isEmpty else { return }
        // La barra cambia en el mismo fotograma del clic, sin esperar al motor: la primera orden
        // ocupa el hilo principal mientras arranca el reproductor del sistema (medido: la barra
        // tardaba 168 ms en enterarse).
        let first = queue.tracks[queue.start]
        bar.nowPlaying = PlayableMapper.nowPlaying(
            first, stationTitle: nil, isPlaying: false, position: 0, duration: first.duration,
            isShuffled: engine?.isShuffled ?? false, repeatMode: engine?.repeatMode ?? .off
        )
        activeEngine().play(queue.tracks, startingAt: queue.start)
    }

    private func activeEngine() -> PlayerEngine {
        if let engine { return engine }
        let interval = Metrics.begin("player.engineStart")
        let engine = makeEngine()
        self.engine = engine
        bar.actions = PlayerBarActions(
            togglePlayPause: { [weak engine] in engine?.togglePlayPause() },
            next: { [weak engine] in engine?.skipToNext() },
            previous: { [weak engine] in engine?.skipToPrevious() },
            toggleShuffle: { [weak engine] in
                guard let engine else { return }
                engine.setShuffled(!engine.isShuffled)
            },
            cycleRepeat: { [weak engine] in
                guard let engine else { return }
                let next: Engine.RepeatMode = switch engine.repeatMode {
                case .off: .all
                case .all: .one
                case .one: .off
                }
                engine.setRepeatMode(next)
            },
            seek: { [weak self] fraction in self?.seek(toFraction: fraction) }
        )
        observe(engine)
        interval.end()
        return engine
    }

    private func seek(toFraction fraction: Double) {
        guard let engine, let duration = engine.duration, duration > 0 else { return }
        let target = min(max(fraction, 0), 1) * duration
        engine.seek(to: target)
        // El motor tarda unas decenas de milisegundos en dar la posición nueva: la barra no espera.
        bar.nowPlaying?.position = target
        bar.nowPlaying?.positionDate = .now
    }

    /// Vuelve a pintar la barra cada vez que cambia algo del motor que la barra enseña.
    private func observe(_ engine: PlayerEngine) {
        withObservationTracking {
            _ = engine.status
            _ = engine.queue
            _ = engine.stationNowPlaying
        } onChange: { [weak self, weak engine] in
            Task { @MainActor in
                guard let self, let engine else { return }
                self.refresh(from: engine)
                self.observe(engine)
            }
        }
    }

    private func refresh(from engine: PlayerEngine) {
        guard let track = engine.currentTrack else {
            bar.nowPlaying = nil
            return
        }
        let interval = Metrics.begin("player.barUpdate")
        let position: TimeInterval
        switch engine.status {
        case .loading, .stopped:
            position = 0
        case .paused:
            // Preguntarle la posición al sistema recién pausado ocupa el hilo principal 35–49 ms
            // (medido). La barra ya sabe por dónde iba: se queda donde estaba.
            if let shown = bar.nowPlaying, shown.id == track.id {
                position = shown.position + (shown.isPlaying ? max(0, Date.now.timeIntervalSince(shown.positionDate)) : 0)
            } else {
                position = engine.position
            }
        case .playing:
            position = engine.position
        }
        bar.nowPlaying = PlayableMapper.nowPlaying(
            track,
            stationTitle: engine.stationNowPlaying,
            isPlaying: engine.status == .playing,
            position: position,
            duration: engine.duration,
            isShuffled: engine.isShuffled,
            repeatMode: engine.repeatMode
        )
        interval.end("\(engine.status)")
    }
}
