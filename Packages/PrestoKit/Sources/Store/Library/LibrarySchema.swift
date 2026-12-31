import GRDB

/// Tablas de la biblioteca del usuario. Todo se puede volver a pedir a Apple Music.
enum LibrarySchema {
    static func create(_ db: Database) throws {
        // Cada elemento tiene una clave entera propia (`key`), que es la que usan los índices, las
        // pistas de playlist y la búsqueda; el identificador de Apple solo se guarda una vez.
        //
        // Las columnas `…Sort` son claves de `TextKey.sort`: se ordena comparando bytes.
        try db.execute(sql: """
            -- Canciones y álbumes comparten carátula: unas 3.000 canciones usan unas 800 imágenes y cada
            -- dirección mide unos 140 bytes. La clave es un resumen de la dirección (`LibraryTransaction.key(ofArtwork:)`).
            CREATE TABLE libraryArtwork (
                key INTEGER PRIMARY KEY,
                url TEXT NOT NULL,
                width INTEGER,
                height INTEGER,
                background TEXT
            );

            CREATE TABLE libraryAlbum (
                key INTEGER PRIMARY KEY,
                id TEXT NOT NULL UNIQUE,
                title TEXT NOT NULL,
                artist TEXT NOT NULL,
                artworkKey INTEGER,
                isExplicit INTEGER NOT NULL,
                trackCount INTEGER,
                genre TEXT,
                releaseDate TEXT,
                dateAdded INTEGER,
                catalogID TEXT,
                playID TEXT,
                playKind TEXT,
                playIsLibrary INTEGER,
                titleSort TEXT NOT NULL,
                artistSort TEXT NOT NULL,
                -- Reseña del catálogo. Va la última para que recorrer la lista no pase por ella: la
                -- tienen uno de cada cinco álbumes de la biblioteca medida, y alguna pasa de 1 KB.
                notes TEXT
            );
            CREATE INDEX libraryAlbumByTitle ON libraryAlbum(titleSort, artistSort);
            CREATE INDEX libraryAlbumByArtist ON libraryAlbum(artistSort, titleSort);
            CREATE INDEX libraryAlbumByDateAdded ON libraryAlbum(dateAdded);

            -- `isInLibrary = 0`: la canción solo está en alguna playlist. No sale en las listas.
            CREATE TABLE librarySong (
                key INTEGER PRIMARY KEY,
                id TEXT NOT NULL UNIQUE,
                isInLibrary INTEGER NOT NULL,
                title TEXT NOT NULL,
                artist TEXT NOT NULL,
                album TEXT,
                albumID TEXT,
                artistID TEXT,
                artworkKey INTEGER,
                isExplicit INTEGER NOT NULL,
                discNumber INTEGER,
                trackNumber INTEGER,
                duration INTEGER,
                genre TEXT,
                releaseDate TEXT,
                -- La API no da la fecha en que se añadió una canción, pero sí las ordena por ella:
                -- se guarda el puesto, de la más antigua (0) a la más reciente.
                addedOrder INTEGER,
                catalogID TEXT,
                playID TEXT,
                playKind TEXT,
                playIsLibrary INTEGER,
                titleSort TEXT NOT NULL,
                artistSort TEXT NOT NULL,
                albumSort TEXT NOT NULL
            );
            CREATE INDEX librarySongByTitle ON librarySong(titleSort, artistSort) WHERE isInLibrary = 1;
            CREATE INDEX librarySongByArtist ON librarySong(artistSort, albumSort, discNumber, trackNumber) WHERE isInLibrary = 1;
            CREATE INDEX librarySongByAlbum ON librarySong(albumSort, albumID, discNumber, trackNumber) WHERE isInLibrary = 1;
            CREATE INDEX librarySongByAddedOrder ON librarySong(addedOrder) WHERE isInLibrary = 1;
            CREATE INDEX librarySongByDuration ON librarySong(duration) WHERE isInLibrary = 1;
            CREATE INDEX librarySongOfAlbum ON librarySong(albumID, discNumber, trackNumber) WHERE isInLibrary = 1;
            CREATE INDEX librarySongOfArtist ON librarySong(artistID) WHERE isInLibrary = 1;

            -- Artistas de una canción a partir del segundo. El primero va en `librarySong.artistID`.
            CREATE TABLE librarySongExtraArtist (
                artistID TEXT NOT NULL,
                songKey INTEGER NOT NULL REFERENCES librarySong(key) ON DELETE CASCADE,
                PRIMARY KEY (artistID, songKey)
            ) WITHOUT ROWID;
            CREATE INDEX librarySongExtraArtistBySong ON librarySongExtraArtist(songKey);

            CREATE TABLE libraryArtist (
                key INTEGER PRIMARY KEY,
                id TEXT NOT NULL UNIQUE,
                name TEXT NOT NULL,
                catalogID TEXT,
                artworkURL TEXT,
                artworkWidth INTEGER,
                artworkHeight INTEGER,
                artworkBackground TEXT,
                nameSort TEXT NOT NULL
            );
            CREATE INDEX libraryArtistByName ON libraryArtist(nameSort);

            -- `parentID` y `position`: sitio en la barra lateral. Sin carpeta, `parentID` es NULL.
            CREATE TABLE libraryPlaylistFolder (
                id TEXT NOT NULL PRIMARY KEY,
                name TEXT NOT NULL,
                parentID TEXT,
                position INTEGER NOT NULL
            ) WITHOUT ROWID;

            -- La carátula va aquí y no en `libraryArtwork` porque su dirección cambia en cada petición.
            CREATE TABLE libraryPlaylist (
                key INTEGER PRIMARY KEY,
                id TEXT NOT NULL UNIQUE,
                name TEXT NOT NULL,
                description TEXT,
                -- Quién la firma. Solo está en el catálogo: llega con las pistas.
                curator TEXT,
                canEdit INTEGER NOT NULL,
                dateAdded INTEGER,
                lastModified TEXT,
                catalogID TEXT,
                playID TEXT,
                playKind TEXT,
                playIsLibrary INTEGER,
                artworkURL TEXT,
                artworkWidth INTEGER,
                artworkHeight INTEGER,
                artworkBackground TEXT,
                parentID TEXT,
                position INTEGER NOT NULL DEFAULT \(Int32.max),
                nameSort TEXT NOT NULL,
                -- Filas guardadas en `libraryPlaylistTrack`. NULL: aún no se han pedido.
                trackCount INTEGER,
                -- Total que dijo el servidor y `lastModified` que había cuando se pidieron.
                serverTrackCount INTEGER,
                tracksRevision TEXT
            );

            CREATE TABLE libraryPlaylistTrack (
                playlistKey INTEGER NOT NULL REFERENCES libraryPlaylist(key) ON DELETE CASCADE,
                position INTEGER NOT NULL,
                songKey INTEGER NOT NULL REFERENCES librarySong(key),
                PRIMARY KEY (playlistKey, position)
            ) WITHOUT ROWID;
            CREATE INDEX libraryPlaylistTrackBySong ON libraryPlaylistTrack(songKey);

            -- Por dónde va la sincronización de cada lista. Se escribe en la misma transacción que los datos.
            CREATE TABLE librarySync (
                kind TEXT NOT NULL PRIMARY KEY,
                total INTEGER,
                newestID TEXT,
                -- Diferencia aceptada entre lo que dice el servidor y lo que hay guardado.
                discrepancy INTEGER NOT NULL DEFAULT 0,
                isComplete INTEGER NOT NULL DEFAULT 0,
                needsRelist INTEGER NOT NULL DEFAULT 0,
                checkedAt REAL
            ) WITHOUT ROWID;
            CREATE TABLE librarySyncPage (
                kind TEXT NOT NULL,
                offset INTEGER NOT NULL,
                PRIMARY KEY (kind, offset)
            ) WITHOUT ROWID;

            -- Una sola fila. `epoch` cambia al vaciar la biblioteca: descarta las escrituras de una
            -- sincronización que empezó con la cuenta anterior.
            CREATE TABLE libraryInfo (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                accountID TEXT,
                epoch INTEGER NOT NULL
            );
            INSERT INTO libraryInfo (id, accountID, epoch) VALUES (1, NULL, 0);
            """)

        // Búsqueda. El texto ya llega sin acentos (`TextKey.searchable`), con las mismas reglas que
        // la consulta. Son tablas sin contenido: guardan el índice, no otra copia del texto.
        //
        // Sin `prefix='1 2 3'`: con 6.000 canciones buscar tarda lo mismo (0,3–0,7 ms) y el fichero
        // pasaría de 3,6 a 4,5 MB.
        for (table, columns) in searchTables {
            try db.execute(sql: """
                CREATE VIRTUAL TABLE \(table)Search USING fts5(
                    \(columns), content='', contentless_delete=1, tokenize='unicode61 remove_diacritics 0'
                );
                CREATE TRIGGER \(table)SearchDelete AFTER DELETE ON \(table) BEGIN
                    DELETE FROM \(table)Search WHERE rowid = old.key;
                END;
                """)
        }
    }

    private static let searchTables = [
        ("librarySong", "title, artist, album"), ("libraryAlbum", "title, artist"),
        ("libraryArtist", "title"), ("libraryPlaylist", "title"),
    ]

    /// Rehace la entrada del índice de búsqueda de las filas de `table` que cumplan `condition`. Los
    /// borrados ya los atiende un disparador.
    static func index(_ table: String, where condition: String, _ arguments: StatementArguments = [], in db: Database) throws {
        let columns: [String]
        switch table {
        case "librarySong": columns = ["title", "artist", "album"]
        case "libraryAlbum": columns = ["title", "artist"]
        case "libraryArtist", "libraryPlaylist": columns = ["name"]
        default: return
        }
        let indexed = columns == ["name"] ? ["title"] : columns
        let insert = try db.cachedStatement(sql: """
            INSERT OR REPLACE INTO \(table)Search (rowid, \(indexed.joined(separator: ", "))) VALUES (?\(String(repeating: ", ?", count: indexed.count)))
            """)
        for row in try Row.fetchAll(db, sql: "SELECT key, \(columns.joined(separator: ", ")) FROM \(table) WHERE \(condition)", arguments: arguments) {
            let texts = columns.indices.map { TextKey.searchable((row[$0 + 1] as String?) ?? "") }
            try insert.execute(arguments: StatementArguments([row[0] as Int64]) + StatementArguments(texts))
        }
    }

    /// Vuelve a indexar toda la biblioteca. Hace falta cuando cambia `TextKey.searchable`.
    static func rebuildSearch(_ db: Database) throws {
        try emptySearch(db)
        for (table, _) in searchTables { try index(table, where: "1", in: db) }
    }

    static func emptySearch(_ db: Database) throws {
        for (table, _) in searchTables { try db.execute(sql: "INSERT INTO \(table)Search (\(table)Search) VALUES ('delete-all')") }
    }
}
