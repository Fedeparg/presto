import Observation

/// Qué canciones y artistas son favoritos, repartido por casillas para que un cambio solo repinte
/// las filas afectadas. Es la misma idea que `TrackMarks`.
///
/// Lo que no se sabe se da por no favorito: la estrella puede llegar un instante después que la fila.
@MainActor
public final class FavoriteMarks {
    @MainActor
    @Observable
    final class Slot {
        fileprivate(set) var ids: Set<String> = []
    }

    private static let count = 512
    private var slots: [Int: Slot] = [:]

    public init() {}

    /// Leerlo desde el `body` de una vista la suscribe a sus cambios.
    public func isFavorite(track id: String) -> Bool { slot(for: id).ids.contains(id) }
    public func isFavorite(artist id: String) -> Bool { isFavorite(track: Self.key(artist: id)) }

    public func set(track id: String, _ isFavorite: Bool) {
        let slot = slot(for: id)
        guard slot.ids.contains(id) != isFavorite else { return }
        if isFavorite { slot.ids.insert(id) } else { slot.ids.remove(id) }
    }

    public func set(artist id: String, _ isFavorite: Bool) { set(track: Self.key(artist: id), isFavorite) }

    public func removeAll() {
        for slot in slots.values where !slot.ids.isEmpty { slot.ids = [] }
    }

    private static func key(artist id: String) -> String { "artist:" + id }

    private func slot(for id: String) -> Slot {
        let index = Int(UInt(bitPattern: id.hashValue) % UInt(Self.count))
        if let slot = slots[index] { return slot }
        let slot = Slot()
        slots[index] = slot
        return slot
    }
}
