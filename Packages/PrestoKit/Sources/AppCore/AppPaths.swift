import Foundation

/// Dónde guarda Presto sus datos en disco.
public struct AppPaths: Sendable {
    /// `~/Library/Application Support/Presto`: base de datos y token de la app.
    public let support: URL
    /// `~/Library/Caches/app.presto.Presto`: lo que se puede borrar sin perder nada.
    public let caches: URL

    public var database: URL { support.appendingPathComponent("Presto.sqlite") }
    public var developerToken: URL { support.appendingPathComponent("developer-token.json") }

    public init(support: URL, caches: URL) {
        self.support = support
        self.caches = caches
    }

    /// Rutas reales del usuario. Crea las carpetas si no existen.
    public static func standard(fileManager: FileManager = .default) throws -> AppPaths {
        let support = try fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Presto", isDirectory: true)
        let caches = try fileManager.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("app.presto.Presto", isDirectory: true)
        try fileManager.createDirectory(at: support, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: caches, withIntermediateDirectories: true)
        return AppPaths(support: support, caches: caches)
    }
}
