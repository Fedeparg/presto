/// Qué es cada identificador de Apple Music, que se sabe por cómo empieza.
enum MusicID {
    // De la biblioteca de una cuenta.
    static let song = "i."
    static let album = "l."
    static let playlist = "p."
    static let artist = "r."
    /// Una playlist del catálogo. Las demás cosas del catálogo son un número.
    static let catalogPlaylist = "pl."
    /// Una canción de una playlist que no está en la biblioteca: esto y su número de catálogo.
    static let playlistTrack = "a."
    /// Lo que se ha hecho en Presto y aún no tiene identificador de Apple.
    static let local = "local."

    /// Solo las cifras de siempre: `isNumber` da por buenas también las de otros alfabetos.
    static func isCatalogNumber(_ id: some StringProtocol) -> Bool { !id.isEmpty && id.utf8.allSatisfy { (0x30...0x39).contains($0) } }

    /// Número de catálogo de una canción o un vídeo, tal cual o como `a.<número>`. `nil` si el identificador no
    /// lo dice.
    static func catalogNumber(_ id: String) -> String? {
        if isCatalogNumber(id) { return id }
        guard id.hasPrefix(playlistTrack) else { return nil }
        let number = id.dropFirst(playlistTrack.count)
        return isCatalogNumber(number) ? String(number) : nil
    }
}
