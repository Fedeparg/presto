import Foundation
import GRDB
import Metrics
import Testing
@testable import Store

/// Mide la biblioteca con el tamaño de la real, en un fichero. Para cifras fiables:
///
///     swift test -c release -Xswiftc -enable-testing --filter StoreTests.LibraryPerformanceTests
///
/// La memoria, en un proceso limpio: la primera ejecución prepara el fichero y la segunda mide.
///
///     PRESTO_LIBRARY_MEMORY_FILE=/tmp/x/l.sqlite swift test … --filter LibraryPerformanceTests/memory
@Suite(.serialized) struct LibraryPerformanceTests {
    /// En depuración las cifras no valen: basta con comprobar que nada se dispara.
    #if DEBUG
    private static let (coldRuns, warmRuns) = (1, 5)
    #else
    private static let (coldRuns, warmRuns) = (20, 200)
    #endif

    @Test func readsAndWrites() async throws {
        let source = SyntheticLibrary()
        let folder = TestFolder()
        var store = LocalStore.open(at: folder.database)

        let start = ContinuousClock.now
        try await source.save(in: store.library)
        let saving = start.elapsedMilliseconds
        try await store.connection.writer.writeWithoutTransaction { _ = try $0.checkpoint(.truncate) }
        let size = try FileManager.default.attributesOfItem(atPath: folder.database.path)[.size] as! Int
        report("guardar la lectura inicial entera", String(format: "%.0f ms · fichero de %.2f MB", saving, Double(size) / 1_048_576))
        try await reportTableSizes(store)
        let sizes = try (store.library.count(of: .songs(.title)), store.library.count(of: .albums(.title)), store.library.count(of: .artists))
        #expect(sizes == (3_031, 780, 426))
        #expect(try store.library.playlistTree().count == 30)

        // En frío: conexión recién abierta, sin nada en la caché de páginas de SQLite.
        var cold: [String: [Double]] = [:]
        for _ in 0..<Self.coldRuns {
            for (name, _, read) in Self.reads {
                store = LocalStore.open(at: folder.database)
                cold[name, default: []] += try times(1) { _ = try read(store.library) }
            }
        }
        for (name, rows, read) in Self.reads {
            let warm = try times(Self.warmRuns) { _ = try read(store.library) }
            let found = try read(store.library)
            #expect(rows == nil || found == rows, "\(name): \(found)")
            report(name, "\(warm.summary) · primera tras abrir: \(cold[name]!.summary)")
            #expect(warm.median < 60)
        }
        report("abrir la base de datos", times(20) { store = LocalStore.open(at: folder.database) }.summary)

        // Una página de 100 canciones nuevas, otra vez la misma sin cambios y con un campo distinto.
        let page = Array(SyntheticLibrary(songCount: 6_100, playlistTracks: 30, playlistOnlySongs: 1).songs.suffix(2_000)).pages()
        var writes: [String: [Double]] = [:]
        for songs in page {
            for (name, records) in [("nuevas", songs), ("sin cambios", songs), ("cambiadas", songs.map { var song = $0; song.title += " bis"; return song })] {
                let start = ContinuousClock.now
                try await store.library.write { try $0.save(records) }
                writes[name, default: []].append(start.elapsedMilliseconds)
            }
        }
        for (name, values) in writes.sorted(by: { $0.key < $1.key }) { report("escribir una página de 100 canciones \(name)", values.summary) }
        let long = source.playlists[0]
        let replace = ContinuousClock.now
        try await store.library.write { try $0.replaceTracks(ofPlaylist: long.record.id, with: long.tracks.reversed()) }
        report("reemplazar las pistas de una playlist de \(long.tracks.count)", String(format: "%.1f ms", replace.elapsedMilliseconds))
    }

    /// Nombre, lectura y filas que tiene que devolver, si se saben.
    private static let reads: [(name: String, rows: Int?, read: @Sendable (LibraryStore) throws -> Int)] = [
        ("canciones, primeras 100", 100, { try $0.songs(limit: 100).count }),
        ("canciones, 100 desde la 2.900", 100, { try $0.songs(offset: 2_900, limit: 100).count }),
        ("canciones, las 3.031 por título", 3_031, { try $0.songs().count }),
        ("canciones, las 3.031 por artista", 3_031, { try $0.songs(by: .artist).count }),
        ("canciones, las 3.031 por artista al revés", 3_031, { try $0.songs(by: .artist, reversed: true).count }),
        ("canciones, las 3.031 por fecha de añadido", 3_031, { try $0.songs(by: .dateAdded).count }),
        ("álbumes, los 780 por título", 780, { try $0.albums().count }),
        ("álbumes, los 50 últimos", 50, { try $0.recentlyAddedAlbums(limit: 50).count }),
        ("artistas, los 426", 426, { try $0.artists().count }),
        ("pistas de un álbum", 4, { try $0.tracks(ofAlbum: "l.1000007").count }),
        ("álbumes de un artista", nil, { try $0.albums(ofArtist: "r.1000007").count }),
        ("pistas de una playlist de 500", 500, { try $0.tracks(ofPlaylist: "p.1000001").count }),
        ("pistas de una playlist de 2.852, todas", 2_852, { try $0.tracks(ofPlaylist: "p.1000000").count }),
        ("barra lateral", 30, { try $0.playlistTree().count }),
        ("total de canciones", 3_031, { try $0.count(of: .songs(.title)) }),
        ("letras de las canciones", nil, { try $0.sections(of: .songs(.title)).count }),
        ("buscar 1 letra: «c»", 20, { try $0.search("c").songs.count }),
        ("buscar 1 letra poco frecuente: «x»", nil, { try $0.search("x").songs.count }),
        ("buscar 3 letras: «can»", 20, { try $0.search("can").songs.count }),
        ("buscar 8 letras: «invierno»", 20, { try $0.search("invierno").songs.count }),
        ("buscar 2 palabras: «corazon lu»", nil, { try $0.search("corazon lu").songs.count }),
        ("buscar algo que no está", 0, { try $0.search("qwerty").songs.count }),
    ]

    private func reportTableSizes(_ store: LocalStore) async throws {
        let text = try await store.connection.readAsync { db in
            // `dbstat` no está en todos los SQLite del sistema.
            guard let rows = try? Row.fetchAll(db, sql: "SELECT name, SUM(pgsize) / 1024 FROM dbstat WHERE name LIKE 'library%' GROUP BY name ORDER BY 2 DESC LIMIT 14") else { return "sin dbstat" }
            return rows.map { "\($0[0] as String) \($0[1] as Int) KB" }.joined(separator: " · ")
        }
        report("lo que más ocupa", text)
    }

    @Test func memory() async throws {
        let kept = ProcessInfo.processInfo.environment["PRESTO_LIBRARY_MEMORY_FILE"].map { URL(fileURLWithPath: $0) }
        let folder = TestFolder()
        let database = kept ?? folder.database
        let isPrepared = FileManager.default.fileExists(atPath: database.path)
        if !isPrepared { try await SyntheticLibrary().save(in: LocalStore.open(at: database).library) }

        let library = LocalStore.open(at: database).library
        _ = try library.songs(limit: 1)
        let start = MemoryProbe.footprintMB()
        let songs = try library.songs()
        let songsMB = MemoryProbe.footprintMB() - start
        let albums = try library.albums()
        let albumsMB = MemoryProbe.footprintMB() - start - songsMB
        let artists = try library.artists()
        let artistsMB = MemoryProbe.footprintMB() - start - songsMB - albumsMB
        report("memoria (proceso \(isPrepared ? "limpio" : "con la preparación hecha"))", String(
            format: "%d canciones %.2f MB (fila de %d bytes, sin contar textos) · %d álbumes %.2f MB · %d artistas %.2f MB",
            songs.count, songsMB, MemoryLayout<LibrarySong>.stride, albums.count, albumsMB, artists.count, artistsMB
        ))
        withExtendedLifetime((songs, albums, artists)) {}
    }
}
