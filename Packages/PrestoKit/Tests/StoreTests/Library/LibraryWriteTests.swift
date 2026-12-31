import Foundation
import GRDB
import Testing
@testable import Store

@Suite struct LibraryWriteTests {
    private let store = LocalStore.inMemory()
    private var library: LibraryStore { store.library }

    private func count(_ table: String) throws -> Int { try store.connection.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM \(table)")! } }

    // MARK: Insertar y actualizar

    @Test func savingAgainOnlyTouchesWhatChanged() async throws {
        let records = (0..<250).map { song("i.\($0)", "Canción \($0)", albumID: "l.\($0 / 10)", added: $0, artistIDs: ["r.\($0 % 7)"]) }
        #expect(try await library.write { try $0.save(records) } == 250)
        #expect(try await library.write { try $0.save(records) } == 0)
        var changed = records
        changed[3].title = "Otro"
        changed[7].genre = "Jazz"
        let rewritten = try await library.write { [changed] in try $0.save(changed) }
        #expect(rewritten == 2)
        #expect(try library.song(id: "i.3")?.title == "Otro")
        #expect(try library.count(of: .songs(.title)) == 250)

        #expect(try await library.write { try $0.save([album("l.1", "a"), album("l.2", "b")]) } == 2)
        #expect(try await library.write { try $0.save([album("l.1", "a"), album("l.2", "c")]) } == 1)
        #expect(try await library.write { try $0.save([LibraryArtistRecord(id: "r.1", name: "a")]) } == 1)
        #expect(try await library.write { try $0.save([LibraryArtistRecord(id: "r.1", name: "a")]) } == 0)
    }

    @Test func duplicatesInOneBatchKeepTheLast() async throws {
        #expect(try await library.write { try $0.save([song("i.1", "a"), song("i.1", "b")]) } == 2)
        #expect(try library.songs().map(\.title) == ["b"])
    }

    /// Como pista de playlist, una canción llega sin álbum, artista ni puesto: no puede borrar los que ya tenía.
    @Test func playlistCopyDoesNotDegradeALibrarySong() async throws {
        try await library.write {
            try $0.save([LibraryPlaylistRecord(id: "p.1", name: "x")])
            try $0.save([song("i.1", "a", albumID: "l.1", added: 5, artistIDs: ["r.1", "r.2"])])
            try $0.replaceTracks(ofPlaylist: "p.1", with: [song("i.1", "otro título", inLibrary: false)])
            #expect(try $0.save([song("i.1", "a", inLibrary: false)]) == 0)
        }
        let saved = try #require(try library.song(id: "i.1"))
        #expect(saved.title == "a" && saved.isInLibrary && saved.albumID == "l.1" && saved.artistID == "r.1")
        #expect(try library.songs(by: .dateAdded).count == 1)
        #expect(try library.songs(ofArtist: "r.2").count == 1)
        #expect(try await library.write { try $0.latestAddedOrder() } == 5)
    }

    @Test func extraArtistsAreReplaced() async throws {
        try await library.write { try $0.save([song("i.1", "a", artistIDs: ["r.1", "r.2", "r.3"])]) }
        try await library.write { try $0.save([song("i.1", "b", artistIDs: ["r.1", "r.3"])]) }
        #expect(try library.songs(ofArtist: "r.2").isEmpty)
        #expect(try library.songs(ofArtist: "r.3").count == 1)
    }

    @Test func outOfRangeNumbersAreClamped() async throws {
        try await library.write { try $0.save([song("i.1", "a", disc: 1_000_000, track: -900_000, duration: 9_000_000_000)]) }
        let saved = try #require(try library.song(id: "i.1"))
        #expect(saved.discNumber == 32_767 && saved.trackNumber == -32_768 && saved.durationInMillis == Int(Int32.max))
    }

    // MARK: Transacciones

    @Test func failureInTheMiddleLeavesNothing() async throws {
        struct Failure: Error {}
        try await library.write { try $0.save([song("i.1", "antes")]) }
        await #expect(throws: Failure.self) {
            try await library.write {
                try $0.save([song("i.1", "después"), song("i.2", "nueva")])
                try $0.removeAll(.songs, except: ["i.2"])
                throw Failure()
            }
        }
        #expect(try library.songs().map(\.title) == ["antes"])
        #expect(try library.search("nueva").isEmpty)
    }

    /// Reemplazar las pistas mientras otros leen: siempre se ve una versión entera.
    @Test func readersNeverSeeHalfAPlaylist() async throws {
        let store = try LocalStore.temporary()
        let library = store.library
        func version(_ name: String) -> [LibrarySongRecord] { (0..<400).map { song("i.\(name)\($0)", name, inLibrary: false) } }
        let versions = [version("a"), version("b")]
        try await library.write {
            try $0.save([LibraryPlaylistRecord(id: "p.1", name: "x")])
            try $0.replaceTracks(ofPlaylist: "p.1", with: versions[0])
        }
        let writer = Task { for index in 1...20 { try await library.write { try $0.replaceTracks(ofPlaylist: "p.1", with: versions[index % 2]) } } }
        var reads = 0
        while reads < 50 {
            let tracks = try library.tracks(ofPlaylist: "p.1")
            #expect(tracks.count == 400 && Set(tracks.map(\.song.title)).count == 1)
            reads += 1
        }
        try await writer.value
    }

    // MARK: Borrar

    @Test func removeEverythingNotListed() async throws {
        try await library.write {
            try $0.save((0..<10).map { song("i.\($0)", "\($0)") })
            try $0.save((0..<10).map { album("l.\($0)", "\($0)") })
            #expect(try $0.known(.songs, among: ["i.1", "i.99"]) == ["i.1"])
            #expect(try $0.removeAll(.songs, except: ["i.1", "i.2", "i.99"]) == 8)
            #expect(try $0.removeAll(.albums, except: ["l.5"]) == 9)
            #expect(try $0.remove(.albums, ids: ["l.5", "l.77"]) == 1)
        }
        #expect(try library.songs().map(\.id) == ["i.1", "i.2"])
        #expect(try library.albums().isEmpty)
    }

    /// Quitar de la biblioteca una canción que sigue en una playlist no la quita de la playlist.
    @Test func removedSongSurvivesInItsPlaylists() async throws {
        try await library.write {
            try $0.save([LibraryPlaylistRecord(id: "p.1", name: "x")])
            try $0.save([song("i.1", "a", added: 0), song("i.2", "b", added: 1)])
            try $0.replaceTracks(ofPlaylist: "p.1", with: [song("i.1", "a", inLibrary: false)])
            #expect(try $0.removeAll(.songs, except: [String]()) == 2)
        }
        #expect(try library.count(of: .songs(.title)) == 0)
        #expect(try library.tracks(ofPlaylist: "p.1").map(\.song.id) == ["i.1"])
        #expect(try library.song(id: "i.1")?.isInLibrary == false)
        #expect(try library.song(id: "i.2") == nil)
        // Al desaparecer la playlist, ya no queda nada que la use.
        try await library.write { try $0.remove(.playlists, ids: ["p.1"]) }
        #expect(try count("librarySong") == 0)
        #expect(try count("libraryPlaylistTrack") == 0)
    }

    @Test func unusedArtworksAreRemoved() async throws {
        var one = song("i.1", "a"), two = song("i.2", "b")
        one.artwork = .init(urlTemplate: "https://example.com/1")
        two.artwork = .init(urlTemplate: "https://example.com/2")
        try await library.write { [one, two] in
            try $0.save([one, two])
            try $0.remove(.songs, ids: ["i.1"])
        }
        #expect(try count("libraryArtwork") == 1)
    }

    @Test func addedOrderIsOnlyRewrittenWhenItIsWrong() async throws {
        try await library.write {
            try $0.save([song("i.1", "a", added: 0), song("i.2", "b", added: 1), song("i.3", "c", added: 2)])
            try $0.remove(.songs, ids: ["i.2"])
            // Queda un hueco, pero el orden es bueno.
            #expect(try !$0.setAddedOrder(newestFirst: ["i.3", "i.1"]))
            try $0.save([song("i.4", "d")])
            #expect(try $0.setAddedOrder(newestFirst: ["i.3", "i.4", "i.1"]))
        }
        #expect(try library.songs(by: .dateAdded).map(\.id) == ["i.3", "i.4", "i.1"])
    }

    // MARK: Playlists

    @Test func playlistTracksKeepOrderAndRepeats() async throws {
        let tracks = ["i.2", "i.1", "i.2", "i.3", "i.2"].map { song($0, "Canción \($0)", inLibrary: false) }
        try await library.write {
            try $0.save([LibraryPlaylistRecord(id: "p.1", name: "x", lastModified: "ayer")])
            #expect(try $0.replaceTracks(ofPlaylist: "p.1", with: tracks, serverTotal: 6, revision: "ayer"))
            #expect(try !$0.replaceTracks(ofPlaylist: "p.1", with: tracks, serverTotal: 6, revision: "ayer"))
            #expect(try !$0.replaceTracks(ofPlaylist: "p.no", with: tracks))
        }
        let saved = try library.tracks(ofPlaylist: "p.1")
        try #require(saved.map(\.song.id) == ["i.2", "i.1", "i.2", "i.3", "i.2"])
        #expect(saved.map(\.id) == [0, 1, 2, 3, 4])
        #expect(try library.tracks(ofPlaylist: "p.1", offset: 1, limit: 2) == Array(saved[1...2]))
        #expect(try library.playlist(id: "p.1")?.trackCount == 5)
        #expect(try library.playlistSyncState(id: "p.1") == .init(id: "p.1", lastModified: "ayer", trackCount: 5, serverTrackCount: 6, tracksRevision: "ayer"))
        #expect(try count("librarySong") == 3)

        // Más corta: las canciones que se quedan sin playlist desaparecen.
        try await library.write { try $0.replaceTracks(ofPlaylist: "p.1", with: [tracks[1]]) }
        #expect(try library.tracks(ofPlaylist: "p.1").map(\.song.id) == ["i.1"])
        #expect(try count("librarySong") == 1)
        try await library.write { try $0.replaceTracks(ofPlaylist: "p.1", with: []) }
        #expect(try library.playlist(id: "p.1")?.trackCount == 0)
        #expect(try count("librarySong") == 0)
    }

    @Test func playlistDataKeepsWhatTheLightRequestOmits() async throws {
        let artwork = LibraryArtwork(urlTemplate: "https://example.com/p", width: 10, height: 10, backgroundHex: "010203")
        try await library.write {
            try $0.save([LibraryPlaylistRecord(id: "p.1", name: "x", description: "hola", artwork: artwork, canEdit: true, dateAdded: Date(timeIntervalSince1970: 5), lastModified: "1", catalogID: "pl.1", playParameters: .init(id: "p.1", kind: "playlist", isLibrary: true))])
            try $0.save([LibraryPlaylistRecord(id: "p.1", name: "y", lastModified: "2")])
        }
        let saved = try #require(try library.playlist(id: "p.1"))
        #expect(saved.name == "y" && saved.description == "hola" && saved.artwork == artwork && saved.lastModified == "2" && !saved.canEdit)
        #expect(saved.trackCount == nil)
    }

    @Test func treeFollowsTheSidebar() async throws {
        let tree: [LibraryPlaylistPlacement] = [
            .playlist(id: "p.2"), .folder(id: "f.1", name: "Viajes", children: [.playlist(id: "p.3"), .folder(id: "f.2", name: "Vacía", children: [])]), .playlist(id: "p.1"),
        ]
        try await library.write {
            try $0.save(["1", "2", "3", "4"].map { LibraryPlaylistRecord(id: "p.\($0)", name: "Lista \($0)") })
            #expect(try $0.arrangePlaylists(tree))
            #expect(try !$0.arrangePlaylists(tree))
        }
        func outline(_ nodes: [LibraryPlaylistNode]) -> String {
            nodes.map { if case .folder(let id, _, let children) = $0 { "\(id)(\(outline(children)))" } else { $0.id } }.joined(separator: " ")
        }
        // La 4 no venía en el árbol: al final de la raíz.
        #expect(outline(try library.playlistTree()) == "p.2 f.1(p.3 f.2()) p.1 p.4")
        let moved = try await library.write { try $0.arrangePlaylists([.playlist(id: "p.1"), .folder(id: "f.2", name: "Otra", children: [.playlist(id: "p.2")])]) }
        #expect(moved)
        #expect(outline(try library.playlistTree()) == "p.1 f.2(p.2) p.3 p.4")
        #expect(try library.playlistTree().dropFirst().first?.name == "Otra")
    }

    @Test func treeSurvivesMissingFoldersAndCycles() async throws {
        try await library.write {
            try $0.save([LibraryPlaylistRecord(id: "p.1", name: "x")])
            try $0.db.execute(sql: """
                UPDATE libraryPlaylist SET parentID = 'no-existe', position = 0;
                INSERT INTO libraryPlaylistFolder VALUES ('a', 'a', 'b', 0), ('b', 'b', 'a', 0), ('c', 'c', NULL, 9);
                """)
        }
        #expect(try library.playlistTree().map(\.id) == ["c", "p.1"])
    }

    // MARK: Cuenta

    @Test func changingAccountEmptiesTheLibrary() async throws {
        #expect(try library.accountID() == nil)
        #expect(try await library.useAccount("uno") == false)
        try await SyntheticLibrary(songCount: 50, albumCount: 10, artistCount: 5, playlistTracks: 100, playlistOnlySongs: 20).save(in: library)
        try await library.write { try $0.updateSyncState(.songs) { $0.isComplete = true } }
        let epoch = try library.epoch()

        #expect(try await library.useAccount("uno") == false)
        #expect(try library.count(of: .songs(.title)) == 50)
        #expect(try library.epoch() == epoch)

        #expect(try await library.useAccount("dos"))
        #expect(try library.accountID() == "dos")
        #expect(try library.songs().isEmpty && library.albums().isEmpty && library.artists().isEmpty && library.playlistTree().isEmpty)
        #expect(try library.syncState(.songs) == LibrarySyncState())
        #expect(try library.search("a").isEmpty)
        #expect(try count("librarySong") + count("libraryArtwork") + count("libraryPlaylistTrack") + count("librarySongExtraArtist") == 0)

        // Lo que empezó con la cuenta anterior ya no puede escribir.
        await #expect(throws: StoreError.libraryChangedOwner) { try await library.write(ifEpoch: epoch) { try $0.save([song("i.1", "a")]) } }
        #expect(try library.songs().isEmpty)
        try await library.write(ifEpoch: try library.epoch()) { try $0.save([song("i.1", "a")]) }
        #expect(try library.songs().count == 1)

        try await library.removeAll()
        #expect(try library.accountID() == nil)
        #expect(try library.songs().isEmpty)
    }

    /// Lo que se borra al cambiar de cuenta no se queda en el fichero: ni en las páginas libres, ni en el
    /// índice de búsqueda, ni en el WAL.
    @Test(arguments: [true, false])
    func changingAccountLeavesNoTraceInTheFile(isClosing: Bool) async throws {
        let folder = TestFolder()
        let store = LocalStore.open(at: folder.database)
        let library = store.library
        _ = try await library.useAccount("cuenta-primera")
        try await library.write {
            try $0.save((0..<400).map { song("i.\($0)", "Zarzamora \($0)", artist: "Quimera \($0)", album: "Ventisca") })
            try $0.save([LibraryPlaylistRecord(id: "p.1", name: "Recopilatorio Zarzamora", description: "Quimera secreta")])
        }
        _ = try library.applyEdit(.renamePlaylist(id: "p.1", name: "Zarzamora otra vez"))
        let words = ["zarzamora", "quimera", "ventisca", "cuenta-primera"]
        func remaining() throws -> [String] {
            let text = try ["", "-wal"].map { folder.database.path + $0 }.filter(FileManager.default.fileExists)
                .map { String(decoding: try Data(contentsOf: URL(fileURLWithPath: $0)), as: UTF8.self).lowercased() }.joined()
            return words.filter(text.contains)
        }
        #expect(try remaining() == words)
        if isClosing { try await library.removeAll() } else { #expect(try await library.useAccount("otra")) }
        #expect(try remaining() == [])
        // Y sigue sirviendo.
        try await library.write { try $0.save([song("i.1", "Nueva")]) }
        #expect(try library.search("nueva").songs.map(\.id) == ["i.1"])
    }

    /// Una orden de la cuenta anterior que falla después no puede deshacer una de la nueva.
    @Test func editsOfThePreviousAccountCannotUndoTheNewOnes() async throws {
        _ = try await library.useAccount("uno")
        let old = try library.applyEdit(.addSong(song("i.1", "a")))
        #expect(try await library.useAccount("dos"))
        _ = try library.applyEdit(.addSong(song("i.2", "b")))
        try library.revertEdits([old])
        #expect(try library.songs().map(\.id) == ["i.2"])
    }

    @Test func dataWithoutAccountIsNotAdopted() async throws {
        try await library.write { try $0.save([song("i.1", "a")]) }
        #expect(try await library.useAccount("uno"))
        #expect(try library.songs().isEmpty)
    }

    // MARK: Migración

    @Test func migrationKeepsTheDataOfThePreviousVersion() async throws {
        let folder = TestFolder()
        let width = StateKey("sidebar.width", default: 220.0)
        // Base creada como la de la fase 1: solo la primera migración.
        try FileManager.default.createDirectory(at: folder.database.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            let pool = try DatabasePool(path: folder.database.path)
            try Migrations.current.migrate(pool, upTo: "v1-responses-and-state")
            try await pool.write { db in
                #expect(try !db.tableExists("librarySong"))
                try db.execute(sql: """
                    INSERT INTO response VALUES (1, 'k', 1, 1, 0, 4, 4);
                    INSERT INTO responseBody VALUES (1, CAST('hola' AS BLOB));
                    INSERT INTO appState VALUES ('sidebar.width', CAST('300' AS BLOB));
                    """)
            }
            try pool.close()
        }
        for _ in 0..<2 {
            let store = LocalStore.open(at: folder.database)
            #expect(store.opening == .existing)
            #expect(try store.responses.response(forKey: "k")?.body == Data("hola".utf8))
            #expect(store.state.value(for: width) == 300)
            try await store.library.write { try $0.save([song("i.1", "Canción")]) }
            #expect(try store.library.search("cancion").songs.count == 1)
        }
    }

    /// Desde cada versión anterior que ya tenía biblioteca, con ella llena: lo nuevo se añade y lo demás no se toca.
    @Test(arguments: Migrations.current.migrations.dropFirst().dropLast())
    func everyEarlierVersionKeepsItsLibrary(version: String) async throws {
        let folder = TestFolder()
        try FileManager.default.createDirectory(at: folder.database.deletingLastPathComponent(), withIntermediateDirectories: true)
        let hasFavorites = version != "v2-library"
        let tables = ["librarySong", "libraryAlbum", "libraryPlaylist", "libraryPlaylistTrack", "librarySync", "librarySyncPage", "libraryInfo", "response", "responseBody", "appState"] + (hasFavorites ? ["libraryFavorite"] : [])
        /// Las columnas nuevas van al final de su tabla: se comparan las que ya había.
        @Sendable func contents(_ db: Database, widths: [Int]? = nil) throws -> [[[DatabaseValue]]] {
            try tables.enumerated().map { index, table in
                try Row.fetchAll(db, sql: "SELECT * FROM \(table)").map { Array($0.databaseValues.prefix(widths?[index] ?? .max)) }
            }
        }
        let before: [[[DatabaseValue]]]
        do {
            let pool = try DatabasePool(path: folder.database.path)
            try Migrations.current.migrate(pool, upTo: version)
            before = try await pool.write { db in
                try db.execute(sql: """
                    INSERT INTO libraryAlbum (key, id, title, artist, isExplicit, dateAdded, catalogID, titleSort, artistSort)
                        VALUES (1, 'l.1', 'Álbum ÷', 'Ana', 0, 5, '100', 'album', 'ana');
                    INSERT INTO librarySong (key, id, isInLibrary, title, artist, albumID, isExplicit, addedOrder, titleSort, artistSort, albumSort)
                        VALUES (1, 'i.1', 1, 'Canción', 'Ana', 'l.1', 0, 7, 'cancion', 'ana', 'album'), (2, 'i.2', 1, '夜に駆ける', 'Ana', 'l.1', 0, 8, '{夜に駆ける', 'ana', 'album');
                    INSERT INTO librarySongSearch (rowid, title, artist, album) VALUES (1, 'cancion', 'ana', 'album'), (2, '夜に駆ける', 'ana', 'album');
                    INSERT INTO libraryPlaylist (key, id, name, canEdit, nameSort, trackCount) VALUES (1, 'p.1', 'Mía', 1, 'mia', 1);
                    INSERT INTO libraryPlaylistTrack VALUES (1, 0, 1);
                    INSERT INTO librarySync (kind, total, isComplete) VALUES ('songs', 1, 1);
                    INSERT INTO librarySyncPage VALUES ('albums', 100);
                    UPDATE libraryInfo SET accountID = 'uno', epoch = 3;
                    INSERT INTO response VALUES (1, 'k', 1, 1, 0, 4, 4);
                    INSERT INTO responseBody VALUES (1, CAST('hola' AS BLOB));
                    INSERT INTO appState VALUES ('sidebar.width', CAST('300' AS BLOB));
                    """)
                if hasFavorites { try db.execute(sql: "INSERT INTO libraryFavorite VALUES ('album', '100')") }
                return try contents(db)
            }
            try pool.close()
        }
        #expect(before.allSatisfy { !$0.isEmpty })
        let store = LocalStore.open(at: folder.database)
        #expect(store.opening == .existing, "no se ha creado de nuevo")
        let after = try store.connection.read { db in
            #expect(try db.columns(in: "libraryAwaitedAlbum").map(\.name) == ["id", "since"])
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM libraryAwaitedAlbum") == 0)
            #expect(try Migrations.current.hasCompletedMigrations(db))
            return try contents(db, widths: before.map { $0[0].count })
        }
        for (table, rows) in zip(tables, zip(before, after)) { #expect(rows.0 == rows.1, "\(table)") }
        // Y se lee como siempre.
        #expect(try store.library.accountID() == "uno")
        #expect(try store.library.search("cancion").songs.map(\.id) == ["i.1"])
        // La v7 cambia cómo se indexa: lo que ya estaba se encuentra con las reglas nuevas.
        #expect(try store.library.search("駆ける").songs.map(\.id) == ["i.2"])
        #expect(try store.library.search("÷").albums.map(\.id) == ["l.1"])
        #expect(try store.library.search("mia").playlists.map(\.id) == ["p.1"])
        #expect(try store.library.favorites(.album) == (hasFavorites ? ["100"] : []))
        #expect(try store.library.count(of: .albums(.title)) == 1)
    }

    @Test func libraryIsStillThereAfterReopening() async throws {
        let folder = TestFolder()
        do {
            let store = LocalStore.open(at: folder.database)
            try await store.library.useAccount("uno")
            try await store.library.write {
                try $0.save([song("i.1", "Canción")])
                try $0.markPage(.songs, offset: 100)
            }
        }
        let library = LocalStore.open(at: folder.database).library
        #expect(try library.accountID() == "uno")
        #expect(try library.songs().map(\.title) == ["Canción"])
        #expect(try library.syncedPages(.songs) == [100])
    }

    // MARK: Reseñas, firmas y listas completas

    @Test func notesAndCuratorsAreSaved() async throws {
        try await library.write {
            try $0.save([LibraryAlbumRecord(id: "l.1", title: "a", artist: "b", notes: "Una <i>reseña</i>"), LibraryAlbumRecord(id: "l.2", title: "c", artist: "d")])
            try $0.save([LibraryPlaylistRecord(id: "p.1", name: "x", curator: "Alguien")])
            // La comprobación de playlists no trae la firma: no puede borrar la que había.
            try $0.save([LibraryPlaylistRecord(id: "p.1", name: "y")])
        }
        #expect(try library.notes(ofAlbum: "l.1") == "Una <i>reseña</i>")
        #expect(try library.notes(ofAlbum: "l.2") == nil)
        let playlist = try #require(try library.playlist(id: "p.1"))
        #expect(playlist.name == "y" && playlist.curator == "Alguien")
    }

    @Test func recentPlaylistsComeNewestFirst() async throws {
        try await library.write {
            try $0.save((1...4).map { LibraryPlaylistRecord(id: "p.\($0)", name: "x", dateAdded: Date(timeIntervalSince1970: Double($0 * 7 % 5))) })
        }
        #expect(try library.recentlyAddedPlaylists(limit: 3).map(\.id) == ["p.2", "p.4", "p.1"])
    }

    @Test func aSetOfListsIsCompleteOnlyWhenAllAre() async throws {
        #expect(try !library.isComplete([.albums]) && library.isComplete([]))
        try await library.write { try $0.updateSyncState(.albums) { $0.isComplete = true } }
        #expect(try library.isComplete([.albums]) && !library.isComplete([.albums, .songs]))
    }
}
