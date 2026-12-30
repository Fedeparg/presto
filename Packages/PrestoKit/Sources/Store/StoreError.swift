import Foundation

/// Errores propios del módulo. Los de SQLite llegan como `DatabaseError` de GRDB.
public enum StoreError: Error, Equatable, Sendable {
    /// El fichero lo creó una versión de Presto más nueva que esta.
    case databaseFromTheFuture
    /// En una sesión anterior SQLite detectó que el fichero estaba dañado.
    case markedAsCorrupt
    /// El cuerpo guardado no se puede descomprimir.
    case corruptBody(key: String)
    /// El cuerpo supera `ResponseCache.maximumBodySize`.
    case bodyTooLarge(bytes: Int)
    /// La biblioteca se ha vaciado o ha cambiado de cuenta desde que empezó esta escritura.
    case libraryChangedOwner
}
