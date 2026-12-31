import Foundation
import Metrics
import PrestoUI

/// Da al panel de letra la de la canción que suena.
///
/// Solo trabaja cuando la interfaz se lo pide (`show`), que es al abrir el panel y en cada
/// cambio de canción con él abierto. Cerrado, no pide nada ni guarda nada en memoria.
@MainActor
final class LyricsService {
    private let bar: PlayerBarModel
    private let repository: LyricsRepository
    /// Canción cuya letra está puesta o pidiéndose.
    private var song: LyricsSongID?
    private var task: Task<Void, Never>?

    init(bar: PlayerBarModel, repository: LyricsRepository) {
        self.bar = bar
        self.repository = repository
    }

    /// Pone en `bar.lyrics` la letra de lo que suena. Se puede llamar tantas veces como haga
    /// falta: con la misma canción no repite nada, salvo que hubiera fallado.
    func show() {
        guard let now = bar.nowPlaying else { return settle(.unavailable, for: nil) }
        guard !now.isLive, let next = LyricsSongID(trackIDs: now.trackIDs) else {
            // Una tarjeta cuyas canciones aún se están pidiendo: ya llegará la canción.
            return settle(now.isLoading && now.trackIDs.isEmpty ? .loading : .unavailable, for: now.id)
        }
        if next == song {
            if case .failed = bar.lyrics.state {} else { return show(bar.lyrics.state, for: now.id) }
        }
        task?.cancel()
        task = nil
        song = next
        if let result = repository.cached(next) { return show(Self.state(result), for: now.id) }
        bar.lyrics.show(.loading, for: now.id)
        task = Task { [weak self, repository] in
            let state: LyricsState
            do {
                state = Self.state(try await repository.load(next))
            } catch is CancellationError {
                return
            } catch {
                Metrics.event("lyrics.failed", "\(error)")
                state = .failed
            }
            // Una respuesta que llega tarde, de una canción que ya no suena, no pinta nada.
            guard let self, !Task.isCancelled, self.song == next else { return }
            self.task = nil
            self.show(state, for: self.bar.lyrics.entryID)
        }
    }

    /// Si se ha buscado y no hay, el botón de la letra se apaga para lo que queda de canción.
    private func show(_ state: LyricsState, for entryID: String?) {
        bar.lyrics.show(state, for: entryID)
        if case .unavailable = state, let entryID, bar.nowPlaying?.id == entryID { bar.nowPlaying?.hasLyrics = false }
    }

    /// El panel se ha cerrado: se olvida la letra y lo que se estuviera pidiendo.
    func hide() {
        task?.cancel()
        task = nil
        song = nil
    }

    private func settle(_ state: LyricsState, for entryID: String?) {
        hide()
        bar.lyrics.show(state, for: entryID)
    }

    private static func state(_ result: LyricsRepository.Result) -> LyricsState {
        switch result {
        case .lyrics(let lyrics): .ready(lyrics)
        case .none: .unavailable
        }
    }
}
