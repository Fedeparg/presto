import Foundation
import GRDB
import Metrics
import os

/// Respuesta guardada, ya descomprimida.
public struct CachedResponse: Sendable, Equatable {
    public let body: Data
    public let fetchedAt: Date
    /// Segundos entre `fetchedAt` y el momento de la lectura. Nunca es negativa.
    public let age: TimeInterval
}

/// Caché en disco de las respuestas de la API, con una clave de texto por respuesta.
public final class ResponseCache: Sendable {
    public struct Statistics: Sendable, Equatable {
        public let entryCount: Int
        /// Bytes de los cuerpos tal como están guardados. Es lo que limita la poda.
        public let storedBytes: Int
        /// Bytes de los cuerpos sin comprimir.
        public let originalBytes: Int
        /// Tamaño de la base de datos entera, con índices y espacio libre; sin contar el WAL.
        public let databaseBytes: Int
    }

    public struct PruneResult: Sendable, Equatable {
        public let removedEntries: Int
        public let removedBytes: Int
    }

    /// Tamaño máximo de un cuerpo sin comprimir.
    public static let maximumBodySize = 64 * 1_048_576

    /// Momento en que se pide una respuesta. Si después se borra su clave con `removeAll`, ya no se puede
    /// guardar: era de otra cuenta.
    public struct Ticket: Sendable {
        fileprivate let removals: Int
    }

    /// Lo que abarca un borrado: las claves que empiezan por `prefix`, menos las que empiezan por `exception`.
    private struct Scope: Hashable {
        let prefix: String
        var exception: String?

        func contains(_ key: String) -> Bool { key.hasPrefix(prefix) && exception.map(key.hasPrefix) != true }
    }

    private struct Pending {
        /// Borrados hechos, y el número del último de cada clase.
        var removals = 0
        var lastRemoval: [Scope: Int] = [:]
        /// Último acceso de cada clave leída que aún no se ha escrito.
        var accesses: [String: Double] = [:]
        /// Bytes escritos desde la última poda automática. `nil`: aún no se ha podado en esta sesión.
        var writtenSincePrune: Int?
    }

    /// Accesos que se acumulan antes de escribirlos.
    private static let accessBatchSize = 64

    private static let selectSQL = """
        SELECT response.fetchedAt, response.encoding, response.originalSize, responseBody.body
        FROM response JOIN responseBody ON responseBody.id = response.id
        WHERE response.key = ?
        """

    private let connection: StoreConnection
    private let configuration: LocalStore.Configuration
    private let pending = OSAllocatedUnfairLock(initialState: Pending())

    init(connection: StoreConnection, configuration: LocalStore.Configuration) {
        self.connection = connection
        self.configuration = configuration
    }

    // MARK: - Lectura

    /// Lee una respuesta bloqueando el hilo. Pensada para pintar el primer fotograma desde el
    /// hilo principal; no espera a las escrituras en curso.
    public func response(forKey key: String) throws -> CachedResponse? {
        let interval = Metrics.begin("store.read", key)
        do {
            let stored = try connection.read { try Self.fetch($0, key: key) }
            let response = try finish(stored, key: key)
            interval.end(Self.summary(response))
            return response
        } catch {
            interval.end("error")
            throw error
        }
    }

    /// Lee una respuesta sin bloquear; también descomprime fuera del actor que llama.
    @concurrent
    public func loadResponse(forKey key: String) async throws -> CachedResponse? {
        let interval = Metrics.begin("store.readAsync", key)
        do {
            let stored = try await connection.readAsync { try Self.fetch($0, key: key) }
            let response = try finish(stored, key: key)
            interval.end(Self.summary(response))
            return response
        } catch {
            interval.end("error")
            throw error
        }
    }

    private struct Stored: Sendable {
        let fetchedAt: Double
        let encoding: Int
        let originalSize: Int
        let body: Data
    }

    private static func fetch(_ db: Database, key: String) throws -> Stored? {
        let rows = try Row.fetchCursor(db.cachedStatement(sql: selectSQL), arguments: [key])
        guard let row = try rows.next() else { return nil }
        return Stored(fetchedAt: row[0], encoding: row[1], originalSize: row[2], body: row[3] ?? Data())
    }

    /// Descomprime fuera de la base de datos, para soltar cuanto antes la conexión de lectura.
    private func finish(_ stored: Stored?, key: String) throws -> CachedResponse? {
        guard let stored else { return nil }
        guard let encoding = BodyCodec.Encoding(rawValue: stored.encoding),
              let body = BodyCodec.decode(stored.body, encoding: encoding, originalSize: stored.originalSize)
        else { throw StoreError.corruptBody(key: key) }
        let now = configuration.now().timeIntervalSince1970
        noteAccess(key, at: now)
        return CachedResponse(
            body: body,
            fetchedAt: Date(timeIntervalSince1970: stored.fetchedAt),
            age: max(0, now - stored.fetchedAt)
        )
    }

    private static func summary(_ response: CachedResponse?) -> String {
        response.map { "\($0.body.count) bytes" } ?? "no está"
    }

    func warmUp() throws {
        _ = try connection.read { try Self.fetch($0, key: "") }
    }

    // MARK: - Escritura

    /// Hay que cogerlo antes de pedir la respuesta y entregarlo al guardarla.
    public func ticket() -> Ticket { Ticket(removals: pending.withLock { $0.removals }) }

    private func noteRemoval(_ scope: Scope) {
        pending.withLock {
            $0.removals += 1
            $0.lastRemoval[scope] = $0.removals
        }
    }

    private func isValid(_ ticket: Ticket, forKey key: String) -> Bool {
        pending.withLock { state in !state.lastRemoval.contains { $1 > ticket.removals && $0.contains(key) } }
    }

    /// Guarda una respuesta y sustituye la que hubiera con esa clave. Comprime fuera del actor
    /// que llama y no bloquea a los lectores.
    ///
    /// Si dos escrituras de la misma clave se cruzan, gana la de `fetchedAt` más reciente.
    /// De vez en cuando poda la caché, en la misma escritura, para mantenerla bajo su tope.
    /// Si se cancela la tarea que llama, lanza `CancellationError` y la respuesta no se guarda.
    /// - Parameter ticket: el de cuando se pidió. Si la clave se ha borrado desde entonces, no hace nada.
    @concurrent
    public func store(_ body: Data, forKey key: String, fetchedAt: Date? = nil, ticket: Ticket? = nil) async throws {
        guard body.count <= Self.maximumBodySize else { throw StoreError.bodyTooLarge(bytes: body.count) }
        let interval = Metrics.begin("store.write", key)
        defer { interval.end("\(body.count) bytes") }

        let now = configuration.now().timeIntervalSince1970
        let fetched = fetchedAt?.timeIntervalSince1970 ?? now
        let encoded = BodyCodec.encode(body)
        try await connection.writeAsync { [self] db in
            // Aquí dentro: las escrituras van de una en una, así que ningún borrado se cuela en medio.
            if let ticket, !isValid(ticket, forKey: key) { return }
            try writeAccesses(db)
            // Una fecha guardada que esté en el futuro (el reloj se ha atrasado) no impide sustituir.
            let id = try Int64.fetchOne(db.cachedStatement(sql: """
                INSERT INTO response (key, fetchedAt, lastAccess, encoding, originalSize, storedSize)
                VALUES (?1, ?2, ?3, ?4, ?5, ?6)
                ON CONFLICT(key) DO UPDATE SET
                    fetchedAt = excluded.fetchedAt, lastAccess = excluded.lastAccess, encoding = excluded.encoding,
                    originalSize = excluded.originalSize, storedSize = excluded.storedSize
                WHERE excluded.fetchedAt >= response.fetchedAt OR response.fetchedAt > ?3
                RETURNING id
                """), arguments: [key, fetched, now, encoded.encoding.rawValue, body.count, encoded.data.count])
            guard let id else { return }
            try db.cachedStatement(sql: """
                INSERT INTO responseBody (id, body) VALUES (?, ?)
                ON CONFLICT(id) DO UPDATE SET body = excluded.body
                """).execute(arguments: [id, encoded.data])
            try pruneIfNeeded(db, written: encoded.data.count)
        }
    }

    // MARK: - Borrado

    /// Elimina una respuesta. Devuelve si existía.
    @discardableResult
    public func remove(forKey key: String) async throws -> Bool {
        try await connection.writeAsync { db in
            try db.execute(sql: "DELETE FROM response WHERE key = ?", arguments: [key])
            return db.changesCount > 0
        }
    }

    /// Elimina las respuestas cuya clave empieza por `prefix`, distinguiendo mayúsculas.
    /// Devuelve cuántas. Con un prefijo vacío las elimina todas.
    /// - Parameter exception: las que empiezan por esto se quedan, y lo que esté de camino se puede guardar.
    @discardableResult
    public func removeAll(withPrefix prefix: String, except exception: String? = nil) async throws -> Int {
        noteRemoval(Scope(prefix: prefix, exception: exception))
        return try await connection.writeAsync { db in
            // `key >= ?` deja que el índice salte hasta el prefijo; `substr` descarta el resto
            // sin tener que escapar comodines, como pasaría con LIKE o GLOB.
            try db.execute(
                sql: """
                    DELETE FROM response WHERE key >= ?1 AND substr(key, 1, length(?1)) = ?1
                    AND (?2 IS NULL OR substr(key, 1, length(?2)) <> ?2)
                    """,
                arguments: [prefix, exception]
            )
            let removed = db.changesCount
            if removed > 0 { try Self.returnFreeSpace(db) }
            return removed
        }
    }

    /// Vacía la caché y devuelve el espacio al disco.
    public func removeAll() async throws {
        let interval = Metrics.begin("store.removeAll")
        defer { interval.end() }
        pending.withLock { $0.accesses.removeAll() }
        noteRemoval(Scope(prefix: ""))
        try await connection.writeAsync { db in
            try db.execute(sql: "DELETE FROM response")
            try Self.returnFreeSpace(db)
        }
    }

    // MARK: - Poda

    /// Elimina las respuestas demasiado antiguas y, después, las usadas hace más tiempo hasta
    /// que el total quepa en el tope. Lo que no se indique sale de la configuración.
    @discardableResult
    public func prune(maximumBytes: Int? = nil, maximumAge: TimeInterval? = nil) async throws -> PruneResult {
        let interval = Metrics.begin("store.prune")
        do {
            let result = try await connection.writeAsync { [self] db in
                try writeAccesses(db)
                let result = try prune(
                    db,
                    maximumBytes: maximumBytes ?? configuration.maximumCacheBytes,
                    maximumAge: maximumAge ?? configuration.maximumCacheAge
                )
                if result.removedEntries > 0 { try Self.returnFreeSpace(db) }
                return result
            }
            interval.end("\(result.removedEntries) entradas, \(result.removedBytes) bytes")
            return result
        } catch {
            interval.end("error")
            throw error
        }
    }

    /// Poda en la primera escritura de la sesión y, luego, cada vez que se ha escrito un 5 % del
    /// tope. Entre podas, la caché puede pasarse del tope en ese margen más la última respuesta.
    private func pruneIfNeeded(_ db: Database, written: Int) throws {
        let isDue = pending.withLock { state in
            if let previous = state.writtenSincePrune, previous + written < configuration.maximumCacheBytes / 20 {
                state.writtenSincePrune = previous + written
                return false
            }
            state.writtenSincePrune = 0
            return true
        }
        guard isDue else { return }
        // Sin devolver espacio al disco: las páginas libres las reutilizan las próximas escrituras.
        try prune(db, maximumBytes: configuration.maximumCacheBytes, maximumAge: configuration.maximumCacheAge)
    }

    @discardableResult
    private func prune(_ db: Database, maximumBytes: Int, maximumAge: TimeInterval?) throws -> PruneResult {
        func totals() throws -> (count: Int, bytes: Int) {
            let row = try Row.fetchOne(db, sql: "SELECT COUNT(*), IFNULL(SUM(storedSize), 0) FROM response")!
            return (row[0], row[1])
        }
        let before = try totals()
        if let maximumAge {
            let limit = configuration.now().timeIntervalSince1970 - maximumAge
            try db.execute(sql: "DELETE FROM response WHERE fetchedAt < ?", arguments: [limit])
        }
        if try totals().bytes > maximumBytes {
            // Suma tamaños de la más reciente a la más antigua y borra a partir de donde no cabe.
            try db.execute(sql: """
                DELETE FROM response WHERE id IN (
                    SELECT id FROM (
                        SELECT id, SUM(storedSize) OVER (ORDER BY lastAccess DESC, id DESC) AS runningSize FROM response
                    ) WHERE runningSize > ?
                )
                """, arguments: [maximumBytes])
        }
        let after = try totals()
        return PruneResult(removedEntries: before.count - after.count, removedBytes: before.bytes - after.bytes)
    }

    private static func returnFreeSpace(_ db: Database) throws {
        // Libera una página por fila devuelta: hay que recorrerlas todas.
        let pages = try Row.fetchCursor(db, sql: "PRAGMA incremental_vacuum")
        while try pages.next() != nil {}
    }

    // MARK: - Último acceso

    /// Apunta el acceso en memoria. Se escribe por lotes: junto a la próxima respuesta que se
    /// guarde, antes de podar, al acumular `accessBatchSize` o al llamar a `LocalStore.flush()`.
    /// Si la app muere antes, solo se pierde algo de precisión en el orden de la poda.
    private func noteAccess(_ key: String, at time: Double) {
        let isBatchFull = pending.withLock { state in
            let isNew = state.accesses.updateValue(time, forKey: key) == nil
            return isNew && state.accesses.count % Self.accessBatchSize == 0
        }
        if isBatchFull {
            Task.detached(priority: .utility) { [self] in
                do { try await flushAccesses() } catch {
                    StoreConnection.logger.error("No se han podido guardar los últimos accesos: \(error)")
                }
            }
        }
    }

    func flushAccesses() async throws {
        guard hasPendingAccesses else { return }
        try await connection.writeAsync { [self] in try writeAccesses($0) }
    }

    func flushAccessesBlocking() throws {
        guard hasPendingAccesses else { return }
        try connection.write { try writeAccesses($0) }
    }

    private var hasPendingAccesses: Bool { pending.withLock { !$0.accesses.isEmpty } }

    private func writeAccesses(_ db: Database) throws {
        let accesses = pending.withLock { state in
            defer { state.accesses.removeAll() }
            return state.accesses
        }
        guard !accesses.isEmpty else { return }
        let statement = try db.cachedStatement(sql: "UPDATE response SET lastAccess = ? WHERE key = ? AND lastAccess < ?")
        for (key, time) in accesses { try statement.execute(arguments: [time, key, time]) }
    }

    // MARK: - Depuración

    public func statistics() async throws -> Statistics {
        try await connection.readAsync { db in
            let row = try Row.fetchOne(db, sql: """
                SELECT COUNT(*), IFNULL(SUM(storedSize), 0), IFNULL(SUM(originalSize), 0),
                    (SELECT page_count FROM pragma_page_count) * (SELECT page_size FROM pragma_page_size)
                FROM response
                """)!
            return Statistics(entryCount: row[0], storedBytes: row[1], originalBytes: row[2], databaseBytes: row[3])
        }
    }
}
