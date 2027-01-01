import Testing
@testable import Store

@Suite struct LibraryMixSourceTests {
    private let store = LocalStore.inMemory()
    private var library: LibraryStore { store.library }

    private func playable(_ id: String, catalog: String? = nil, inLibrary: Bool = true, kind: String = "song") -> LibrarySongRecord {
        var record = song(id, "Tema \(id)", inLibrary: inLibrary)
        (record.catalogID, record.genre, record.releaseDate) = (catalog, "Pop", "1999-01-31")
        record.playParameters = LibraryPlayParameters(id: id, kind: kind, isLibrary: true, catalogID: catalog)
        return record
    }

    @Test func soloEntraLoQueSePuedeReproducirYGusta() async throws {
        try await library.write {
            try $0.save([
                playable("i.1", catalog: "11"), playable("i.2", catalog: "12"), song("i.3", "Retirada por Apple"), playable("i.4", kind: "musicVideo"),
                playable("a.5", catalog: "15", inLibrary: false), playable("i.6", catalog: "16"), playable("local.7", catalog: "17"),
            ])
            _ = try $0.saveFavorites(.song, checked: ["12", "16"], favorites: ["12"], suggestedLess: ["16"])
        }
        let songs = try library.mixSource().songs
        #expect(songs.map(\.id) == ["i.1", "i.2"] && songs.map(\.isFavorite) == [false, true])
        #expect(songs[0].genre == "Pop" && songs[0].year == 1999 && songs[0].durationInMillis == 180_000)
        #expect(try library.songs(ids: ["i.2", "no está", "i.1"]).map(\.id) == ["i.2", "i.1"])
    }

    /// En una playlist, una canción de la biblioteca suele ir con el identificador del catálogo.
    @Test("Una reedición es la misma canción", arguments: [
        "Tema", "TEMA", "Tema (Remastered 2011)", "Tema (2011 Remaster)", "Tema - 2011 Remaster", "Tema (Deluxe)", "Tema [Deluxe Edition]", "Tema (40th Anniversary Edition)",
        "Tema (Edición de lujo)", "Tema (Remasterizado)", "Tema (Bonus Track)", "Tema (feat. Ana)", "Tema (feat. Ana) [Remastered]", "Tema feat. Ana", "Tema (Mono / Remastered 2009)",
    ])
    func sameSong(title: String) { #expect(LibraryMixSong(id: "1", title: title, artist: "Eva").recordingKey == "tema") }

    @Test("Un directo, un remix o una versión acústica son otra", arguments: [
        "Tema (Live)", "Tema (En directo)", "Tema (Remix)", "Tema - Ana Remix", "Tema (Acoustic Version)", "Tema (Live) [Remastered 2011]", "Tema (Live / Remastered 2011)",
        "Tema (feat. Ana) [Live]", "Tema (Demo)", "Tema (Ana's Version)", "Tema (Instrumental)", "Tema (Reprise)", "Tema (Parte 2)", "Otro tema",
    ])
    func otherSong(title: String) { #expect(LibraryMixSong(id: "1", title: title, artist: "Eva").recordingKey != "tema") }

    @Test func unTítuloRaroSigueSiendoElSuyo() {
        func key(_ title: String) -> String { LibraryMixSong(id: "1", title: title, artist: "Eva").recordingKey }
        #expect(key("(Deluxe)") == key("Deluxe") && key("???") != key("!!!") && key("The Tema (Deluxe)") == key("The Tema") && key("Tema (sin cerrar") != key("Tema"))
        #expect(key("Tema (Live)") == key("Tema (Live) [Remastered]"))
    }

    @Test func lasPlaylistsJuntanPorElNúmeroDeCatálogo() async throws {
        let one = playable("i.1", catalog: "11"), two = playable("i.2", catalog: "12"), three = playable("i.3", catalog: "13")
        let many = (0...LibraryStore.largestMixPlaylist).map { playable("a.\(100_000 + $0)", catalog: "\(100_000 + $0)", inLibrary: false) }
        try await library.write { transaction in
            try transaction.save([one, two, three])
            try transaction.save([LibraryPlaylistRecord(id: "p.1", name: "Mía", canEdit: true), LibraryPlaylistRecord(id: "p.2", name: "Seguida"), LibraryPlaylistRecord(id: "p.3", name: "Cajón"), LibraryPlaylistRecord(id: "p.4", name: "Ajena")])
            try transaction.replaceTracks(ofPlaylist: "p.1", with: [three, one, one])
            try transaction.replaceTracks(ofPlaylist: "p.2", with: [playable("a.12", catalog: "12", inLibrary: false), many[0]])
            try transaction.replaceTracks(ofPlaylist: "p.3", with: many + [one, two])
            try transaction.replaceTracks(ofPlaylist: "p.4", with: [many[0], many[1]])
        }
        #expect(try library.mixSource().playlists == [LibraryMixPlaylist(size: 3, isOwn: true, songs: [0, 2]), LibraryMixPlaylist(size: 2, isOwn: false, songs: [1])])
    }
}
