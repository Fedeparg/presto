import Foundation
import GRDB
import Metrics

/// Base de datos local de Presto: biblioteca del usuario, caché de respuestas de la API y estado
/// pequeño de la app.
///
/// Se crea una vez al arrancar y se puede usar desde cualquier hilo o actor.
public final class LocalStore: Sendable {
    public struct Configuration: Sendable {
        /// Tope de la caché de respuestas en disco, contando los cuerpos ya comprimidos.
        public var maximumCacheBytes: Int
        /// Las respuestas obtenidas hace más tiempo se eliminan al podar. `nil`: no caducan.
        public var maximumCacheAge: TimeInterval?
        /// Caché de páginas de SQLite, en KB, para CADA conexión (una de escritura y las de lectura).
        public var pageCacheKB: Int
        /// Lecturas simultáneas. Las conexiones se abren según hacen falta.
        public var maximumReaders: Int
        /// Reloj; los tests lo sustituyen.
        var now: @Sendable () -> Date = { Date() }

        public init(
            maximumCacheBytes: Int = 200 * 1_048_576,
            maximumCacheAge: TimeInterval? = nil,
            pageCacheKB: Int = 512,
            maximumReaders: Int = 4
        ) {
            self.maximumCacheBytes = maximumCacheBytes
            self.maximumCacheAge = maximumCacheAge
            self.pageCacheKB = pageCacheKB
            self.maximumReaders = maximumReaders
        }
    }

    /// Cómo ha ido la apertura. `recreated` y `inMemory` llevan el motivo, para el panel de depuración.
    public enum Opening: Sendable, Equatable {
        case existing
        case created
        /// El fichero no servía (dañado o de una versión futura): se ha borrado y creado vacío.
        case recreated(reason: String)
        /// No se puede usar el disco: se trabaja en memoria y nada sobrevive a la sesión.
        case inMemory(reason: String)
    }

    public let responses: ResponseCache
    public let state: StateStore
    public let library: LibraryStore
    public let opening: Opening
    /// `nil` si la base de datos vive en memoria.
    public var fileURL: URL? { connection.fileURL }

    let connection: StoreConnection

    // MARK: - Apertura

    /// Abre la base de datos, o la crea junto con su carpeta. Nunca falla:
    ///
    /// - Si el fichero está dañado, es de una versión futura o no se puede migrar, lo borra y
    ///   lo crea vacío. Se pierden la caché, el estado y la copia de la biblioteca, que no son
    ///   datos únicos del usuario.
    /// - Si el problema es otro (sin permisos, disco lleno, fichero bloqueado), NO borra nada
    ///   y trabaja en memoria hasta el próximo arranque, con la caché limitada a 8 MB.
    public static func open(at fileURL: URL, configuration: Configuration = Configuration()) -> LocalStore {
        open(at: fileURL, configuration: configuration, migrator: Migrations.current)
    }

    /// Base de datos en memoria, para tests y vistas previas. No es un `DatabasePool`: las
    /// lecturas esperan a las escrituras.
    public static func inMemory(configuration: Configuration = Configuration()) -> LocalStore {
        inMemory(configuration: configuration, reason: "pedido", migrator: Migrations.current)
    }

    /// Base de datos en una carpeta temporal propia, que se borra al liberar el almacén.
    public static func temporary(configuration: Configuration = Configuration()) throws -> LocalStore {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PrestoStore-\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent("presto.sqlite")
        let pool = try openPool(at: fileURL, configuration: configuration, migrator: Migrations.current)
        let connection = StoreConnection(writer: pool, mainReader: openMainReader(at: fileURL), fileURL: fileURL, directoryToRemove: directory)
        return try LocalStore(connection: connection, configuration: configuration, opening: .created)
    }

    static func open(at fileURL: URL, configuration: Configuration, migrator: DatabaseMigrator) -> LocalStore {
        let interval = Metrics.begin("store.open")
        defer { interval.end() }

        func attempt(_ opening: Opening) throws -> LocalStore {
            try MainThreadWait.allow("al abrir la app: sin base no hay primer fotograma") { try opened(opening) }
        }

        func opened(_ opening: Opening) throws -> LocalStore {
            let pool = try openPool(at: fileURL, configuration: configuration, migrator: migrator)
            let connection = StoreConnection(writer: pool, mainReader: openMainReader(at: fileURL), fileURL: fileURL)
            return try LocalStore(connection: connection, configuration: configuration, opening: opening)
        }

        do {
            let exists = FileManager.default.fileExists(atPath: fileURL.path)
            do {
                if FileManager.default.fileExists(atPath: StoreConnection.corruptionMark(for: fileURL).path) {
                    throw StoreError.markedAsCorrupt
                }
                return try attempt(exists ? .existing : .created)
            } catch where isUnusableFile(error) {
                StoreConnection.logger.error("Se descarta la base de datos local: \(error)")
                try removeFiles(at: fileURL)
                return try attempt(.recreated(reason: "\(error)"))
            }
        } catch {
            StoreConnection.logger.error("Sin base de datos en disco; se trabaja en memoria: \(error)")
            var limited = configuration
            limited.maximumCacheBytes = min(configuration.maximumCacheBytes, 8 * 1_048_576)
            return inMemory(configuration: limited, reason: "\(error)", migrator: migrator)
        }
    }

    private static func inMemory(configuration: Configuration, reason: String, migrator: DatabaseMigrator) -> LocalStore {
        do {
            let queue = try DatabaseQueue(configuration: sqliteConfiguration(configuration))
            try migrator.migrate(queue)
            let connection = StoreConnection(writer: queue, fileURL: nil)
            return try LocalStore(connection: connection, configuration: configuration, opening: .inMemory(reason: reason))
        } catch {
            // Sin disco de por medio, solo puede fallar por una migración mal escrita.
            fatalError("No se puede crear la base de datos en memoria: \(error)")
        }
    }

    private init(connection: StoreConnection, configuration: Configuration, opening: Opening) throws {
        self.connection = connection
        self.opening = opening
        responses = ResponseCache(connection: connection, configuration: configuration)
        state = try StateStore(connection: connection)
        library = LibraryStore(connection: connection)
        // Deja abierta una conexión de lectura con la consulta preparada: sin esto, ese coste
        // lo pagaría la primera lectura, que es la del primer fotograma.
        try responses.warmUp()
    }

    private static func openPool(at fileURL: URL, configuration: Configuration, migrator: DatabaseMigrator) throws -> DatabasePool {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let pool = try DatabasePool(path: fileURL.path, configuration: sqliteConfiguration(configuration))
        if try pool.read(migrator.hasBeenSuperseded) { throw StoreError.databaseFromTheFuture }
        try migrator.migrate(pool)
        return pool
    }

    /// La del hilo principal (`StoreConnection.mainReader`). Si no se puede abrir, lee por las de todos.
    private static func openMainReader(at fileURL: URL) -> DatabaseQueue? {
        var sqlite = GRDB.Configuration()
        sqlite.label = "Presto.main"
        sqlite.readonly = true
        sqlite.busyMode = .timeout(2)
        sqlite.prepareDatabase { try $0.execute(sql: "PRAGMA cache_size = -4096") }
        do { return try DatabaseQueue(path: fileURL.path, configuration: sqlite) } catch {
            StoreConnection.logger.error("El hilo principal no tiene su propia conexión: \(error)")
            return nil
        }
    }

    private static func sqliteConfiguration(_ configuration: Configuration) -> GRDB.Configuration {
        var sqlite = GRDB.Configuration()
        sqlite.label = "Presto"
        sqlite.maximumReaderCount = max(1, configuration.maximumReaders)
        sqlite.busyMode = .timeout(2)
        let pageCacheKB = max(64, configuration.pageCacheKB)
        sqlite.prepareDatabase { db in
            // En negativo, SQLite entiende KB en vez de páginas. Su valor por defecto es 2 MB por conexión.
            try db.execute(sql: "PRAGMA cache_size = -\(pageCacheKB)")
            if !db.configuration.readonly {
                // Permite devolver espacio al disco tras borrar. Solo tiene efecto en un fichero
                // recién creado, antes de la primera tabla.
                try db.execute(sql: "PRAGMA auto_vacuum = INCREMENTAL")
                // Tamaño al que se recorta el fichero WAL después de una escritura grande.
                try db.execute(sql: "PRAGMA journal_size_limit = \(4 * 1_048_576)")
            }
        }
        return sqlite
    }

    /// Distingue «este fichero no sirve» de los fallos del entorno, en los que borrar no arregla nada.
    private static func isUnusableFile(_ error: any Error) -> Bool {
        if error is StoreError { return true }
        guard let code = (error as? DatabaseError)?.resultCode else { return false }
        switch code {
        case .SQLITE_CORRUPT, .SQLITE_NOTADB: return true
        // Una migración que choca con lo que ya hay: tabla repetida, columna que falta, etc.
        case .SQLITE_ERROR, .SQLITE_CONSTRAINT, .SQLITE_MISMATCH, .SQLITE_SCHEMA: return true
        default: return false
        }
    }

    private static func removeFiles(at fileURL: URL) throws {
        // La marca va la última: si algo falla a medias, el próximo arranque lo vuelve a intentar.
        let paths = ["-wal", "-shm", ""].map { fileURL.path + $0 } + [StoreConnection.corruptionMark(for: fileURL).path]
        for path in paths where FileManager.default.fileExists(atPath: path) {
            try FileManager.default.removeItem(atPath: path)
        }
    }

    // MARK: - Mantenimiento

    /// Escribe lo que esté pendiente (estado y marcas de último acceso).
    public func flush() async throws {
        try await state.flush()
        try await responses.flushAccesses()
    }

    /// Igual que `flush()`, pero bloquea el hilo hasta terminar. Para `applicationWillTerminate`.
    public func flushBlocking() throws {
        try MainThreadWait.allow("al cerrar la app, para no perder nada") {
            try state.flushBlocking()
            try responses.flushAccessesBlocking()
        }
    }

    /// Suelta las cachés de páginas de SQLite sin esperar. Para avisos de presión de memoria.
    public func releaseMemory() {
        connection.releaseMemory()
    }
}
