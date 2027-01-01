import Foundation
import GRDB
import Testing
@testable import Store

@Suite struct LibraryQueryTests {
    private let store = LocalStore.inMemory()
    private var library: LibraryStore { store.library }

    private func save(songs: [LibrarySongRecord] = [], albums: [LibraryAlbumRecord] = [], artists: [LibraryArtistRecord] = []) async throws {
        try await library.write {
            try $0.save(albums)
            try $0.save(songs)
            try $0.save(artists)
        }
    }

    // MARK: Álbumes vacíos

    @Test func unÁlbumSinCancionesNoSaleNiCuenta() async throws {
        try await save(
            songs: [song("i.1", "Una", albumID: "l.1"), song("i.2", "Dos", albumID: "l.2", inLibrary: false)],
            albums: [album("l.1", "Lleno", added: 1), album("l.2", "Solo en playlist", added: 2), album("l.3", "Vacío", added: 3)],
            artists: [LibraryArtistRecord(id: "r.1", name: "Artista")]
        )
        _ = try library.applyEdit(.addAlbum(album("local.4", "Vaya, recién añadido", added: 4), songs: []))
        func shown() throws -> [[String]] {
            let albums = LibraryAlbumOrder.allCases.flatMap { order in [false, true].map { (order, $0) } }
            return try albums.map { try library.albums(by: $0.0, reversed: $0.1).map(\.id).sorted() }
                + [library.recentlyAddedAlbums(limit: 9).map(\.id).sorted(), library.albums(ofArtist: "r.1").map(\.id).sorted()]
        }
        // Sin haber leído todas las canciones no se sabe cuáles están vacíos.
        #expect(try shown().allSatisfy { $0 == ["l.1", "l.2", "l.3", "local.4"] })
        #expect(try library.count(of: .albums(.title)) == 4)

        try await library.write { try $0.updateSyncState(.songs) { $0.isComplete = true } }
        #expect(try shown().allSatisfy { $0 == ["l.1", "local.4"] })
        #expect(try library.count(of: .albums(.title)) == 2)
        #expect(try library.sections(of: .albums(.title)).map(\.letter) == ["L", "V"] && library.sections(of: .albums(.title)).allSatisfy { $0.count == 1 })
        #expect(try library.search("va").albums.map(\.id) == ["local.4"])
        // Lo que compara la sincronización con el total de Apple sigue siendo todo lo que ha traído.
        let stored = try await library.write { try $0.syncState(.albums).storedCount }
        #expect(stored == 3)

        // En cuanto Apple dice que una canción suya está en la biblioteca, sale.
        try await library.write { try $0.save([song("i.2", "Dos", albumID: "l.2")]) }
        #expect(try library.albums().map(\.id).contains("l.2"))
    }

    /// Apple solo dice qué artistas hay al releer la lista entera, y quitar algo no la relee.
    @Test func unArtistaDelQueNoQuedaNadaNoSaleNiCuenta() async throws {
        try await save(
            songs: [
                song("i.1", "Una", artist: "Ana", albumID: "l.1", artistIDs: ["r.ana", "r.bea"]), song("i.2", "Dos", artist: "Carla", albumID: "l.2", artistIDs: ["r.carla"]),
                song("i.3", "En playlist", artist: "Eva", inLibrary: false, artistIDs: ["r.eva"]),
            ],
            albums: [album("l.1", "Primero", artist: "Ana"), album("l.2", "Segundo", artist: "Diana")],
            artists: ["Ana", "Bea", "Carla", "Diana", "Eva"].map { LibraryArtistRecord(id: "r.\($0.lowercased())", name: $0) }
        )
        func shown() throws -> [String] {
            let names = try library.artists().map(\.name)
            #expect(try library.count(of: .artists) == names.count && library.artists(reversed: true).map(\.name) == names.reversed())
            #expect(try library.sections(of: .artists).map(\.letter) == names.map { String($0.prefix(1)) })
            #expect(try ["ana", "bea", "carla", "diana", "eva"].flatMap { try library.search($0).artists.map(\.name) } == names)
            return names
        }
        // Sin haber leído todas las canciones no se sabe quién sobra.
        #expect(try shown() == ["Ana", "Bea", "Carla", "Diana", "Eva"])
        try await library.write { try $0.updateSyncState(.songs) { $0.isComplete = true } }
        // «Bea» sale por segunda artista de una canción y «Diana», por firmar un álbum.
        #expect(try shown() == ["Ana", "Bea", "Carla", "Diana"])

        let album = try library.applyEdit(.removeAlbum(.init(id: "l.2")))
        #expect(try shown() == ["Ana", "Bea"])
        try library.revertEdits([album])
        #expect(try shown() == ["Ana", "Bea", "Carla", "Diana"])
        try await library.confirmEdit(library.applyEdit(.removeSong(.init(id: "i.1"))))
        #expect(try shown() == ["Carla", "Diana"])
    }

    /// La espera acaba al llegar sus canciones, o si una lectura completa dice que sigue vacío cuando
    /// a Apple ya le ha dado tiempo a enterarse.
    @Test func unÁlbumAñadidoDejaDeEsperarSusCanciones() async throws {
        try await save(songs: [song("i.1", "Una", albumID: "l.1")], albums: [album("l.1", "Lleno")])
        func add(_ id: String, ago seconds: TimeInterval) throws {
            var record = album(id, id)
            record.dateAdded = Date().addingTimeInterval(-seconds)
            let token = try library.applyEdit(.addAlbum(record, songs: []))
            // Confirmado hace tanto que ya no está en el diario.
            try library.confirmEdit(token, at: .distantPast)
        }
        func settle(songs: Int) async throws {
            try await library.write {
                try $0.updateSyncState(.songs) {
                    $0.isComplete = true
                    $0.total = songs
                }
            }
        }
        func shown() throws -> [String] { try library.albums().map(\.id).sorted() }
        try add("l.8", ago: 60)
        try add("l.9", ago: 3600)
        try await library.write { try $0.save([album("l.8", "l.8"), album("l.9", "l.9")]) }

        // No cuadra con el total de Apple: faltan canciones por llegar.
        try await settle(songs: 2)
        #expect(try shown() == ["l.1", "l.8", "l.9"])
        // Cuadra: el antiguo está vacío de verdad; el reciente puede no haberse enterado Apple aún.
        try await settle(songs: 1)
        #expect(try shown() == ["l.1", "l.8"])
        // Llega su canción, y al quitarla después ya no vuelve a esperar.
        try await library.write { try $0.save([song("i.8", "Suya", albumID: "l.8")]) }
        try await settle(songs: 2)
        #expect(try shown() == ["l.1", "l.8"])
        try await library.write { try $0.remove(.songs, ids: ["i.8"]) }
        #expect(try shown() == ["l.1"])
        // Vaciar la biblioteca olvida también las esperas.
        try add("l.7", ago: 0)
        try await library.removeAll()
        try await save(songs: [song("i.1", "Una", albumID: "l.1")], albums: [album("l.1", "Lleno"), album("l.7", "l.7")])
        try await settle(songs: 1)
        #expect(try shown() == ["l.1"])
    }

    // MARK: Canciones

    private static let sample = [
        song("i.1", "Zapatos", artist: "The Beatles", album: "Help!", albumID: "l.1", disc: 1, track: 2, duration: 100, added: 0),
        song("i.2", "árbol", artist: "Ábaco", album: "Último", albumID: "l.2", disc: 2, track: 1, duration: 300, added: 1),
        song("i.3", "Árbol", artist: "beatles", album: "Help!", albumID: "l.1", disc: 1, track: 1, duration: 200, added: 2),
        song("i.4", "La casa", artist: "", album: nil, albumID: nil, disc: nil, track: nil, duration: nil, added: 4),
        song("i.5", "99 luftballons", artist: "Ñu", album: "", albumID: "l.3", disc: 0, track: 0, duration: 50, added: 3),
        song("i.6", "", artist: "Zoo", album: "A", albumID: "l.4", duration: 50, added: 5),
        song("i.7", "Solo en playlist", inLibrary: false),
    ]

    @Test(arguments: [
        (LibrarySongOrder.title, false, "2 3 4 1 5 6"), (.title, true, "6 5 1 4 2 3"),
        // Mismo artista: por álbum, disco y pista, también del revés.
        (.artist, false, "2 3 1 5 6 4"), (.artist, true, "4 6 5 3 1 2"),
        (.album, false, "6 3 1 2 4 5"), (.album, true, "4 5 2 3 1 6"),
        (.dateAdded, false, "6 4 5 3 2 1"), (.dateAdded, true, "1 2 3 5 4 6"),
        // Sin duración, al final en los dos sentidos.
        (.duration, false, "5 6 1 3 2 4"), (.duration, true, "2 3 1 6 5 4"),
    ])
    func songOrders(_ order: LibrarySongOrder, _ reversed: Bool, _ expected: String) async throws {
        try await save(songs: Self.sample)
        func numbers(_ songs: [LibrarySong]) -> String { songs.map { String($0.id.dropFirst(2)) }.joined(separator: " ") }
        let all = try library.songs(by: order, reversed: reversed)
        #expect(numbers(all) == expected)
        // Cualquier ventana es un trozo de la lista completa.
        for offset in 0...7 {
            #expect(try library.songs(by: order, reversed: reversed, offset: offset, limit: 2) == Array(all.dropFirst(offset).prefix(2)))
            #expect(try library.songs(by: order, reversed: reversed, offset: offset) == Array(all.dropFirst(offset)))
        }
        #expect(try library.count(of: .songs(order)) == 6)
    }

    @Test func songKeepsEveryField() async throws {
        let artwork = LibraryArtwork(urlTemplate: "https://example.com/{w}x{h}.jpg", width: 1200, height: 900, backgroundHex: "a1b2c3")
        let record = LibrarySongRecord(
            id: "i.1", title: "Título", artist: "Artista", album: "Álbum", albumID: "l.1", artistIDs: ["r.1", "r.2"], artwork: artwork,
            isExplicit: true, discNumber: 2, trackNumber: 7, durationInMillis: 214_567, genre: "Pop", releaseDate: "2020-01-31", addedOrder: 5,
            catalogID: "900", playParameters: .init(id: "otro", kind: "song", isLibrary: true, catalogID: "900")
        )
        try await save(songs: [record, LibrarySongRecord(id: "i.2", title: "", artist: "")])
        let saved = try #require(try library.song(id: "i.1"))
        #expect(saved.title == "Título" && saved.artist == "Artista" && saved.album == "Álbum" && saved.albumID == "l.1" && saved.artistID == "r.1")
        #expect(saved.artwork == artwork)
        #expect(saved.artwork?.width == 1200 && saved.artwork?.height == 900 && saved.artwork?.backgroundHex == "a1b2c3")
        #expect(saved.isExplicit && saved.isInLibrary && saved.isPlayable)
        #expect(saved.discNumber == 2 && saved.trackNumber == 7 && saved.durationInMillis == 214_567 && saved.duration == .milliseconds(214_567))
        #expect(saved.genre == "Pop" && saved.releaseDate == "2020-01-31" && saved.releaseYear == 2020 && saved.catalogID == "900")
        #expect(saved.playParameters == record.playParameters)

        let empty = try #require(try library.song(id: "i.2"))
        #expect(empty.album == nil && empty.artwork == nil && empty.duration == nil && empty.discNumber == nil && empty.releaseYear == nil)
        #expect(empty.playParameters == nil && !empty.isPlayable && !empty.isExplicit)
        #expect(try library.song(id: "i.3") == nil)
    }

    @Test func songsOfOneAlbumShareTheArtworkObject() async throws {
        func record(_ id: String) -> LibrarySongRecord {
            LibrarySongRecord(id: id, title: id, artist: "", artwork: .init(urlTemplate: "https://example.com/misma"))
        }
        try await save(songs: [record("i.1"), record("i.2")])
        let songs = try library.songs()
        try #require(songs.count == 2)
        #expect(songs[0].artwork === songs[1].artwork)
    }

    /// Las canciones de la biblioteca llegan sin color de fondo: se usa el de su álbum.
    @Test func songArtworkTakesTheAlbumColor() async throws {
        var album = album("l.1", "Uno")
        album.artwork = .init(urlTemplate: "https://example.com/album", backgroundHex: "112233")
        var same = song("i.1", "a", albumID: "l.1"), other = song("i.2", "b", albumID: "l.1"), without = song("i.3", "c")
        same.artwork = .init(urlTemplate: "https://example.com/album")
        other.artwork = .init(urlTemplate: "https://example.com/cancion")
        without.artwork = .init(urlTemplate: "https://example.com/suelta")
        try await save(songs: [same, other, without], albums: [album])
        #expect(try library.songs().map { $0.artwork?.backgroundHex } == ["112233", "112233", nil])
        #expect(try library.album(id: "l.1")?.artwork?.backgroundHex == "112233")
        #expect(try library.artworks().map(\.urlTemplate) == ["https://example.com/album"], "las de los álbumes, sin las de canciones sueltas")
    }

    @Test func albumTracksGoByDiscAndNumber() async throws {
        try await save(songs: [
            song("i.1", "c", albumID: "l.1", disc: 2, track: 1), song("i.2", "b", albumID: "l.1", disc: 1, track: 10),
            song("i.3", "a", albumID: "l.1", disc: 1, track: 9), song("i.4", "otro", albumID: "l.2"),
            song("i.5", "solo playlist", albumID: "l.1", inLibrary: false),
        ])
        #expect(try library.tracks(ofAlbum: "l.1").map(\.id) == ["i.3", "i.2", "i.1"])
        #expect(try library.tracks(ofAlbum: "l.9").isEmpty)
    }

    // MARK: Álbumes y artistas

    @Test(arguments: [
        (LibraryAlbumOrder.title, false, "1 2 4 3 5"), (.title, true, "5 3 4 1 2"),
        (.artist, false, "4 2 3 1 5"), (.artist, true, "5 1 2 3 4"),
        (.dateAdded, false, "3 1 2 5 4"), (.dateAdded, true, "5 2 1 3 4"),
    ])
    func albumOrders(_ order: LibraryAlbumOrder, _ reversed: Bool, _ expected: String) async throws {
        // Los álbumes 1 y 2 tienen el mismo título.
        try await save(albums: [
            album("l.1", "Éxitos", artist: "The Who", added: 300), album("l.2", "exitos", artist: "Los Planetas", added: 200),
            album("l.3", "The Wall", artist: "Planetas", added: 400), album("l.4", "Ño", artist: "Ana"), album("l.5", "1984", artist: "", added: 100),
        ])
        // El 1 va después del 2: a igual título, por artista.
        let expected = expected.replacingOccurrences(of: "1 2", with: order == .title ? "2 1" : "1 2")
        #expect(try library.albums(by: order, reversed: reversed).map { String($0.id.dropFirst(2)) }.joined(separator: " ") == expected)
        #expect(try library.albums(by: order, reversed: reversed, offset: 1, limit: 3) == Array(try library.albums(by: order, reversed: reversed).dropFirst().prefix(3)))
        #expect(try library.count(of: .albums(order)) == 5)
        #expect(try library.recentlyAddedAlbums(limit: 2).map(\.id) == ["l.3", "l.1"])
    }

    @Test func albumKeepsEveryField() async throws {
        let record = LibraryAlbumRecord(
            id: "l.1", title: "Uno", artist: "Dos", artwork: .init(urlTemplate: "https://example.com/a", width: 1, height: 2, backgroundHex: "ffffff"), isExplicit: true,
            trackCount: 9, genre: "Rock", releaseDate: "1999", dateAdded: Date(timeIntervalSince1970: 1_700_000_000), catalogID: "77",
            playParameters: .init(id: "l.1", kind: "album", isLibrary: true, catalogID: "77")
        )
        try await save(albums: [record])
        let saved = try #require(try library.album(id: "l.1"))
        #expect(saved.title == "Uno" && saved.artist == "Dos" && saved.artwork == record.artwork && saved.isExplicit && saved.trackCount == 9)
        #expect(saved.genre == "Rock" && saved.releaseYear == 1999 && saved.dateAdded == record.dateAdded && saved.catalogID == "77")
        #expect(saved.playParameters == record.playParameters)
        #expect(try library.album(id: "l.2") == nil)
    }

    @Test func artistsAndTheirAlbums() async throws {
        try await save(
            songs: [
                song("i.1", "Una", albumID: "l.1", artistIDs: ["r.1"]), song("i.2", "A dúo", albumID: "l.2", artistIDs: ["r.2", "r.1"]),
                song("i.3", "Ajena", albumID: "l.3", artistIDs: ["r.2"]),
            ],
            albums: [
                album("l.1", "Viejo", artist: "Björk", released: "1995-01-01"), album("l.2", "Varios", artist: "Varios artistas", released: "2010"),
                album("l.3", "Otro", artist: "Zoé"), album("l.4", "Sin canciones", artist: "bjork", released: "2020-02-02"),
            ],
            artists: [LibraryArtistRecord(id: "r.2", name: "Zoé"), LibraryArtistRecord(id: "r.1", name: "Björk", catalogID: "5", artwork: .init(urlTemplate: "https://example.com/b")), LibraryArtistRecord(id: "r.3", name: "The Animals")]
        )
        #expect(try library.artists().map(\.name) == ["The Animals", "Björk", "Zoé"])
        #expect(try library.artists(reversed: true, offset: 1, limit: 1).map(\.name) == ["Björk"])
        #expect(try library.count(of: .artists) == 3)
        let artist = try #require(try library.artist(id: "r.1"))
        #expect(artist.catalogID == "5" && artist.artwork?.urlTemplate == "https://example.com/b")
        #expect(try library.albums(ofArtist: "r.1").map(\.id) == ["l.4", "l.2", "l.1"])
        #expect(try library.songs(ofArtist: "r.1").map(\.id) == ["i.1", "i.2"])
        #expect(try library.albums(ofArtist: "r.9").isEmpty)
    }

    // MARK: Índice

    @Test func sectionsPointToTheFirstRowOfEachLetter() async throws {
        try await save(songs: Self.sample, albums: [album("l.1", "The Wall")], artists: [LibraryArtistRecord(id: "r.1", name: "Ñu")])
        #expect(try library.sections(of: .songs(.title)) == [
            .init(letter: "A", offset: 0, count: 2), .init(letter: "C", offset: 2, count: 1), .init(letter: "Z", offset: 3, count: 1), .init(letter: "#", offset: 4, count: 2),
        ])
        #expect(try library.sections(of: .songs(.title), reversed: true).map(\.letter) == ["#", "Z", "C", "A"])
        #expect(try library.sections(of: .songs(.title), reversed: true).map(\.offset) == [0, 2, 3, 4])
        #expect(try library.sections(of: .albums(.title)) == [.init(letter: "W", offset: 0, count: 1)])
        #expect(try library.sections(of: .artists) == [.init(letter: "N", offset: 0, count: 1)])
        #expect(try library.sections(of: .songs(.dateAdded)).isEmpty)
    }

    @Test func sectionsMatchTheListOnARealisticLibrary() async throws {
        try await SyntheticLibrary(songCount: 700, albumCount: 200, artistCount: 80, playlistTracks: 100, playlistOnlySongs: 50).save(in: library)
        for reversed in [false, true] {
            for (list, texts) in [
                (LibraryList.songs(.title), try library.songs(by: .title, reversed: reversed).map(\.title)), (.songs(.artist), try library.songs(by: .artist, reversed: reversed).map(\.artist)),
                (.songs(.album), try library.songs(by: .album, reversed: reversed).map { $0.album ?? "" }), (.albums(.title), try library.albums(by: .title, reversed: reversed).map(\.title)),
                (.albums(.artist), try library.albums(by: .artist, reversed: reversed).map(\.artist)), (.artists, try library.artists(reversed: reversed).map(\.name)),
            ] {
                let letters = texts.map { TextKey.section(firstCharacter: String(TextKey.sort($0).prefix(1))) }
                let sections = try library.sections(of: list, reversed: reversed)
                #expect(sections.reduce(0) { $0 + $1.count } == texts.count)
                for section in sections {
                    #expect(letters.firstIndex(of: section.letter) == section.offset)
                    #expect(letters.count { $0 == section.letter } == section.count)
                }
            }
        }
    }

    /// Las listas se recorren por índice: una ventana no obliga a ordenar toda la tabla.
    @Test func listsNeverSortTheWholeTable() throws {
        func plan(_ sql: String) throws -> [String] { try store.connection.read { try Row.fetchAll($0, sql: "EXPLAIN QUERY PLAN " + sql).map { $0["detail"] } } }
        // Del revés puede ordenar los desempates («LAST … TERMS»), pero no la lista.
        func check(_ clauses: String, table: String, reversed: Bool) throws {
            let steps = try plan("SELECT * FROM \(table) \(clauses) LIMIT 100")
            #expect(steps.first?.contains("USING INDEX") == true, "\(clauses): \(steps)")
            #expect(steps.filter { $0.contains("TEMP B-TREE") }.allSatisfy { reversed && $0.contains("LAST") }, "\(clauses): \(steps)")
            // Mirar si un álbum tiene canciones es una búsqueda en un índice, no un recorrido.
            #expect(steps.dropFirst().allSatisfy { !$0.hasPrefix("SCAN") }, "\(clauses): \(steps)")
        }
        for reversed in [false, true] {
            for order in LibrarySongOrder.allCases { try check(LibraryStore.listClauses(order, reversed: reversed), table: "librarySong", reversed: reversed) }
            for order in LibraryAlbumOrder.allCases { try check(LibraryStore.listClauses(order, reversed: reversed), table: "libraryAlbum", reversed: reversed) }
        }
    }
}
