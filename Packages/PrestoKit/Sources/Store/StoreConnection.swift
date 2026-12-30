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

    /// Si SQLite dice que el fichero está dañado, deja una marca al lado para que la próxima
    /// apertura lo cree de nuevo. Comprobar la integridad en cada arranque sería caro.
    private func noting(_ error: any Error) -> any Error {
        if let fileURL, Self.isCorruption(error) {
            Self.logger.error("Base de datos dañada; se creará de nuevo en el próximo arranque: \(error)")
            FileManager.default.createFile(atPath: Self.corruptionMark(for: fileURL).path, contents: nil)
        }
        return error
    }

    static func isCorruption(_ error: any Error) -> Bool {
        guard let code = (error as? DatabaseError)?.resultCode else { return false }
        return code == .SQLITE_CORRUPT || code == .SQLITE_NOTADB
    }

    static func corruptionMark(for fileURL: URL) -> URL {
        URL(fileURLWithPath: fileURL.path + ".corrupt")
    }
}
