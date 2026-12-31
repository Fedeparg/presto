import GRDB

/// Historia del esquema de la base de datos.
///
/// Para añadir tablas se registra una migración nueva AL FINAL, sin tocar las anteriores: GRDB
/// apunta en cada fichero cuáles se han aplicado y solo ejecuta las que faltan.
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

        migrator.registerMigration("v2-library", migrate: LibrarySchema.create)

        migrator.registerMigration("v3-library-editing") { db in
            // La sincronización no trae las favoritas: aquí están las que se han marcado desde Presto y
            // las que Apple ha dicho al preguntarle por lo que se ve en pantalla. Los índices sirven para saber si algo del catálogo está en la biblioteca.
            try db.execute(sql: """
                CREATE TABLE libraryFavorite (
                    kind TEXT NOT NULL,
                    id TEXT NOT NULL,
                    PRIMARY KEY (kind, id)
                ) WITHOUT ROWID;
                CREATE INDEX librarySongByCatalogID ON librarySong(catalogID);
                CREATE INDEX libraryAlbumByCatalogID ON libraryAlbum(catalogID);
                CREATE INDEX libraryPlaylistByCatalogID ON libraryPlaylist(catalogID);
                """)
        }

        migrator.registerMigration("v4-library-awaited-albums") { db in
            // Álbumes añadidos desde Presto cuyas canciones aún no ha traído la sincronización: hasta
            // entonces no se dan por vacíos. Ver `LibraryStore.hasSongs`.
            try db.execute(sql: """
                CREATE TABLE libraryAwaitedAlbum (
                    id TEXT NOT NULL PRIMARY KEY,
                    since REAL NOT NULL
                ) WITHOUT ROWID;
                """)
        }

        migrator.registerMigration("v5-library-local-rows") { db in
            // Filas que ha escrito «Añadir a la biblioteca» y no la sincronización: solo tienen lo que se
            // veía en pantalla, aunque su identificador ya sea el de Apple. Ver `LibraryTransaction.received`.
            try db.execute(sql: """
                ALTER TABLE librarySong ADD COLUMN isLocal INTEGER NOT NULL DEFAULT 0;
                ALTER TABLE libraryAlbum ADD COLUMN isLocal INTEGER NOT NULL DEFAULT 0;
                """)
        }

        migrator.registerMigration("v6-library-full-sync") { db in
            // Cuándo se leyó por última vez la biblioteca entera. NULL: no consta, así que toca.
            try db.execute(sql: "ALTER TABLE libraryInfo ADD COLUMN fullSyncAt REAL")
        }

        // Han cambiado las reglas de `TextKey.searchable`: los títulos de signos y los que no llevan espacios.
        migrator.registerMigration("v7-library-search-words", migrate: LibrarySchema.rebuildSearch)

        return migrator
    }
}
