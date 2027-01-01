import Metrics
import MusicKit

/// Carga la biblioteca del sistema antes de que haga falta, fuera del hilo principal.
///
/// Si no, la carga MusicKit al mirar qué canciones hay en la cola del sistema, en el hilo que se lo pida. En `MusicKitBackend` es
/// siempre el principal, que se quedaba parado medio segundo al poco de empezar a sonar (medido). Esta petición no encuentra
/// nada, pero la carga igual, en su propio hilo. Es la biblioteca: no toca el reproductor.
enum SystemLibrary {
    /// Solo la primera vez hace algo, y vuelve en el acto.
    static func load() { _ = loading }

    private static let loading = Task.detached(priority: .utility) {
        guard MusicAuthorization.currentStatus == .authorized else { return }
        let start = ContinuousClock.now
        var request = MusicLibraryRequest<Song>()
        request.filter(matching: \.id, equalTo: "0")
        request.limit = 1
        _ = try? await request.response()
        Metrics.event("player.systemLibrary", "\(Int((ContinuousClock.now - start).seconds * 1000)) ms")
    }
}
