import Observation

/// Qué canciones, álbumes, playlists y artistas son favoritos, repartido por casillas para que un cambio solo repinte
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
    public func isFavorite(album id: String) -> Bool { isFavorite(track: Self.key(album: id)) }
    public func isFavorite(playlist id: String) -> Bool { isFavorite(track: Self.key(playlist: id)) }

    /// Lo mismo con lo que representa una tarjeta.
    public func isFavorite(_ card: MediaCard) -> Bool {
        switch card.route {
        case .album(let id, _): return isFavorite(album: id)
        case .playlist(let id, _): return isFavorite(playlist: id)
        case .artist(let id, _): return isFavorite(artist: id)
        case nil: if case .track(let track) = card.playable { return isFavorite(track: track.id) } else { return false }
        default: return false
        }
    }

    /// Una canción con «Sugerir menos». Nada es a la vez eso y favorito.
    public func isSuggestedLess(track id: String) -> Bool { isFavorite(track: Self.key(suggestedLess: id)) }
    public func setSuggestedLess(track id: String, _ isLess: Bool) { set(track: Self.key(suggestedLess: id), isLess) }

    /// One of the most played of its album, when it is not known with the row (`TrackRow.isPopular`): in the albums of the library.
    public func isPopular(track id: String) -> Bool { isFavorite(track: Self.key(popular: id)) }
    public func setPopular(track id: String, _ isPopular: Bool) { set(track: Self.key(popular: id), isPopular) }

    /// Lo mismo con un álbum o una playlist. Ni los artistas ni las emisoras lo tienen.
    public func isSuggestedLess(_ card: MediaCard) -> Bool {
        switch card.route {
        case .album(let id, _): return isSuggestedLess(track: Self.key(album: id))
        case .playlist(let id, _): return isSuggestedLess(track: Self.key(playlist: id))
        case nil: if case .track(let track) = card.playable { return isSuggestedLess(track: track.id) } else { return false }
        default: return false
        }
    }
    public func setSuggestedLess(album id: String, _ isLess: Bool) { setSuggestedLess(track: Self.key(album: id), isLess) }
    public func setSuggestedLess(playlist id: String, _ isLess: Bool) { setSuggestedLess(track: Self.key(playlist: id), isLess) }

    public func set(track id: String, _ isFavorite: Bool) {
        let slot = slot(for: id)
        guard slot.ids.contains(id) != isFavorite else { return }
        if isFavorite { slot.ids.insert(id) } else { slot.ids.remove(id) }
    }

    public func set(artist id: String, _ isFavorite: Bool) { set(track: Self.key(artist: id), isFavorite) }
    public func set(album id: String, _ isFavorite: Bool) { set(track: Self.key(album: id), isFavorite) }
    public func set(playlist id: String, _ isFavorite: Bool) { set(track: Self.key(playlist: id), isFavorite) }

    public func removeAll() {
        for slot in slots.values where !slot.ids.isEmpty { slot.ids = [] }
    }

    private static func key(artist id: String) -> String { "artist:" + id }
    private static func key(album id: String) -> String { "album:" + id }
    private static func key(playlist id: String) -> String { "playlist:" + id }
    private static func key(suggestedLess id: String) -> String { "less:" + id }
    private static func key(popular id: String) -> String { "popular:" + id }

    private func slot(for id: String) -> Slot {
        let index = Int(UInt(bitPattern: id.hashValue) % UInt(Self.count))
        if let slot = slots[index] { return slot }
        let slot = Slot()
        slots[index] = slot
        return slot
    }
}
