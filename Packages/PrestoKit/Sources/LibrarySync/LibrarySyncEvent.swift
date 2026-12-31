import Foundation
import Store
import Synchronization

/// Qué parte de la biblioteca ha cambiado en la base de datos.
public enum LibraryChange: Sendable, Hashable {
    case albums, songs, artists
    /// La lista, los nombres, las carátulas o el orden de la barra lateral.
    case playlists
    /// Las pistas de una playlist.
    case playlist(id: String)
    /// Los fijados. No los trae la sincronización: solo cambian así cuando los toca el usuario.
    case pins
}

/// Avance de la lectura inicial: «sincronizando 1.200 de 3.050».
public struct LibrarySyncProgress: Sendable, Hashable {
    public enum Phase: Sendable, Hashable {
        case albums, playlists, artists, songs
        /// Pistas de las playlists. `completed` y `total` cuentan playlists.
        case playlistTracks
    }

    public let phase: Phase
    public let completed: Int
    public let total: Int
}

public enum LibrarySyncEvent: Sendable {
    /// `isInitial`: falta por leer alguna parte de la biblioteca, por primera vez o porque la
    /// lectura inicial se quedó a medias.
    case started(isInitial: Bool)
    /// Solo durante la lectura inicial.
    case progress(LibrarySyncProgress)
    /// Ya se puede leer de la base de datos. En la lectura inicial llega uno por página y otro al
    /// terminar cada lista, cuando ya consta como completa.
    case changed(Set<LibraryChange>)
    case finished(LibrarySyncSummary)
    case cancelled
    /// Lo guardado hasta ahora sigue ahí; la próxima sincronización continúa desde ese punto.
    case failed(any Error)
}

public struct LibrarySyncSummary: Sendable, Hashable {
    public let isInitial: Bool
    /// Vacío si no había nada nuevo.
    public let changes: Set<LibraryChange>
}

/// Reparte los avisos entre todos los que escuchan.
final class LibraryEventHub: Sendable {
    private struct State {
        var listeners: [UUID: AsyncStream<LibrarySyncEvent>.Continuation] = [:]
        var progress: LibrarySyncProgress?
    }

    private let state = Mutex(State())

    /// Sin límite de avisos pendientes: perder un `changed` dejaría una pantalla sin refrescar, y
    /// una lectura inicial completa produce unos cientos.
    func subscribe() -> AsyncStream<LibrarySyncEvent> {
        let (stream, continuation) = AsyncStream<LibrarySyncEvent>.makeStream(bufferingPolicy: .unbounded)
        let id = UUID()
        state.withLock { state in
            state.listeners[id] = continuation
            // Quien llega a mitad de la lectura inicial sabe enseguida por dónde va.
            if let progress = state.progress { continuation.yield(.progress(progress)) }
        }
        continuation.onTermination = { [weak self] _ in self?.state.withLock { $0.listeners[id] = nil } }
        return stream
    }

    var progress: LibrarySyncProgress? { state.withLock { $0.progress } }

    func send(_ event: LibrarySyncEvent) {
        let listeners = state.withLock { state in
            switch event {
            case .progress(let progress): state.progress = progress
            case .started, .finished, .cancelled, .failed: state.progress = nil
            case .changed: break
            }
            return Array(state.listeners.values)
        }
        for listener in listeners { listener.yield(event) }
    }

    /// Termina los flujos: a quien escuche no le va a llegar nada más.
    deinit { state.withLock { $0.listeners }.values.forEach { $0.finish() } }
}
