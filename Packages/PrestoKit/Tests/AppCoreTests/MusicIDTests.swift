import Testing
@testable import AppCore

@Suite("Identificadores de Apple Music")
struct MusicIDTests {
    @Test func elNúmeroDeCatálogo() {
        for id in ["1440857781", "a.1440857781"] { #expect(MusicID.catalogNumber(id) == "1440857781") }
        // Vacío, a medias, de la biblioteca, o con cifras que no son las de Apple.
        for id in ["", "a.", "a.12x", "12x", "i.123", "l.123", "pl.123", "local.123", "ra.978194965", "١٢", "a.١٢", "²", " 12"] {
            #expect(MusicID.catalogNumber(id) == nil, "«\(id)»")
            #expect(!MusicID.isCatalogNumber(id), "«\(id)»")
        }
    }

    /// Ningún principio lo es de otro: preguntar por uno no puede acertar con dos.
    @Test func losPrincipiosNoSeConfunden() {
        let all = [MusicID.song, MusicID.album, MusicID.playlist, MusicID.catalogPlaylist, MusicID.playlistTrack, MusicID.local]
        for prefix in all { #expect(all.filter { ("\(prefix)1").hasPrefix($0) } == [prefix]) }
    }
}
