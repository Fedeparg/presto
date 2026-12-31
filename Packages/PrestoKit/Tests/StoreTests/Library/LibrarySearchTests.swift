import Foundation
import Testing
@testable import Store

@Suite struct LibrarySearchTests {
    private let store = LocalStore.inMemory()
    private var library: LibraryStore { store.library }

    private func fill() async throws {
        try await library.write {
            try $0.save([
                song("i.1", "Canción del mar", artist: "Zoé", album: "Olas"),
                song("i.2", "La última canción", artist: "Ana", album: "Olas"),
                song("i.3", "Otra", artist: "Cancionero", album: "Uno"),
                song("i.4", "Más", artist: "Eva", album: "Canciones"),
                song("i.5", "T.N.T.", artist: "AC/DC", album: "High Voltage"),
                song("i.6", "L'amour", artist: "Ñu", album: nil),
                song("i.7", "Canción escondida", artist: "Zoé", inLibrary: false),
                song("i.8", "Smørrebrød", artist: "Sigur Rós"),
                song("i.9", "Кино", artist: "宇多田ヒカル"),
                song("i.10", "The Beatles tribute"),
            ])
            try $0.save([album("l.1", "Canciones", artist: "Eva"), album("l.2", "Otro", artist: "Cancionero"), album("l.3", "The Wall", artist: "Pink Floyd")])
            try $0.save([LibraryArtistRecord(id: "r.1", name: "Cancionero"), LibraryArtistRecord(id: "r.2", name: "Los Canción")])
            try $0.save([LibraryPlaylistRecord(id: "p.1", name: "Mis canciones"), LibraryPlaylistRecord(id: "p.2", name: "Fiesta")])
        }
    }

    private func songs(_ text: String) throws -> [String] { try library.search(text).songs.map(\.id) }

    @Test func findsWithoutCaseOrAccentsInTheRightOrder() async throws {
        try await fill()
        for text in ["cancion", "CANCIÓN", "Canción", "canc", "  canción "] {
            let results = try library.search(text)
            // Primero los que empiezan así, luego en el título y al final por artista (Otra) o álbum (Más).
            #expect(results.songs.map(\.id) == ["i.1", "i.2", "i.4", "i.3"], "\(text)")
            #expect(results.albums.map(\.id) == ["l.1", "l.2"])
            // «Los Canción» se ordena por la C, así que también empieza por lo escrito.
            #expect(results.artists.map(\.id) == ["r.2", "r.1"])
            #expect(results.playlists.map(\.id) == ["p.1"])
            #expect(!results.isEmpty)
        }
    }

    @Test func everyWordMustMatchAsAPrefix() async throws {
        try await fill()
        #expect(try songs("mar canc") == ["i.1"])
        #expect(try songs("cancion zoe") == ["i.1"])
        #expect(try songs("zo ol") == ["i.1"])
        #expect(try songs("cancion pepe").isEmpty)
        // Solo por el principio de cada palabra.
        #expect(try songs("ancion").isEmpty)
    }

    @Test func punctuationArticlesAndSpecialLetters() async throws {
        try await fill()
        for text in ["ac/dc", "acdc", "AC DC", "tnt", "t.n.t"] { #expect(try songs(text) == ["i.5"], "\(text)") }
        for text in ["amour", "l'amour", "lamour", "l’am", "nu", "ñu"] { #expect(try songs(text) == ["i.6"], "\(text)") }
        for text in ["smorre", "smørre", "sigur ros"] { #expect(try songs(text) == ["i.8"], "\(text)") }
        #expect(try songs("кин") == ["i.9"])
        #expect(try songs("宇多田") == ["i.9"])
        for text in ["the beat", "beat", "the"] { #expect(try songs(text) == ["i.10"], "\(text)") }
        #expect(try library.search("la ult").songs.map(\.id) == ["i.2"])
    }

    /// Los que empiezan por lo escrito van delante también con el artículo o con números, que la clave de
    /// orden guarda de otra manera.
    @Test func startingWithAnArticleOrANumber() async throws {
        try await library.write {
            try $0.save((0..<25).map { song("i.a\($0)", "Canción \($0 + 10) (1995 Remaster)") })
            try $0.save([song("i.1989", "1989"), song("i.19", "19 días y 500 noches"), song("i.nada", "Año 19")])
            try $0.save([
                LibraryArtistRecord(id: "r.1", name: "Weekend at the Beach"), LibraryArtistRecord(id: "r.2", name: "The Weeknd"), LibraryArtistRecord(id: "r.3", name: "All the Weeks"),
            ])
        }
        #expect(try songs("19").prefix(2) == ["i.19", "i.1989"])
        #expect(try songs("1989") == ["i.1989"])
        #expect(try library.search("the we").artists.map(\.id) == ["r.2", "r.3", "r.1"])
        #expect(try library.search("the week").artists.first?.id == "r.2")
    }

    @Test func titlesMadeOfSigns() async throws {
        try await library.write {
            try $0.save([
                song("i.1", "÷", artist: "Ed"), song("i.2", "÷ (Deluxe)", artist: "Ed"), song("i.3", "…", artist: "!!!"), song("i.4", "Nada - Remasterizada", artist: "Uno & Dos"),
            ])
            try $0.save([LibraryArtistRecord(id: "r.1", name: "!!!")])
        }
        #expect(try songs("÷") == ["i.2", "i.1"])
        #expect(try songs("÷ deluxe") == ["i.2"])
        #expect(try songs("!!!") == ["i.3"] && songs("!") == ["i.3"])
        #expect(try library.search("!!!").artists.map(\.id) == ["r.1"])
        #expect(try songs("uno & dos") == ["i.4"] && songs("uno dos") == ["i.4"])
        #expect(try songs("¿?").isEmpty)
    }

    /// En japonés y en chino no hay espacios: se encuentra por cualquier parte.
    @Test func titlesWithoutSpaces() async throws {
        try await library.write {
            try $0.save([
                song("i.1", "夜に駆ける", artist: "YOASOBI"), song("i.2", "駆ける馬", artist: "Otra"), song("i.3", "ける駆", artist: "Otra"), song("i.4", "月亮代表我的心", artist: "鄧麗君"),
            ])
        }
        #expect(try songs("駆ける") == ["i.2", "i.1"], "delante, la que empieza así; los caracteres tienen que ir seguidos")
        #expect(try songs("駆") == ["i.2", "i.3", "i.1"])
        #expect(try songs("夜に駆ける") == ["i.1"] && songs("yoaso 駆け") == ["i.1"])
        #expect(try songs("代表") == ["i.4"] && songs("麗君") == ["i.4"])
    }

    /// Lo que escriba el usuario nunca se interpreta como sintaxis de FTS5.
    @Test(arguments: ["", "   ", "\"", "*", "(", "a OR b", "title:canc", "NOT", "NEAR(a b)", "canc*", "'; DROP TABLE librarySong; --", "^a", "-", "\0", "🎵", "हिन्दी", "a\u{301}"])
    func strangeInputIsHarmless(_ text: String) async throws {
        try await fill()
        _ = try library.search(text)
        #expect(try library.count(of: .songs(.title)) == 9)
    }

    @Test func emptyQueriesFindNothing() async throws {
        try await fill()
        for text in ["", "  ", "¿?", "🎵"] { #expect(try library.search(text).isEmpty) }
        #expect(try library.search("canc", limitPerKind: 0).isEmpty)
    }

    @Test func limitPerKind() async throws {
        try await library.write { try $0.save((0..<50).map { song("i.\($0)", $0 % 2 == 0 ? "Rosa \($0)" : "Una rosa \($0)") }) }
        #expect(try library.search("ros").songs.count == 20)
        #expect(try library.search("ros", limitPerKind: 30).songs.count == 30)
        #expect(try library.search("ros", limitPerKind: 30).songs.prefix(25).allSatisfy { $0.title.hasPrefix("Rosa") })
        #expect(Set(try library.search("ros", limitPerKind: 500).songs.map(\.id)).count == 50)
    }

    @Test func playlistOnlySongsAreOptional() async throws {
        try await fill()
        #expect(try songs("escondida").isEmpty)
        #expect(try library.search("escondida", includingPlaylistOnlySongs: true).songs.map(\.id) == ["i.7"])
    }

    @Test func indexFollowsChangesAndDeletions() async throws {
        try await fill()
        try await library.write {
            try $0.save([song("i.1", "Nuevo título", artist: "Zoé", album: "Olas")])
            try $0.remove(.songs, ids: ["i.2"])
            try $0.remove(.albums, ids: ["l.1"])
            try $0.remove(.artists, ids: ["r.1"])
            try $0.remove(.playlists, ids: ["p.1"])
        }
        #expect(try songs("canc") == ["i.4", "i.3"])
        #expect(try songs("nuevo tit") == ["i.1"])
        let results = try library.search("canc")
        #expect(results.albums.map(\.id) == ["l.2"] && results.artists.map(\.id) == ["r.2"] && results.playlists.isEmpty)
        // El índice de búsqueda no conserva filas de lo borrado.
        for table in ["librarySong", "libraryAlbum", "libraryArtist", "libraryPlaylist"] {
            #expect(try store.connection.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM \(table)Search WHERE rowid NOT IN (SELECT key FROM \(table))") } == 0)
            try await store.connection.writeAsync { try $0.execute(sql: "INSERT INTO \(table)Search(\(table)Search) VALUES ('integrity-check')") }
        }
    }
}
