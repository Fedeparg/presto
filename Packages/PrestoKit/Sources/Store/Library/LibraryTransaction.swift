import Foundation
import GRDB
import Metrics

extension LibraryStore {
    /// Escribe en la biblioteca con una transacción: o se guarda todo o no se guarda nada, aunque
    /// la app muera o la tarea se cancele a la mitad. No bloquea a los lectores.
    ///
    /// - Parameter epoch: valor de `epoch()` al empezar el trabajo. Si la biblioteca se ha vaciado
    ///   o ha cambiado de cuenta desde entonces, lanza `StoreError.libraryChangedOwner` sin escribir.
    @discardableResult
    public func write<T: Sendable>(ifEpoch epoch: Int? = nil, _ body: @escaping @Sendable (LibraryTransaction) throws -> T) async throws -> T {
        let interval = Metrics.begin("library.write")
        defer { interval.end() }
        return try await connection.writeAsync { [edits] db in
            if let epoch, try Self.info(db).epoch != epoch { throw StoreError.libraryChangedOwner }
            // Lo que se escribe va sobre lo que dijo el servidor, sin los cambios del usuario encima;
            // después se vuelven a aplicar (ver `LibraryEditJournal`).
            var journal = edits.journal.withLock { $0 }
            guard !journal.entries.isEmpty else { return try body(LibraryTransaction(db)) }
            // Lo confirmado hace tiempo se da por recogido: se queda como está y sale del diario.
            let expired = Date().addingTimeInterval(-Self.confirmedEditLifetime)
            journal.entries.removeAll { $0.confirmedAt.map { $0 < expired } ?? false }
            try Self.unapply(journal, in: db)
            let result = try body(LibraryTransaction(db))
            try Self.reapply(&journal, in: db)
            Self.keep(journal, in: edits, after: db)
            return result
        }
    }

    // MARK: - Cuenta

    /// Cuenta a la que pertenece lo guardado. `nil` si aún no se ha dicho ninguna.
    public func accountID() throws -> String? { try connection.read { try Self.info($0).accountID } }

    /// Asocia la biblioteca a una cuenta y la vacía si era de otra. Hay que llamarla antes de
    /// enseñar o sincronizar nada. Devuelve `true` si ha borrado algo.
    ///
    /// Si había datos sin cuenta asociada también los borra: no se sabe de quién son.
    /// - Parameter id: texto opaco; solo se guarda y se compara.
    @discardableResult
    public func useAccount(_ id: String) async throws -> Bool {
        guard try accountID() != id else { return false }
        return try await connection.eraseAsync { [edits] db in
            guard try Self.info(db).accountID != id else { return false }
            Self.emptyJournal(edits, after: db)
            let hadData = try Self.clear(db)
            try db.execute(sql: "UPDATE libraryInfo SET accountID = ?", arguments: [id])
            return hadData
        }
    }

    /// Vacía la biblioteca y olvida la cuenta (al cerrar la sesión, por ejemplo).
    public func removeAll() async throws {
        try await connection.eraseAsync { [edits] db in
            Self.emptyJournal(edits, after: db)
            try Self.clear(db)
            try db.execute(sql: "UPDATE libraryInfo SET accountID = NULL")
        }
    }

    /// Cambia cada vez que se vacía la biblioteca. Ver `write(ifEpoch:_:)`.
    public func epoch() throws -> Int { try connection.read { try Self.info($0).epoch } }

    static func info(_ db: Database) throws -> (accountID: String?, epoch: Int) {
        let row = try Row.fetchOne(db, sql: "SELECT accountID, epoch FROM libraryInfo")!
        return (row[0], row[1])
    }

    /// Los números siguen por donde iban: una orden de la cuenta anterior que aún esté en marcha tiene los
    /// suyos, y no puede acertar con los de la nueva.
    private static func emptyJournal(_ edits: LibraryEditState, after db: Database) {
        keep(LibraryEditJournal(lastNumber: edits.journal.withLock { $0.lastNumber }), in: edits, after: db)
    }

    /// Borra todo y devuelve si había algo.
    @discardableResult
    private static func clear(_ db: Database) throws -> Bool {
        var removed = 0
        // Primero el índice de búsqueda: borrando fila a fila, las palabras se quedan en él hasta que se compacta.
        try LibrarySchema.emptySearch(db)
        // Las pistas van antes que las canciones a las que apuntan.
        for table in ["libraryPlaylistTrack", "libraryPlaylist", "libraryPlaylistFolder", "librarySong", "libraryAlbum", "libraryAwaitedAlbum", "libraryArtist", "libraryArtwork", "librarySync", "librarySyncPage", "libraryFavorite"] {
            try db.execute(sql: "DELETE FROM \(table)")
            removed += db.changesCount
        }
        try db.execute(sql: "UPDATE libraryInfo SET epoch = epoch + 1, fullSyncAt = NULL")
        return removed > 0
    }
}

/// Escrituras dentro de una transacción de `LibraryStore.write`. No sirve fuera de ella.
public struct LibraryTransaction {
    let db: Database

    init(_ db: Database) { self.db = db }

    // MARK: - Favoritos

    /// Apunta lo que ha dicho Apple de estos elementos; de los demás no toca nada. Devuelve los que
    /// lo son. Los cambios del usuario sin confirmar van encima (ver `LibraryEditJournal`).
    ///
    /// - Parameter suggestedLess: de las canciones, las que tienen «Sugerir menos».
    @discardableResult
    public func saveFavorites(_ kind: LibraryFavoriteKind, checked: [String], favorites: Set<String>, suggestedLess: Set<String> = []) throws -> Set<String> {
        let add = try db.cachedStatement(sql: "INSERT OR IGNORE INTO libraryFavorite (kind, id) VALUES (?, ?)")
        let remove = try db.cachedStatement(sql: "DELETE FROM libraryFavorite WHERE kind = ? AND id = ?")
        for id in checked { try (favorites.contains(id) ? add : remove).execute(arguments: [kind.rawValue, id]) }
        if kind == .song {
            for id in checked { try (suggestedLess.contains(id) ? add : remove).execute(arguments: [LibraryFavoriteKind.suggestedLess, id]) }
        }
        return favorites.intersection(checked)
    }

    // MARK: - Insertar o actualizar

    /// Devuelve cuántas eran nuevas o han cambiado. Lo que ya estaba igual no se reescribe.
    @discardableResult
    public func save(_ songs: [LibrarySongRecord]) throws -> Int {
        let search = try db.cachedStatement(sql: "INSERT OR REPLACE INTO librarySongSearch (rowid, title, artist, album) VALUES (?, ?, ?, ?)")
        let removeExtraArtists = try db.cachedStatement(sql: "DELETE FROM librarySongExtraArtist WHERE songKey = ?")
        let addExtraArtist = try db.cachedStatement(sql: "INSERT OR IGNORE INTO librarySongExtraArtist (artistID, songKey) VALUES (?, ?)")
        var savedArtworks: Set<Int64> = []
        var changed = 0
        for song in songs {
            let artworkKey = try save(song.artwork, albumID: song.albumID, alreadySaved: &savedArtworks)
            let key = try Self.songs.run(db, [
                song.id, song.isInLibrary, song.title, song.artist, song.album, song.albumID, song.artistIDs.first, artworkKey,
                song.isExplicit, song.discNumber.map(Int16.init(clamping:)), song.trackNumber.map(Int16.init(clamping:)),
                song.durationInMillis.map(Int32.init(clamping:)), song.genre, song.releaseDate, song.addedOrder, song.catalogID,
                song.playParameters?.id == song.id ? nil : song.playParameters?.id, song.playParameters?.kind, song.playParameters?.isLibrary,
                TextKey.sort(song.title), TextKey.sort(song.artist), TextKey.sort(song.album ?? ""), false,
            ])
            guard let key else { continue }
            changed += 1
            try search.execute(arguments: [key, TextKey.searchable(song.title), TextKey.searchable(song.artist), TextKey.searchable(song.album ?? "")])
            if !song.artistIDs.isEmpty {
                try removeExtraArtists.execute(arguments: [key])
                for artist in song.artistIDs.dropFirst() { try addExtraArtist.execute(arguments: [artist, key]) }
            }
        }
        return changed
    }

    /// Devuelve cuántos eran nuevos o han cambiado.
    @discardableResult
    public func save(_ albums: [LibraryAlbumRecord]) throws -> Int {
        let search = try db.cachedStatement(sql: "INSERT OR REPLACE INTO libraryAlbumSearch (rowid, title, artist) VALUES (?, ?, ?)")
        var savedArtworks: Set<Int64> = []
        var changed = 0
        for album in albums {
            let artworkKey = try save(album.artwork, albumID: nil, alreadySaved: &savedArtworks)
            let key = try Self.albums.run(db, [
                album.id, album.title, album.artist, artworkKey, album.isExplicit, album.trackCount, album.genre, album.releaseDate,
                Self.seconds(album.dateAdded), album.catalogID,
                album.playParameters?.id == album.id ? nil : album.playParameters?.id, album.playParameters?.kind, album.playParameters?.isLibrary,
                TextKey.sort(album.title), TextKey.sort(album.artist), album.notes, false,
            ])
            guard let key else { continue }
            changed += 1
            try search.execute(arguments: [key, TextKey.searchable(album.title), TextKey.searchable(album.artist)])
        }
        return changed
    }

    /// Devuelve cuántos eran nuevos o han cambiado.
    @discardableResult
    public func save(_ artists: [LibraryArtistRecord]) throws -> Int {
        let search = try db.cachedStatement(sql: "INSERT OR REPLACE INTO libraryArtistSearch (rowid, title) VALUES (?, ?)")
        var changed = 0
        for artist in artists {
            let key = try Self.artists.run(db, [
                artist.id, artist.name, artist.catalogID, artist.artwork?.urlTemplate, artist.artwork?.width, artist.artwork?.height,
                artist.artwork?.backgroundHex, TextKey.sort(artist.name),
            ])
            guard let key else { continue }
            changed += 1
            try search.execute(arguments: [key, TextKey.searchable(artist.name)])
        }
        return changed
    }

    /// Guarda los datos de las playlists, no sus pistas ni su sitio en la barra lateral.
    /// Devuelve cuántas eran nuevas o han cambiado.
    /// - Parameter isWhole: vienen con todo. Si no, la falta de carátula, descripción o firma quiere decir
    ///   que no se han pedido, y se conservan las que hubiera; si sí, que ya no las tiene.
    @discardableResult
    public func save(_ playlists: [LibraryPlaylistRecord], isWhole: Bool = false) throws -> Int {
        let search = try db.cachedStatement(sql: "INSERT OR REPLACE INTO libraryPlaylistSearch (rowid, title) VALUES (?, ?)")
        var changed = 0
        for playlist in playlists {
            let key = try (isWhole ? Self.wholePlaylists : Self.playlists).run(db, [
                playlist.id, playlist.name, playlist.description, playlist.canEdit, Self.seconds(playlist.dateAdded), playlist.lastModified, playlist.catalogID,
                playlist.playParameters?.id == playlist.id ? nil : playlist.playParameters?.id, playlist.playParameters?.kind, playlist.playParameters?.isLibrary,
                playlist.artwork?.urlTemplate, playlist.artwork?.width, playlist.artwork?.height, playlist.artwork?.backgroundHex,
                TextKey.sort(playlist.name), playlist.curator,
            ])
            guard let key else { continue }
            changed += 1
            try search.execute(arguments: [key, TextKey.searchable(playlist.name)])
        }
        return changed
    }

    /// Coloca playlists y carpetas en la barra lateral y borra las carpetas que ya no salen. Una
    /// playlist que falte aquí pasa al final de la raíz. Devuelve si algo ha cambiado.
    @discardableResult
    public func arrangePlaylists(_ tree: [LibraryPlaylistPlacement]) throws -> Bool {
        func playlistPlaces() throws -> [Row] { try Row.fetchAll(db, sql: "SELECT id, parentID, position FROM libraryPlaylist ORDER BY id") }
        func folders() throws -> [Row] { try Row.fetchAll(db, sql: "SELECT id, name, parentID, position FROM libraryPlaylistFolder ORDER BY id") }
        let before = (try playlistPlaces(), try folders())

        try db.execute(sql: "UPDATE libraryPlaylist SET parentID = NULL, position = \(Int32.max)")
        try db.execute(sql: "DELETE FROM libraryPlaylistFolder")
        func place(_ nodes: [LibraryPlaylistPlacement], in parent: String?) throws {
            for (position, node) in nodes.enumerated() {
                switch node {
                case .playlist(let id):
                    try db.execute(sql: "UPDATE libraryPlaylist SET parentID = ?, position = ? WHERE id = ?", arguments: [parent, position, id])
                case .folder(let id, let name, let children):
                    try db.execute(sql: "INSERT OR REPLACE INTO libraryPlaylistFolder (id, name, parentID, position) VALUES (?, ?, ?, ?)", arguments: [id, name, parent, position])
                    try place(children, in: id)
                }
            }
        }
        try place(tree, in: nil)
        return try before != (playlistPlaces(), folders())
    }

    /// Sustituye todas las pistas de una playlist. Las canciones que no estén en la biblioteca se
    /// guardan como «solo en playlists», y las que se quedan sin ninguna se borran. Las que sí están
    /// en la biblioteca no se tocan: manda lo que diga la lista de canciones, que trae más datos.
    ///
    /// Devuelve si han cambiado, o `false` si la playlist no existe.
    /// - Parameter serverTotal: total que da el servidor, si no coincide con las que se guardan.
    @discardableResult
    public func replaceTracks(ofPlaylist id: String, with songs: [LibrarySongRecord], serverTotal: Int? = nil, revision: String? = nil) throws -> Bool {
        guard let key = try Int64.fetchOne(db, sql: "SELECT key FROM libraryPlaylist WHERE id = ?", arguments: [id]) else { return false }
        // Cada canción se guarda una vez aunque se repita.
        var skipped = try known(.songs, among: songs.lazy.map(\.id))
        let changedSongs = try save(songs.filter { skipped.insert($0.id).inserted }.map {
            var song = $0
            song.isInLibrary = false
            return song
        })

        let old = try Int64.fetchAll(db, sql: "SELECT songKey FROM libraryPlaylistTrack WHERE playlistKey = ? ORDER BY position", arguments: [key])
        let find = try db.cachedStatement(sql: "SELECT key FROM librarySong WHERE id = ?")
        let new = try songs.map { try Int64.fetchOne(find, arguments: [$0.id])! }
        if old != new {
            try db.execute(sql: "DELETE FROM libraryPlaylistTrack WHERE playlistKey = ?", arguments: [key])
            let insert = try db.cachedStatement(sql: "INSERT INTO libraryPlaylistTrack (playlistKey, position, songKey) VALUES (?, ?, ?)")
            for (position, song) in new.enumerated() { try insert.execute(arguments: [key, position, song]) }
        }
        try db.execute(
            sql: "UPDATE libraryPlaylist SET trackCount = ?, serverTrackCount = ?, tracksRevision = ? WHERE key = ?",
            arguments: [new.count, serverTotal ?? new.count, revision, key]
        )
        if !Set(old).subtracting(new).isEmpty { try removeUnused() }
        return old != new || changedSongs > 0
    }

    /// Apunta que se han pedido las pistas de una playlist y Apple no las ha sabido dar. No cambia nada de lo
    /// que se ve, y si ya había pistas guardadas no toca nada.
    package func noteUnreadableTracks(ofPlaylist id: String) throws {
        try db.execute(sql: "UPDATE libraryPlaylist SET tracksRevision = COALESCE(lastModified, '') WHERE id = ? AND trackCount IS NULL", arguments: [id])
    }

    // MARK: - Borrar

    /// Borra de la biblioteca todo lo de un tipo que no esté en `ids`. Una canción que siga en
    /// alguna playlist no se borra: deja de salir en las listas. Devuelve cuántos ha quitado.
    @discardableResult
    public func removeAll(_ kind: LibraryKind, except ids: some Sequence<String>) throws -> Int {
        let kept = Set(ids)
        let filter = kind == .songs ? " WHERE isInLibrary = 1" : ""
        return try remove(kind, ids: String.fetchAll(db, sql: "SELECT id FROM \(kind.table)\(filter)").filter { !kept.contains($0) })
    }

    /// Borra de la biblioteca los elementos indicados. Devuelve cuántos había.
    @discardableResult
    public func remove(_ kind: LibraryKind, ids: some Sequence<String>) throws -> Int {
        let statement = try db.cachedStatement(sql: kind == .songs
            ? "UPDATE librarySong SET isInLibrary = 0, addedOrder = NULL WHERE id = ? AND isInLibrary = 1"
            : "DELETE FROM \(kind.table) WHERE id = ?")
        var removed = 0
        for id in ids {
            try statement.execute(arguments: [id])
            removed += db.changesCount
        }
        if removed > 0 { try removeUnused() }
        return removed
    }

    /// Canciones que ya no están en la biblioteca ni en ninguna playlist, y carátulas sin uso.
    private func removeUnused() throws {
        try db.execute(sql: """
            DELETE FROM librarySong WHERE isInLibrary = 0 AND NOT EXISTS (SELECT 1 FROM libraryPlaylistTrack WHERE songKey = librarySong.key);
            DELETE FROM libraryArtwork WHERE key NOT IN (
                SELECT artworkKey FROM librarySong WHERE artworkKey IS NOT NULL
                UNION SELECT artworkKey FROM libraryAlbum WHERE artworkKey IS NOT NULL
            );
            """)
    }

    // MARK: - Consultar antes de escribir

    /// Cuáles de estos identificadores ya están en la biblioteca.
    public func known(_ kind: LibraryKind, among ids: some Sequence<String>) throws -> Set<String> {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM \(kind.table) WHERE id = ?\(kind == .songs ? " AND isInLibrary = 1" : "")")
        return try Set(ids.filter { try Bool.fetchOne(statement, arguments: [$0]) ?? false })
    }

    /// Cuáles de estos identificadores han llegado ya de Apple con todos sus datos.
    ///
    /// No vale con que estén: lo añadido desde Presto se guarda en el acto con lo que enseñaba la
    /// pantalla y toma el identificador de Apple en cuanto contesta, pero sin su álbum, sus artistas ni
    /// su ficha. Dentro de `LibraryStore.write` esas filas ni siquiera se ven mientras sigan en el
    /// diario; fuera de él (se ha cerrado la app, ha caducado) las señala `isLocal`.
    package func received(_ kind: LibraryKind, among ids: some Sequence<String>) throws -> Set<String> {
        let known = try known(kind, among: ids)
        guard kind == .songs || kind == .albums, !known.isEmpty else { return known }
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM \(kind.table) WHERE id = ? AND isLocal = 1")
        return try known.filter { try Bool.fetchOne(statement, arguments: [$0]) != true }
    }

    /// Puesto por fecha de añadido de la canción más reciente.
    public func latestAddedOrder() throws -> Int? {
        try Int.fetchOne(db, sql: "SELECT MAX(addedOrder) FROM librarySong WHERE isInLibrary = 1")
    }

    /// Pone las canciones en el orden dado, de la más reciente a la más antigua. No escribe nada si
    /// las que hay ya van en ese orden: tras quitar una, los puestos de las demás siguen valiendo.
    @discardableResult
    public func setAddedOrder(newestFirst ids: [String]) throws -> Bool {
        let rows = try Row.fetchAll(db, sql: "SELECT id, addedOrder FROM librarySong WHERE isInLibrary = 1")
        let current = Dictionary(uniqueKeysWithValues: rows.map { ($0[0] as String, $0[1] as Int?) })
        let orders = ids.compactMap { current[$0] }
        let isSorted = !orders.contains(nil) && zip(orders, orders.dropFirst()).allSatisfy { $0! > $1! }
        guard !isSorted else { return false }
        let update = try db.cachedStatement(sql: "UPDATE librarySong SET addedOrder = ? WHERE id = ?")
        for (index, id) in ids.enumerated() { try update.execute(arguments: [ids.count - 1 - index, id]) }
        return true
    }

    // MARK: - Piezas comunes

    /// Guarda una carátula y devuelve su clave. Si no trae color de fondo, como pasa siempre en
    /// las canciones de la biblioteca, toma el de su álbum.
    private func save(_ artwork: LibraryArtwork?, albumID: String?, alreadySaved: inout Set<Int64>) throws -> Int64? {
        guard let artwork else { return nil }
        let key = Self.key(ofArtwork: artwork.urlTemplate)
        guard alreadySaved.insert(key).inserted else { return key }
        try db.cachedStatement(sql: """
            INSERT INTO libraryArtwork (key, url, width, height, background) VALUES (?1, ?2, ?3, ?4, IFNULL(?5, (
                SELECT background FROM libraryAlbum JOIN libraryArtwork ON libraryArtwork.key = artworkKey WHERE libraryAlbum.id = ?6
            )))
            ON CONFLICT(key) DO UPDATE SET width = excluded.width, height = excluded.height, background = IFNULL(excluded.background, background)
            WHERE (width, height, background) IS NOT (excluded.width, excluded.height, IFNULL(excluded.background, background))
            """).execute(arguments: [key, artwork.urlTemplate, artwork.width, artwork.height, artwork.backgroundHex, albumID])
        return key
    }

    /// Resumen FNV-1a de 64 bits de la dirección. Ahorra un índice con otra copia de cada una; con
    /// 10.000 carátulas, la probabilidad de que dos coincidan es de una entre 10¹¹.
    static func key(ofArtwork url: String) -> Int64 {
        Int64(bitPattern: url.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 })
    }

    private static func seconds(_ date: Date?) -> Int? { date.map { Int($0.timeIntervalSince1970) } }

    private static let songs = Upsert("librarySong", [
        .init("id"), .init("isInLibrary", .maximum), .init("title"), .init("artist"), .init("album"), .init("albumID", .keepIfNull),
        .init("artistID", .keepIfNull), .init("artworkKey"), .init("isExplicit"), .init("discNumber"), .init("trackNumber"),
        .init("duration"), .init("genre"), .init("releaseDate"), .init("addedOrder", .keepIfNull), .init("catalogID"),
        .init("playID"), .init("playKind"), .init("playIsLibrary"), .init("titleSort"), .init("artistSort"), .init("albumSort"),
        .init("isLocal"),
    ])
    private static let albums = Upsert("libraryAlbum", [
        .init("id"), .init("title"), .init("artist"), .init("artworkKey"), .init("isExplicit"), .init("trackCount"), .init("genre"),
        .init("releaseDate"), .init("dateAdded"), .init("catalogID"), .init("playID"), .init("playKind"), .init("playIsLibrary"),
        .init("titleSort"), .init("artistSort"), .init("notes"), .init("isLocal"),
    ])
    private static let artists = Upsert("libraryArtist", [
        .init("id"), .init("name"), .init("catalogID"), .init("artworkURL"), .init("artworkWidth"), .init("artworkHeight"),
        .init("artworkBackground"), .init("nameSort"),
    ])
    private static let playlists = playlists(whenMissing: .keepIfNull)
    private static let wholePlaylists = playlists(whenMissing: .replace)

    private static func playlists(whenMissing merge: Upsert.Column.Merge) -> Upsert {
        Upsert("libraryPlaylist", [
            .init("id"), .init("name"), .init("description", merge), .init("canEdit"), .init("dateAdded"), .init("lastModified"),
            .init("catalogID"), .init("playID"), .init("playKind"), .init("playIsLibrary"), .init("artworkURL", merge),
            .init("artworkWidth", merge), .init("artworkHeight", merge), .init("artworkBackground", merge), .init("nameSort"), .init("curator", merge),
        ])
    }
}

/// Inserción que actualiza la fila si ya existe y no toca nada si todo coincide.
private struct Upsert {
    struct Column {
        enum Merge { case replace, keepIfNull, maximum }
        let name: String
        let merge: Merge

        init(_ name: String, _ merge: Merge = .replace) {
            self.name = name
            self.merge = merge
        }

        func value(in table: String) -> String {
            switch merge {
            case .replace: "excluded.\(name)"
            case .keepIfNull: "IFNULL(excluded.\(name), \(table).\(name))"
            case .maximum: "MAX(excluded.\(name), \(table).\(name))"
            }
        }
    }

    private let sql: String

    /// La primera columna es el identificador.
    init(_ table: String, _ columns: [Column]) {
        let updated = columns.dropFirst()
        sql = """
            INSERT INTO \(table) (\(columns.map(\.name).joined(separator: ", ")))
            VALUES (\(columns.map { _ in "?" }.joined(separator: ", ")))
            ON CONFLICT(\(columns[0].name)) DO UPDATE SET \(updated.map { "\($0.name) = \($0.value(in: table))" }.joined(separator: ", "))
            WHERE (\(updated.map { "\(table).\($0.name)" }.joined(separator: ", "))) IS NOT (\(updated.map { $0.value(in: table) }.joined(separator: ", ")))
            RETURNING key
            """
    }

    /// Clave de la fila, o `nil` si ya estaba igual.
    func run(_ db: Database, _ arguments: StatementArguments) throws -> Int64? {
        try Int64.fetchOne(db.cachedStatement(sql: sql), arguments: arguments)
    }
}
