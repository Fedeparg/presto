import Foundation
import GRDB
import Testing
@testable import Store

@Suite struct LocalStoreTests {
    private static let width = StateKey("sidebar.width", default: 220.0)

    @Test func reopeningKeepsData() async throws {
        let folder = TestFolder()
        do {
            let store = LocalStore.open(at: folder.database)
            #expect(store.opening == .created)
            try await store.responses.store(Data("hola".utf8), forKey: "k")
            try store.state.set(300, for: Self.width)
            try await store.flush()
        }
        let store = LocalStore.open(at: folder.database)
        #expect(store.opening == .existing)
        #expect(try store.responses.response(forKey: "k")?.body == Data("hola".utf8))
        #expect(store.state.value(for: Self.width) == 300)
        #expect(try store.connection.read { try String.fetchOne($0, sql: "PRAGMA journal_mode") } == "wal")
    }

    /// La fase 3 añadirá tablas con búsqueda FTS5 sobre bases que ya tienen datos.
    @Test func laterMigrationKeepsExistingData() async throws {
        let folder = TestFolder()
        do {
            let store = LocalStore.open(at: folder.database)
            try await store.responses.store(Data("hola".utf8), forKey: "k")
        }
        let store = LocalStore.open(at: folder.database, configuration: .init(), migrator: Self.futureMigrator)
        #expect(store.opening == .existing)
        #expect(try store.responses.response(forKey: "k")?.body == Data("hola".utf8))
        let matches = try store.connection.write { db in
            try db.execute(sql: "INSERT INTO song (title) VALUES ('Corazón partío'), ('Otra')")
            return try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM songSearch WHERE songSearch MATCH 'corazon'")
        }
        #expect(matches == 1)
    }

    /// Someone can skip versions: each update has to open what any earlier one left, with what was in it.
    @Test(arguments: Array(Migrations.current.migrations.dropLast())) func anyEarlierVersionIsOpenedWithItsData(version: String) throws {
        let folder = TestFolder()
        try FileManager.default.createDirectory(at: folder.database.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            let old = try DatabasePool(path: folder.database.path)
            try Migrations.current.migrate(old, upTo: version)
            try old.write { try $0.execute(sql: "INSERT INTO appState (key, value) VALUES ('kept', x'0102')") }
            try old.close()
        }
        let store = LocalStore.open(at: folder.database)
        #expect(store.opening == .existing)
        #expect(try store.connection.read { try Data.fetchOne($0, sql: "SELECT value FROM appState WHERE key = 'kept'") } == Data([1, 2]))
        #expect(try store.connection.read { try Migrations.current.hasCompletedMigrations($0) })
    }

    @Test func databaseFromTheFutureIsRecreated() async throws {
        let folder = TestFolder()
        do {
            let store = LocalStore.open(at: folder.database, configuration: .init(), migrator: Self.futureMigrator)
            try await store.responses.store(Data("hola".utf8), forKey: "k")
        }
        let store = LocalStore.open(at: folder.database)
        guard case .recreated = store.opening else { Issue.record("\(store.opening)"); return }
        #expect(try store.responses.response(forKey: "k") == nil)
        try await checkWorks(store)
    }

    @Test func garbageFileIsRecreated() async throws {
        let folder = TestFolder()
        try FileManager.default.createDirectory(at: folder.database.deletingLastPathComponent(), withIntermediateDirectories: true)
        try randomBody(50_000).write(to: folder.database)
        let store = LocalStore.open(at: folder.database)
        guard case .recreated = store.opening else { Issue.record("\(store.opening)"); return }
        try await checkWorks(store)
    }

    /// Cabecera intacta y todo lo demás machacado: se descubre al abrir.
    @Test func damagedSchemaIsRecreatedOnOpen() async throws {
        let folder = TestFolder()
        try await fillAndDamage(folder.database, from: 0.01)
        let store = LocalStore.open(at: folder.database)
        guard case .recreated = store.opening else { Issue.record("\(store.opening)"); return }
        try await checkWorks(store)
    }

    /// Solo están dañados los cuerpos: la apertura no lo nota, la lectura falla y queda la marca
    /// para que la siguiente apertura empiece de cero.
    @Test func damagedBodiesAreRecreatedOnNextOpen() async throws {
        let folder = TestFolder()
        try await fillAndDamage(folder.database, from: 0.5)
        do {
            let damaged = LocalStore.open(at: folder.database)
            #expect(damaged.opening == .existing)
            #expect(throws: DatabaseError.self) {
                for index in 0..<50 { _ = try damaged.responses.response(forKey: "k\(index)") }
            }
        }
        let store = LocalStore.open(at: folder.database)
        #expect(store.opening == .recreated(reason: "markedAsCorrupt"))
        try await checkWorks(store)
    }

    /// Crea una base con 1 MB de respuestas y sobrescribe el fichero desde esa fracción hasta el final.
    private func fillAndDamage(_ database: URL, from fraction: Double) async throws {
        do {
            let store = LocalStore.open(at: database)
            for index in 0..<50 { try await store.responses.store(randomBody(20_000), forKey: "k\(index)") }
            // Pasa el contenido del WAL al fichero principal, que es el que se va a dañar.
            try await store.connection.writer.writeWithoutTransaction { _ = try $0.checkpoint(.truncate) }
        }
        let handle = try FileHandle(forUpdating: database)
        let size = try handle.seekToEnd()
        let offset = max(4096, UInt64(Double(size) * fraction))
        try handle.seek(toOffset: offset)
        try handle.write(contentsOf: Data(repeating: 0xAB, count: Int(size - offset)))
        try handle.close()
    }

    @Test func corruptionMarkForcesRecreation() async throws {
        let folder = TestFolder()
        do {
            let store = LocalStore.open(at: folder.database)
            try await store.responses.store(Data("hola".utf8), forKey: "k")
            #expect(throws: DatabaseError.self) {
                try store.connection.read { _ in throw DatabaseError(resultCode: .SQLITE_CORRUPT) }
            }
        }
        let store = LocalStore.open(at: folder.database)
        #expect(store.opening == .recreated(reason: "markedAsCorrupt"))
        try await checkWorks(store)
        #expect(!FileManager.default.fileExists(atPath: StoreConnection.corruptionMark(for: folder.database).path))
    }

    /// Si no se puede borrar lo de la cuenta anterior, la próxima vez se empieza de cero.
    @Test(arguments: [true, false])
    func whatCannotBeErasedForcesRecreation(isLibrary: Bool) async throws {
        let folder = TestFolder()
        do {
            let store = LocalStore.open(at: folder.database)
            try await store.responses.store(Data("hola".utf8), forKey: "/v1/me/x")
            try await store.library.write { try $0.save([LibrarySongRecord(id: "i.1", title: "a", artist: "b", addedOrder: 1)]) }
            try await store.connection.writeAsync {
                try $0.execute(sql: "CREATE TRIGGER lleno BEFORE DELETE ON \(isLibrary ? "librarySong" : "response") BEGIN SELECT RAISE(ABORT, 'no se puede'); END")
            }
            await #expect(throws: DatabaseError.self) {
                if isLibrary { try await store.library.removeAll() } else { try await store.responses.removeAll(withPrefix: "/v1/me/") }
            }
        }
        let store = LocalStore.open(at: folder.database)
        #expect(store.opening == .recreated(reason: "markedAsCorrupt"))
        #expect(try store.library.songs().isEmpty)
        try await checkWorks(store)
    }

    /// Cancelar el borrado no es que no se pueda.
    @Test func cancellingAnErasureKeepsTheFile() async throws {
        let folder = TestFolder()
        do {
            let store = LocalStore.open(at: folder.database)
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                try await store.library.removeAll()
            }
            await #expect(throws: CancellationError.self) { try await task.value }
        }
        #expect(LocalStore.open(at: folder.database).opening == .existing)
    }

    /// La ruta es una carpeta: el disco no se puede usar y no hay nada que borrar.
    @Test func unusablePathFallsBackToMemory() async throws {
        let folder = TestFolder()
        let precious = folder.database.appendingPathComponent("no-borrar")
        try FileManager.default.createDirectory(at: folder.database, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: precious)
        let store = LocalStore.open(at: folder.database)
        guard case .inMemory = store.opening else { Issue.record("\(store.opening)"); return }
        #expect(store.fileURL == nil)
        #expect(FileManager.default.fileExists(atPath: precious.path))
        try await checkWorks(store)
    }

    @Test func inMemoryWorks() async throws {
        try await checkWorks(LocalStore.inMemory())
    }

    @Test func temporaryRemovesItsFolder() async throws {
        var store: LocalStore? = try LocalStore.temporary()
        let folder = try #require(store?.fileURL).deletingLastPathComponent()
        #expect(FileManager.default.fileExists(atPath: folder.path))
        store = nil
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    private func checkWorks(_ store: LocalStore) async throws {
        try await store.responses.store(syntheticJSON(size: 5_000), forKey: "prueba")
        #expect(try store.responses.response(forKey: "prueba") != nil)
        try store.state.set(250, for: Self.width)
        try await store.flush()
        #expect(store.state.value(for: Self.width) == 250)
        #expect(try await store.responses.prune(maximumBytes: 0).removedEntries >= 1)
    }

    private static var futureMigrator: DatabaseMigrator {
        var migrator = Migrations.current
        migrator.registerMigration("v2-prueba") { db in
            try db.create(table: "song") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("title", .text).notNull()
            }
            try db.create(virtualTable: "songSearch", using: FTS5()) { t in
                t.synchronize(withTable: "song")
                t.tokenizer = .unicode61()
                t.column("title")
            }
        }
        return migrator
    }
}
