/// Con qué identificador se puede pedir la letra de lo que suena.
enum LyricsSongID: Hashable, Sendable {
    case catalog(String)
    /// Canción de la biblioteca (`i.…`) de la que aún no se sabe el número de catálogo.
    case library(String)

    /// A partir de los identificadores de `NowPlaying.trackIDs`. Si alguno es de catálogo, se
    /// usa ese. `nil` si lo que suena no puede tener letra (una emisora, por ejemplo).
    init?(trackIDs: [String]) {
        if let number = trackIDs.first(where: Self.isNumber) {
            self = .catalog(number)
        } else if let number = trackIDs.lazy.compactMap(PlayableMapper.catalogID(fromPlaylistID:)).first {
            self = .catalog(number)
        } else if let id = trackIDs.first(where: { $0.hasPrefix("i.") }) {
            self = .library(id)
        } else {
            return nil
        }
    }

    static func isNumber(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.allSatisfy { (0x30...0x39).contains($0) }
    }
}
