import Observation

/// Cómo se marca en una lista la canción que suena.
enum TrackMark: Hashable, Sendable {
    case loading, playing, paused

    init(_ nowPlaying: NowPlaying) {
        self = !nowPlaying.isPlaying ? .paused : nowPlaying.isLoading ? .loading : .playing
    }
}

/// Marca de cada canción, repartida para que al cambiar de canción solo se repinten la
/// fila que deja de sonar y la que empieza.
///
/// Si todas las filas observaran «el identificador que suena», cada cambio las repintaría
/// todas. Aquí cada fila observa solo la casilla que le toca por su identificador, y un
/// cambio escribe únicamente en las casillas afectadas. Son pocas y fijas, así que no hay
/// que saber qué filas existen ni liberar nada; de vez en cuando dos canciones comparten
/// casilla y una fila de más vuelve a calcular su icono, sin cambiarlo.
@MainActor
final class TrackMarks {
    @MainActor
    @Observable
    final class Slot {
        fileprivate(set) var marks: [String: TrackMark] = [:]
    }

    private static let count = 512
    private var slots: [Int: Slot] = [:]
    private var markedIDs: Set<String> = []

    /// Marca de una canción. Leerla desde el `body` de una vista la suscribe a sus cambios.
    func mark(for id: String) -> TrackMark? { slot(for: id).marks[id] }

    func update(ids: [String], mark: TrackMark?) {
        let updated = mark == nil ? [] : Set(ids)
        for id in markedIDs.subtracting(updated) { slot(for: id).marks[id] = nil }
        for id in updated {
            let slot = slot(for: id)
            if slot.marks[id] != mark { slot.marks[id] = mark }
        }
        markedIDs = updated
    }

    private func slot(for id: String) -> Slot {
        let index = Int(UInt(bitPattern: id.hashValue) % UInt(Self.count))
        if let slot = slots[index] { return slot }
        let slot = Slot()
        slots[index] = slot
        return slot
    }
}
