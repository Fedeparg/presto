import Foundation
import GRDB
import Metrics
import os

/// Conexión compartida por la caché y el estado. Se cierra cuando nadie la usa.
final class StoreConnection: Sendable {
    static let logger = Logger(subsystem: "app.presto.Presto", category: "Store")

    let writer: any DatabaseWriter
    /// `nil` si la base de datos vive en memoria.
    let fileURL: URL?
    /// La conexión con la que lee el hilo principal, y solo él.
    ///
    /// Con las del `DatabasePool` tenía que esperar a que quedara una libre: son cuatro, y una sincronización o varias
    /// páginas leyéndose a la vez las ocupan todas, con menos prioridad que él. Esta no la usa nadie más, y guarda en
    /// memoria las páginas de la biblioteca que ya ha leído. `nil` si la base vive en memoria.
    private let mainReader: DatabaseQueue?
    private let directoryToRemove: URL?

    init(writer: any DatabaseWriter, mainReader: DatabaseQueue? = nil, fileURL: URL?, directoryToRemove: URL? = nil) {
        self.writer = writer
        self.mainReader = mainReader
        self.fileURL = fileURL
        self.directoryToRemove = directoryToRemove
    }

    deinit {
        try? mainReader?.close()
        try? writer.close()
        if let directoryToRemove { try? FileManager.default.removeItem(at: directoryToRemove) }
    }

    /// Lee bloqueando el hilo. Desde el principal va por su propia conexión: las del fondo no le hacen cola.
    func read<T>(_ name: StaticString = #function, _ body: (Database) throws -> T) throws -> T {
        do {
            return try MainThreadWait.watch(.read, "\(name)") {
                if Thread.isMainThread, let mainReader { return try mainReader.read(body) }
                return try writer.read(body)
            }
        } catch { throw noting(error) }
    }

    func readAsync<T: Sendable>(_ body: @escaping @Sendable (Database) throws -> T) async throws -> T {
        do { return try await writer.read(body) } catch { throw noting(error) }
    }

    /// Escribe bloqueando el hilo, y antes espera a las escrituras en marcha. Solo para cerrar la app.
    func write<T>(_ name: StaticString = #function, _ body: (Database) throws -> T) throws -> T {
        do { return try MainThreadWait.watch(.write, "\(name)") { try writer.write(body) } } catch { throw noting(error) }
    }

    func writeAsync<T: Sendable>(_ body: @escaping @Sendable (Database) throws -> T) async throws -> T {
        do { return try await writer.write(body) } catch { throw noting(error) }
    }

    /// Suelta las páginas que guardan en memoria las conexiones, sin esperar.
    func releaseMemory() {
        if let pool = writer as? DatabasePool { pool.releaseMemoryEventually() }
        mainReader?.asyncRead { if let db = try? $0.get() { db.releaseMemory() } }
    }

    /// Devuelve al disco las páginas que ya no se usan.
    static func returnFreeSpace(_ db: Database) throws {
        // Libera una página por fila devuelta: hay que recorrerlas todas.
        let pages = try Row.fetchCursor(db, sql: "PRAGMA incremental_vacuum")
        while try pages.next() != nil {}
    }

    /// Un borrado que no deja rastro en el fichero, para lo que era de otra cuenta. Un `DELETE` normal solo
    /// suelta las páginas: lo que decían sigue ahí, y en el fichero WAL, hasta que se vuelvan a usar.
    ///
    /// `body` va en su transacción. Si no se puede borrar, el fichero queda marcado y el próximo arranque lo
    /// crea de nuevo: perder la caché y la copia de la biblioteca es mejor que enseñar las de otra persona.
    /// Lo demás es limpieza: si falla se apunta, porque el borrado ya está hecho.
    func eraseAsync<T: Sendable>(_ body: @escaping @Sendable (Database) throws -> T) async throws -> T {
        do {
            return try await writer.writeWithoutTransaction { try self.erase(in: $0, body) }
        } catch {
            throw notingErasure(error)
        }
    }

    /// The same, blocking the thread. Only for closing the app.
    func erase<T>(_ name: StaticString = #function, _ body: (Database) throws -> T) throws -> T {
        do {
            return try MainThreadWait.watch(.write, "\(name)") { try writer.writeWithoutTransaction { try erase(in: $0, body) } }
        } catch {
            throw notingErasure(error)
        }
    }

    private func erase<T>(in db: Database, _ body: (Database) throws -> T) throws -> T {
        try db.execute(sql: "PRAGMA secure_delete = ON")
        defer { try? db.execute(sql: "PRAGMA secure_delete = FAST") }
        var result: T?
        try db.inTransaction {
            result = try body(db)
            try Self.returnFreeSpace(db)
            return .commit
        }
        if fileURL != nil {
            do { _ = try db.checkpoint(.truncate) } catch {
                Self.logger.error("Lo borrado puede seguir un tiempo en el fichero WAL: \(error)")
            }
        }
        return result!
    }

    private func notingErasure(_ error: any Error) -> any Error {
        // Cancelar no es fallar: quien lo ha pedido lo volverá a pedir.
        if !(error is CancellationError) { mark("No se ha podido borrar lo de otra cuenta", error) }
        return error
    }

    /// Si SQLite dice que el fichero está dañado, deja una marca al lado para que la próxima
    /// apertura lo cree de nuevo. Comprobar la integridad en cada arranque sería caro.
    private func noting(_ error: any Error) -> any Error {
        if Self.isCorruption(error) { mark("Base de datos dañada", error) }
        return error
    }

    private func mark(_ reason: String, _ error: any Error) {
        Self.logger.error("\(reason, privacy: .public); la base de datos se creará de nuevo en el próximo arranque: \(error)")
        guard let fileURL else { return }
        FileManager.default.createFile(atPath: Self.corruptionMark(for: fileURL).path, contents: nil)
    }

    static func isCorruption(_ error: any Error) -> Bool {
        guard let code = (error as? DatabaseError)?.resultCode else { return false }
        return code == .SQLITE_CORRUPT || code == .SQLITE_NOTADB
    }

    static func corruptionMark(for fileURL: URL) -> URL {
        URL(fileURLWithPath: fileURL.path + ".corrupt")
    }
}
