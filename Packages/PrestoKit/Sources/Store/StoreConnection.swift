import Foundation
import GRDB
import os

/// Conexión compartida por la caché y el estado. Se cierra cuando nadie la usa.
final class StoreConnection: Sendable {
    static let logger = Logger(subsystem: "app.presto.Presto", category: "Store")

    let writer: any DatabaseWriter
    /// `nil` si la base de datos vive en memoria.
    let fileURL: URL?
    private let directoryToRemove: URL?

    init(writer: any DatabaseWriter, fileURL: URL?, directoryToRemove: URL? = nil) {
        self.writer = writer
        self.fileURL = fileURL
        self.directoryToRemove = directoryToRemove
    }

    deinit {
        try? writer.close()
        if let directoryToRemove { try? FileManager.default.removeItem(at: directoryToRemove) }
    }

    func read<T>(_ body: (Database) throws -> T) throws -> T {
        do { return try writer.read(body) } catch { throw noting(error) }
    }

    func readAsync<T: Sendable>(_ body: @escaping @Sendable (Database) throws -> T) async throws -> T {
        do { return try await writer.read(body) } catch { throw noting(error) }
    }

    func write<T>(_ body: (Database) throws -> T) throws -> T {
        do { return try writer.write(body) } catch { throw noting(error) }
    }

    func writeAsync<T: Sendable>(_ body: @escaping @Sendable (Database) throws -> T) async throws -> T {
        do { return try await writer.write(body) } catch { throw noting(error) }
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
            return try await writer.writeWithoutTransaction { db in
                try db.execute(sql: "PRAGMA secure_delete = ON")
                defer { try? db.execute(sql: "PRAGMA secure_delete = FAST") }
                var result: T?
                try db.inTransaction {
                    result = try body(db)
                    try Self.returnFreeSpace(db)
                    return .commit
                }
                if self.fileURL != nil {
                    do { _ = try db.checkpoint(.truncate) } catch {
                        Self.logger.error("Lo borrado puede seguir un tiempo en el fichero WAL: \(error)")
                    }
                }
                return result!
            }
        } catch {
            // Cancelar no es fallar: quien lo ha pedido lo volverá a pedir.
            if !(error is CancellationError) { mark("No se ha podido borrar lo de otra cuenta", error) }
            throw error
        }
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
