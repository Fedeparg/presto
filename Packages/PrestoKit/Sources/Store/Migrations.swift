import GRDB

/// Historia del esquema de la base de datos.
///
/// Para añadir tablas (la biblioteca de la fase 3, por ejemplo) se registra una migración
/// nueva AL FINAL, sin tocar las anteriores: GRDB apunta en cada fichero cuáles se han
/// aplicado y solo ejecuta las que faltan.
///
///     migrator.registerMigration("v2-library") { db in
///         try db.create(table: "librarySong") { t in
///             t.primaryKey("id", .text)
///             t.column("title", .text).notNull()
///             t.column("artistName", .text).notNull()
///         }
///         // Índice de búsqueda que se mantiene solo, con disparadores, a partir de la tabla.
///         try db.create(virtualTable: "librarySongSearch", using: FTS5()) { t in
///             t.synchronize(withTable: "librarySong")
///             t.tokenizer = .unicode61()
///             t.column("title")
///             t.column("artistName")
///         }
///     }
///
/// Las reglas son dos:
/// - Una migración publicada no se edita ni se renombra. Si estaba mal, se corrige con otra.
/// - Abrir con una versión antigua de Presto un fichero que ya tiene migraciones posteriores
///   lo descarta y lo crea de nuevo (ver `LocalStore.open`). Solo puede haber aquí datos que
///   se puedan volver a pedir a Apple Music o cuya pérdida no importe.
enum Migrations {
    static var current: DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1-responses-and-state") { db in
            // Los metadatos van separados de los cuerpos: marcar un acceso o calcular el tamaño
            // total solo toca filas pequeñas, sin leer ni reescribir cientos de KB.
            try db.execute(sql: """
                CREATE TABLE response (
                    id INTEGER PRIMARY KEY,
                    key TEXT NOT NULL UNIQUE,
                    fetchedAt REAL NOT NULL,
                    lastAccess REAL NOT NULL,
                    encoding INTEGER NOT NULL,
                    originalSize INTEGER NOT NULL,
                    storedSize INTEGER NOT NULL
                );
                CREATE TABLE responseBody (
                    id INTEGER PRIMARY KEY REFERENCES response(id) ON DELETE CASCADE,
                    body BLOB
                );
                CREATE TABLE appState (
                    key TEXT NOT NULL PRIMARY KEY,
                    value BLOB NOT NULL
                ) WITHOUT ROWID;
                """)
        }

        return migrator
    }
}
