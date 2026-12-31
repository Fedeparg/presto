import Foundation
import GRDB

/// Cambio que el usuario ha pedido y que se ve en local antes de que Apple lo confirme.
///
/// Cada uno dice cómo tiene que quedar algo, no qué hacerle: aplicarlo sobre una biblioteca que ya
/// lo refleja (porque la sincronización lo ha traído) no cambia nada.
public enum LibraryLocalChange: Sendable, Hashable {
    case addSong(LibrarySongRecord)
    /// El álbum y las canciones suyas que se conozcan.
    case addAlbum(LibraryAlbumRecord, songs: [LibrarySongRecord])
    /// Añadir una del catálogo o crear una propia. Sale vacía y con las pistas leídas si `isNew`.
    case addPlaylist(LibraryPlaylistRecord, isNew: Bool)
    case removeSong(LibraryItemKey)
    /// Quita el álbum y sus canciones, como hace Apple.
    case removeAlbum(LibraryItemKey)
    case removePlaylist(LibraryItemKey)
    /// Marcar como favorita una canción quita el «Sugerir menos», y al revés: son la misma valoración.
    case setFavorite(LibraryFavoriteKind, LibraryItemKey, Bool)
    /// «Sugerir menos» una canción, o dejar de hacerlo.
    case suggestLess(LibraryItemKey, Bool)
    case renamePlaylist(id: String, name: String)
    /// Al final de la playlist, hasta que cada canción esté al menos las veces que dice `copies`.
    case addTracks(playlist: String, [LibraryPlaylistAddition])
    /// Todas las apariciones de una canción.
    case removeTrack(playlist: String, LibraryItemKey)
    /// Las pistas, en el orden de estas claves (`trackIdentity`). Las que haya de más van detrás, como estaban.
    case orderTracks(playlist: String, [String])

    // Carpetas de playlists. Sin carpeta es `nil`: suelta en la barra lateral.
    case addFolder(id: String, name: String, parent: String?)
    case renameFolder(id: String, name: String)
    /// Solo si está vacía: con algo dentro no hace nada.
    case removeFolder(id: String)
    /// Al final de su nueva carpeta, si no estaba ya en ella.
    case movePlaylist(id: String, folder: String?)
    /// Lo mismo, con lo que lleva dentro. Una carpeta no puede ir dentro de sí misma: entonces no hace nada.
    case moveFolder(id: String, folder: String?)

    // Fijados. No están en la base: se ponen encima de la lista de Apple (`LibraryPins.swift`).
    case pin(LibraryPinRecord)
    case unpin(id: String)
    /// Detrás de otro fijado, o el primero si es `nil`.
    case movePin(id: String, after: String?)
}

/// Algo de la biblioteca, por cualquiera de sus dos identificadores.
public struct LibraryItemKey: Sendable, Hashable {
    public var id: String
    public var catalogID: String?

    public init(id: String, catalogID: String? = nil) {
        self.id = id
        self.catalogID = catalogID
    }
}

extension LibraryItemKey {
    /// Lo que dice qué canción es en una playlist. El de catálogo si se sabe: el otro cambia cuando la
    /// sincronización trae el de Apple.
    public static func trackIdentity(id: String, catalogID: String?) -> String { catalogID ?? id }
}

public struct LibraryPlaylistAddition: Sendable, Hashable {
    public var song: LibrarySongRecord
    public var copies: Int

    public init(song: LibrarySongRecord, copies: Int) {
        self.song = song
        self.copies = copies
    }
}

public enum LibraryFavoriteKind: String, Sendable, Hashable {
    case song, album, playlist, artist

    /// Con qué nombre se guardan, en la misma tabla, las canciones con «Sugerir menos».
    static let suggestedLess = "song.less"
}

// MARK: - Aplicar y deshacer

/// Cómo estaba algo antes de tocarlo.
enum UndoStep: Sendable {
    case row(RowImage)
    /// Las canciones de una playlist desde una posición hasta el final. Va entero y no fila a fila
    /// porque borrar una playlist de 2.800 pistas no cabría en un fotograma.
    case tracks(playlist: Int64, from: Int, songs: [Int64])
}

/// Fila tal como estaba antes de tocarla. `values == nil`: no existía.
struct RowImage: Sendable {
    let table: String
    let primaryKey: [(column: String, value: DatabaseValue)]
    let values: [(column: String, value: DatabaseValue)]?
}

/// Aplica un cambio apuntando cómo estaba cada fila que toca.
struct LocalChangeRecorder {
    let db: Database
    /// En el orden en que se tocaron las filas: se deshace al revés.
    private(set) var steps: [UndoStep] = []

    init(_ db: Database) { self.db = db }

    static func apply(_ change: LibraryLocalChange, to db: Database) throws -> [UndoStep] {
        var recorder = LocalChangeRecorder(db)
        try recorder.apply(change)
        return recorder.steps
    }

    static func undo(_ steps: [UndoStep], in db: Database) throws {
        for step in steps.reversed() {
            let image: RowImage
            switch step {
            case .row(let saved):
                image = saved
            case .tracks(let playlist, let from, let songs):
                try db.execute(sql: "DELETE FROM libraryPlaylistTrack WHERE playlistKey = ? AND position >= ?", arguments: [playlist, from])
                let insert = try db.cachedStatement(sql: "INSERT INTO libraryPlaylistTrack (playlistKey, position, songKey) VALUES (?, ?, ?)")
                for (index, song) in songs.enumerated() { try insert.execute(arguments: [playlist, from + index, song]) }
                continue
            }
            let condition = image.primaryKey.map { "\($0.column) = ?" }.joined(separator: " AND ")
            let key = StatementArguments(image.primaryKey.map(\.value))
            guard let values = image.values else {
                try db.execute(sql: "DELETE FROM \(image.table) WHERE \(condition)", arguments: key)
                continue
            }
            if try Row.fetchOne(db, sql: "SELECT 1 FROM \(image.table) WHERE \(condition)", arguments: key) != nil {
                let assignments = values.map { "\($0.column) = ?" }.joined(separator: ", ")
                try db.execute(sql: "UPDATE \(image.table) SET \(assignments) WHERE \(condition)", arguments: StatementArguments(values.map(\.value)) + key)
            } else {
                try db.execute(sql: """
                    INSERT INTO \(image.table) (\(values.map(\.column).joined(separator: ", ")))
                    VALUES (\(values.map { _ in "?" }.joined(separator: ", ")))
                    """, arguments: StatementArguments(values.map(\.value)))
            }
            try LibrarySchema.index(image.table, where: condition, key, in: db)
        }
    }

    // MARK: Escrituras apuntadas

    private mutating func remember(_ table: String, _ primaryKey: [(String, DatabaseValue)]) throws {
        let condition = primaryKey.map { "\($0.0) = ?" }.joined(separator: " AND ")
        let row = try Row.fetchOne(db.cachedStatement(sql: "SELECT * FROM \(table) WHERE \(condition)"), arguments: StatementArguments(primaryKey.map(\.1)))
        steps.append(.row(RowImage(
            table: table, primaryKey: primaryKey.map { (column: $0.0, value: $0.1) },
            values: row.map { row in row.columnNames.map { (column: $0, value: row[$0] as DatabaseValue) } }
        )))
    }

    /// Apunta las canciones de una playlist desde una posición, antes de cambiarlas.
    private mutating func rememberTracks(of playlist: Int64, from: Int) throws {
        let songs = try Int64.fetchAll(
            db.cachedStatement(sql: "SELECT songKey FROM libraryPlaylistTrack WHERE playlistKey = ? AND position >= ? ORDER BY position"),
            arguments: [playlist, from]
        )
        steps.append(.tracks(playlist: playlist, from: from, songs: songs))
    }

    private mutating func update(_ table: String, key: Int64, set values: KeyValuePairs<String, (any DatabaseValueConvertible)?>) throws {
        try remember(table, [("key", key.databaseValue)])
        try db.execute(
            sql: "UPDATE \(table) SET \(values.map { "\($0.key) = ?" }.joined(separator: ", ")) WHERE key = ?",
            arguments: StatementArguments(values.map(\.value)) + [key]
        )
        try LibrarySchema.index(table, where: "key = ?", [key], in: db)
    }

    /// Inserta una fila con clave propia y la devuelve.
    @discardableResult
    private mutating func insert(_ table: String, _ values: KeyValuePairs<String, (any DatabaseValueConvertible)?>) throws -> Int64 {
        let key = try Int64.fetchOne(db, sql: "SELECT IFNULL(MAX(key), 0) + 1 FROM \(table)")!
        try remember(table, [("key", key.databaseValue)])
        try db.execute(
            sql: "INSERT INTO \(table) (key, \(values.map(\.key).joined(separator: ", "))) VALUES (?\(String(repeating: ", ?", count: values.count)))",
            arguments: StatementArguments([key]) + StatementArguments(values.map(\.value))
        )
        try LibrarySchema.index(table, where: "key = ?", [key], in: db)
        return key
    }

    private mutating func delete(_ table: String, _ primaryKey: [(String, DatabaseValue)]) throws {
        try remember(table, primaryKey)
        try db.execute(sql: "DELETE FROM \(table) WHERE \(primaryKey.map { "\($0.0) = ?" }.joined(separator: " AND "))", arguments: StatementArguments(primaryKey.map(\.1)))
    }

    // MARK: Cambios

    private mutating func apply(_ change: LibraryLocalChange) throws {
        switch change {
        case .addSong(let song):
            try addSong(song)
        case .addAlbum(let album, let songs):
            let id = try addAlbum(album)
            try awaitSongs(ofAlbum: id, since: album.dateAdded ?? Date())
            for var song in songs {
                song.albumID = id
                try addSong(song)
            }
        case .addPlaylist(let playlist, let isNew):
            try addPlaylist(playlist, isNew: isNew)
        case .removeSong(let item):
            for key in try keys("librarySong", item, "AND isInLibrary = 1") { try removeSong(key: key) }
        case .removeAlbum(let item):
            for key in try keys("libraryAlbum", item) {
                let id = try String.fetchOne(db, sql: "SELECT id FROM libraryAlbum WHERE key = ?", arguments: [key])!
                for song in try Int64.fetchAll(db, sql: "SELECT key FROM librarySong WHERE isInLibrary = 1 AND albumID = ?", arguments: [id]) {
                    try removeSong(key: song)
                }
                try delete("libraryAwaitedAlbum", [("id", id.databaseValue)])
                try delete("libraryAlbum", [("key", key.databaseValue)])
            }
        case .removePlaylist(let item):
            for key in try keys("libraryPlaylist", item) {
                try rememberTracks(of: key, from: 0)
                try db.execute(sql: "DELETE FROM libraryPlaylistTrack WHERE playlistKey = ?", arguments: [key])
                try delete("libraryPlaylist", [("key", key.databaseValue)])
            }
        case .setFavorite(let kind, let item, let isFavorite):
            try mark(kind.rawValue, item, isFavorite)
            if kind == .song, isFavorite { try mark(LibraryFavoriteKind.suggestedLess, item, false) }
        case .suggestLess(let item, let isLess):
            try mark(LibraryFavoriteKind.suggestedLess, item, isLess)
            if isLess { try mark(LibraryFavoriteKind.song.rawValue, item, false) }
        case .renamePlaylist(let id, let name):
            for key in try keys("libraryPlaylist", LibraryItemKey(id: id)) {
                try update("libraryPlaylist", key: key, set: ["name": name, "nameSort": TextKey.sort(name)])
            }
        case .addTracks(let playlist, let additions):
            try addTracks(to: playlist, additions)
        case .removeTrack(let playlist, let item):
            try removeTrack(from: playlist, item)
        case .orderTracks(let playlist, let order):
            try orderTracks(of: playlist, order)
        case .addFolder(let id, let name, let parent):
            guard try Self.folder(id, in: db) == nil else { return }
            try remember("libraryPlaylistFolder", [("id", id.databaseValue)])
            try db.execute(
                sql: "INSERT INTO libraryPlaylistFolder (id, name, parentID, position) VALUES (?, ?, ?, ?)", arguments: [id, name, parent, try lastPosition(in: parent)]
            )
        case .renameFolder(let id, let name):
            try updateFolder(id, set: "name = ?", [name])
        case .removeFolder(let id):
            guard try Self.isEmpty(folder: id, in: db) else { return }
            try delete("libraryPlaylistFolder", [("id", id.databaseValue)])
        case .movePlaylist(let id, let folder):
            guard let row = try Row.fetchOne(db, sql: "SELECT key, parentID FROM libraryPlaylist WHERE id = ?", arguments: [id]), row[1] as String? != folder else { return }
            try update("libraryPlaylist", key: row[0], set: ["parentID": folder, "position": try lastPosition(in: folder)])
        case .moveFolder(let id, let folder):
            guard let row = try Self.folder(id, in: db), row["parentID"] as String? != folder, try !Self.isFolder(folder, inside: id, in: db) else { return }
            try updateFolder(id, set: "parentID = ?, position = ?", [folder, try lastPosition(in: folder)])
        // No tocan la base: `LibraryPins.swift`.
        case .pin, .unpin, .movePin: break
        }
    }

    // MARK: Carpetas

    private static func folder(_ id: String, in db: Database) throws -> Row? {
        try Row.fetchOne(db, sql: "SELECT * FROM libraryPlaylistFolder WHERE id = ?", arguments: [id])
    }

    static func isEmpty(folder id: String, in db: Database) throws -> Bool {
        try Row.fetchOne(db, sql: """
            SELECT 1 FROM libraryPlaylist WHERE parentID = ? UNION ALL SELECT 1 FROM libraryPlaylistFolder WHERE parentID = ? LIMIT 1
            """, arguments: [id, id]) == nil
    }

    /// Si una carpeta es esta o está dentro de ella, a cualquier profundidad.
    static func isFolder(_ folder: String?, inside container: String, in db: Database) throws -> Bool {
        var current = folder, seen: Set<String> = []
        while let id = current, seen.insert(id).inserted {
            if id == container { return true }
            current = try String.fetchOne(db, sql: "SELECT parentID FROM libraryPlaylistFolder WHERE id = ?", arguments: [id])
        }
        return false
    }

    /// El sitio detrás de todo lo que hay en una carpeta, o suelto.
    private func lastPosition(in folder: String?) throws -> Int {
        try Int.fetchOne(db, sql: """
            SELECT IFNULL(MAX(position), -1) + 1 FROM (
                SELECT position FROM libraryPlaylist WHERE parentID IS ? UNION ALL SELECT position FROM libraryPlaylistFolder WHERE parentID IS ?
            )
            """, arguments: [folder, folder])!
    }

    private mutating func updateFolder(_ id: String, set assignments: String, _ values: [(any DatabaseValueConvertible)?]) throws {
        try remember("libraryPlaylistFolder", [("id", id.databaseValue)])
        try db.execute(sql: "UPDATE libraryPlaylistFolder SET \(assignments) WHERE id = ?", arguments: StatementArguments(values) + [id])
    }

    /// Filas que son este elemento, por cualquiera de sus identificadores.
    private func keys(_ table: String, _ item: LibraryItemKey, _ extra: String = "") throws -> [Int64] {
        try Int64.fetchAll(db, sql: "SELECT key FROM \(table) WHERE (id = ? OR catalogID = ?) \(extra) ORDER BY key", arguments: [item.id, item.catalogID])
    }

    private mutating func addSong(_ song: LibrarySongRecord) throws {
        let rows = try Row.fetchAll(
            db, sql: "SELECT key, isInLibrary FROM librarySong WHERE id = ? OR catalogID = ? ORDER BY isInLibrary DESC, key",
            arguments: [song.id, song.catalogID]
        )
        if rows.first?[1] == true { return }
        let order = try Int.fetchOne(db, sql: "SELECT IFNULL(MAX(addedOrder), -1) + 1 FROM librarySong WHERE isInLibrary = 1")!
        if let key: Int64 = rows.first?[0] {
            // Estaba solo en alguna playlist.
            try update("librarySong", key: key, set: ["isInLibrary": true, "addedOrder": order, "isLocal": true])
        } else {
            try insertSong(song, isInLibrary: true, addedOrder: order)
        }
    }

    @discardableResult
    private mutating func insertSong(_ song: LibrarySongRecord, isInLibrary: Bool, addedOrder: Int?) throws -> Int64 {
        try insert("librarySong", [
            "id": song.id, "isInLibrary": isInLibrary, "title": song.title, "artist": song.artist, "album": song.album, "albumID": song.albumID,
            "artistID": song.artistIDs.first, "artworkKey": try artworkKey(song.artwork), "isExplicit": song.isExplicit,
            "discNumber": song.discNumber, "trackNumber": song.trackNumber, "duration": song.durationInMillis, "genre": song.genre,
            "releaseDate": song.releaseDate, "addedOrder": addedOrder, "catalogID": song.catalogID,
            "playID": song.playParameters?.id == song.id ? nil : song.playParameters?.id, "playKind": song.playParameters?.kind,
            "playIsLibrary": song.playParameters?.isLibrary, "titleSort": TextKey.sort(song.title), "artistSort": TextKey.sort(song.artist),
            "albumSort": TextKey.sort(song.album ?? ""), "isLocal": isInLibrary,
        ])
    }

    private mutating func removeSong(key: Int64) throws {
        if try Row.fetchOne(db, sql: "SELECT 1 FROM libraryPlaylistTrack WHERE songKey = ?", arguments: [key]) != nil {
            try update("librarySong", key: key, set: ["isInLibrary": false, "addedOrder": nil])
        } else {
            for artist in try String.fetchAll(db, sql: "SELECT artistID FROM librarySongExtraArtist WHERE songKey = ?", arguments: [key]) {
                try delete("librarySongExtraArtist", [("artistID", artist.databaseValue), ("songKey", key.databaseValue)])
            }
            try delete("librarySong", [("key", key.databaseValue)])
        }
    }

    /// Devuelve el identificador con el que ha quedado.
    private mutating func addAlbum(_ album: LibraryAlbumRecord) throws -> String {
        if let id = try String.fetchOne(db, sql: "SELECT id FROM libraryAlbum WHERE id = ? OR catalogID = ?", arguments: [album.id, album.catalogID]) { return id }
        try insert("libraryAlbum", [
            "id": album.id, "title": album.title, "artist": album.artist, "artworkKey": try artworkKey(album.artwork),
            "isExplicit": album.isExplicit, "trackCount": album.trackCount, "genre": album.genre, "releaseDate": album.releaseDate,
            "dateAdded": album.dateAdded.map { Int($0.timeIntervalSince1970) }, "catalogID": album.catalogID,
            "playID": album.playParameters?.id == album.id ? nil : album.playParameters?.id, "playKind": album.playParameters?.kind,
            "playIsLibrary": album.playParameters?.isLibrary, "titleSort": TextKey.sort(album.title),
            "artistSort": TextKey.sort(album.artist), "notes": album.notes, "isLocal": true,
        ])
        return album.id
    }

    /// El álbum se enseña aunque no tenga canciones, hasta que la sincronización diga la última palabra.
    private mutating func awaitSongs(ofAlbum id: String, since date: Date) throws {
        try remember("libraryAwaitedAlbum", [("id", id.databaseValue)])
        try db.execute(sql: "INSERT OR IGNORE INTO libraryAwaitedAlbum (id, since) VALUES (?, ?)", arguments: [id, date.timeIntervalSince1970])
    }

    private mutating func addPlaylist(_ playlist: LibraryPlaylistRecord, isNew: Bool) throws {
        guard try Row.fetchOne(db, sql: "SELECT 1 FROM libraryPlaylist WHERE id = ? OR catalogID = ?", arguments: [playlist.id, playlist.catalogID]) == nil else { return }
        try insert("libraryPlaylist", [
            "id": playlist.id, "name": playlist.name, "description": playlist.description, "curator": playlist.curator,
            "canEdit": playlist.canEdit, "dateAdded": playlist.dateAdded.map { Int($0.timeIntervalSince1970) },
            "lastModified": playlist.lastModified, "catalogID": playlist.catalogID,
            "playID": playlist.playParameters?.id == playlist.id ? nil : playlist.playParameters?.id,
            "playKind": playlist.playParameters?.kind, "playIsLibrary": playlist.playParameters?.isLibrary,
            "artworkURL": playlist.artwork?.urlTemplate, "artworkWidth": playlist.artwork?.width, "artworkHeight": playlist.artwork?.height,
            "artworkBackground": playlist.artwork?.backgroundHex, "nameSort": TextKey.sort(playlist.name),
            "trackCount": isNew ? 0 : nil, "serverTrackCount": isNew ? 0 : nil,
        ])
    }

    private mutating func mark(_ kind: String, _ item: LibraryItemKey, _ isMarked: Bool) throws {
        let id = item.catalogID ?? item.id
        let key: [(String, DatabaseValue)] = [("kind", kind.databaseValue), ("id", id.databaseValue)]
        if isMarked {
            try remember("libraryFavorite", key)
            try db.execute(sql: "INSERT OR IGNORE INTO libraryFavorite (kind, id) VALUES (?, ?)", arguments: [kind, id])
        } else {
            try delete("libraryFavorite", key)
        }
    }

    private mutating func addTracks(to id: String, _ additions: [LibraryPlaylistAddition]) throws {
        // Sin las pistas leídas no se sabe qué hay: llegarán con ellas.
        guard let row = try Row.fetchOne(db, sql: "SELECT key, trackCount FROM libraryPlaylist WHERE id = ?", arguments: [id]), row[1] as Int? != nil else { return }
        let playlist: Int64 = row[0]
        var position = try Int.fetchOne(db, sql: "SELECT IFNULL(MAX(position), -1) + 1 FROM libraryPlaylistTrack WHERE playlistKey = ?", arguments: [playlist])!
        var pending: [String: Int] = [:]
        var isChanged = false
        for addition in additions {
            let song = addition.song, identity = song.catalogID ?? song.id
            // La misma canción dos veces en la misma orden: la segunda pide una copia más.
            guard pending.updateValue(addition.copies, forKey: identity) == nil else { continue }
            let present = try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM libraryPlaylistTrack JOIN librarySong ON librarySong.key = songKey
                WHERE playlistKey = ? AND (id = ? OR catalogID = ?)
                """, arguments: [playlist, song.id, song.catalogID])!
            guard addition.copies > present else { continue }
            let key = try Int64.fetchOne(db, sql: "SELECT key FROM librarySong WHERE id = ? OR catalogID = ? ORDER BY isInLibrary DESC, key", arguments: [song.id, song.catalogID])
                ?? insertSong(song, isInLibrary: false, addedOrder: nil)
            try rememberTracks(of: playlist, from: position)
            isChanged = true
            for _ in present..<addition.copies {
                try db.execute(sql: "INSERT INTO libraryPlaylistTrack (playlistKey, position, songKey) VALUES (?, ?, ?)", arguments: [playlist, position, key])
                position += 1
            }
        }
        if isChanged { try countTracks(of: playlist) }
    }

    private mutating func removeTrack(from id: String, _ item: LibraryItemKey) throws {
        guard let playlist = try Int64.fetchOne(db, sql: "SELECT key FROM libraryPlaylist WHERE id = ?", arguments: [id]) else { return }
        let positions = try Int.fetchAll(db, sql: """
            SELECT position FROM libraryPlaylistTrack JOIN librarySong ON librarySong.key = songKey
            WHERE playlistKey = ? AND (librarySong.id = ? OR catalogID = ?) ORDER BY position
            """, arguments: [playlist, item.id, item.catalogID])
        guard let first = positions.first else { return }
        try rememberTracks(of: playlist, from: first)
        // De la última a la primera, para que las posiciones que faltan por quitar sigan valiendo.
        for position in positions.reversed() {
            try db.execute(sql: "DELETE FROM libraryPlaylistTrack WHERE playlistKey = ? AND position = ?", arguments: [playlist, position])
            // Las siguientes bajan un puesto, pasando por negativos para no chocar entre sí.
            try db.execute(sql: "UPDATE libraryPlaylistTrack SET position = -position WHERE playlistKey = ? AND position > ?", arguments: [playlist, position])
            try db.execute(sql: "UPDATE libraryPlaylistTrack SET position = -position - 1 WHERE playlistKey = ? AND position < 0", arguments: [playlist])
        }
        try countTracks(of: playlist)
    }

    private mutating func orderTracks(of id: String, _ order: [String]) throws {
        guard let playlist = try Int64.fetchOne(db, sql: "SELECT key FROM libraryPlaylist WHERE id = ?", arguments: [id]) else { return }
        let tracks = try Row.fetchAll(db, sql: """
            SELECT position, songKey, IFNULL(catalogID, librarySong.id) FROM libraryPlaylistTrack JOIN librarySong ON librarySong.key = songKey
            WHERE playlistKey = ? ORDER BY position
            """, arguments: [playlist])
        // Los puestos de cada canción, del último al primero: una repetida tiene varios.
        var places: [String: [Int]] = [:]
        for (place, identity) in order.enumerated().reversed() { places[identity, default: []].append(place) }
        let sorted = tracks.enumerated().map { (place: places[$1[2]]?.popLast() ?? order.count + $0, song: $1[1] as Int64) }.sorted { $0.place < $1.place }
        let moved = zip(tracks, sorted).filter { $0[1] != $1.song }
        guard let first = moved.first else { return }
        try rememberTracks(of: playlist, from: first.0[0])
        let statement = try db.cachedStatement(sql: "UPDATE libraryPlaylistTrack SET songKey = ? WHERE playlistKey = ? AND position = ?")
        for (track, new) in moved { try statement.execute(arguments: [new.song, playlist, track[0] as Int]) }
        try countTracks(of: playlist)
    }

    private mutating func countTracks(of playlist: Int64) throws {
        let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM libraryPlaylistTrack WHERE playlistKey = ?", arguments: [playlist])!
        try update("libraryPlaylist", key: playlist, set: ["trackCount": count])
        // Las pistas ya no son las que dio Apple: si la app se cierra antes de que confirme el cambio,
        // la siguiente sincronización las vuelve a leer. Una playlist sin crear aún no se puede pedir.
        try db.execute(sql: "UPDATE libraryPlaylist SET tracksRevision = 'local' WHERE key = ? AND id NOT LIKE 'local.%'", arguments: [playlist])
    }

    private mutating func artworkKey(_ artwork: LibraryArtwork?) throws -> Int64? {
        guard let artwork else { return nil }
        let key = LibraryTransaction.key(ofArtwork: artwork.urlTemplate)
        if try Row.fetchOne(db, sql: "SELECT 1 FROM libraryArtwork WHERE key = ?", arguments: [key]) == nil {
            try remember("libraryArtwork", [("key", key.databaseValue)])
            try db.execute(
                sql: "INSERT INTO libraryArtwork (key, url, width, height, background) VALUES (?, ?, ?, ?, ?)",
                arguments: [key, artwork.urlTemplate, artwork.width, artwork.height, artwork.backgroundHex]
            )
        }
        return key
    }
}
