import Foundation
import GRDB

// Lo que hay que saber para ofrecer y enviar las órdenes de edición. Todo va por índice.

/// Lo que la biblioteca sabe de un elemento.
public struct LibraryMembership: Sendable, Hashable {
    public var id: String
    public var catalogID: String?
}

/// Lo que la biblioteca sabe de una canción de una lista.
public struct LibrarySavedSong: Sendable, Hashable {
    /// Con qué identificador está en la biblioteca. `nil` si no está.
    public var memberID: String?
    public var catalogID: String?
    public var isVideo: Bool
}

/// Dónde está una playlist o una carpeta en la barra lateral.
public struct LibrarySidebarPlace: Sendable, Hashable {
    public var id: String
    public var name: String
    public var isFolder: Bool
    /// La carpeta en la que está. `nil` si está suelta.
    public var folder: String?
}

extension LibraryStore {
    /// `nil` si no hay ninguna playlist ni carpeta que se llame así.
    public func sidebarPlace(id: String) throws -> LibrarySidebarPlace? {
        let id = edits.canonical(id)
        return try connection.read { db in
            try Row.fetchOne(db, sql: """
                SELECT id, name, 0, parentID FROM libraryPlaylist WHERE id = ? UNION ALL SELECT id, name, 1, parentID FROM libraryPlaylistFolder WHERE id = ?
                """, arguments: [id, id]).map { LibrarySidebarPlace(id: $0[0], name: $0[1], isFolder: $0[2], folder: $0[3]) }
        }
    }

    public func isFolderEmpty(id: String) throws -> Bool {
        try connection.read { [edits] in try LocalChangeRecorder.isEmpty(folder: edits.canonical(id), in: $0) }
    }

    /// Si una carpeta es esta o está dentro de ella, a cualquier profundidad.
    public func isFolder(_ folder: String, inside container: String) throws -> Bool {
        try connection.read { [edits] in try LocalChangeRecorder.isFolder(edits.canonical(folder), inside: edits.canonical(container), in: $0) }
    }

    /// La canción, si está en la biblioteca, por su identificador de biblioteca o de catálogo.
    public func membership(ofSong item: LibraryItemKey) throws -> LibraryMembership? {
        try membership("librarySong", item, "AND isInLibrary = 1")
    }

    /// Un álbum sin canciones en la biblioteca no cuenta: se puede añadir.
    public func membership(ofAlbum item: LibraryItemKey) throws -> LibraryMembership? {
        try membership("libraryAlbum", item, "AND \(Self.hasSongs)")
    }

    public func membership(ofPlaylist item: LibraryItemKey) throws -> LibraryMembership? {
        try membership("libraryPlaylist", item)
    }

    private func membership(_ table: String, _ item: LibraryItemKey, _ extra: String = "") throws -> LibraryMembership? {
        try connection.read { db in
            let catalog = item.catalogID == nil ? "" : "OR catalogID = ?"
            return try Row.fetchOne(
                db.cachedStatement(sql: "SELECT id, catalogID FROM \(table) WHERE (id = ? \(catalog)) \(extra)"),
                arguments: StatementArguments([item.id] + (item.catalogID.map { [$0] } ?? []))
            ).map { LibraryMembership(id: $0[0], catalogID: $0[1]) }
        }
    }

    /// Lo guardado de cada una de estas canciones, en su orden. Es lo mismo que `membership(ofSong:)` y
    /// `catalogID(ofSong:)`, en una sola lectura.
    public func savedSongs(_ items: [LibraryItemKey]) throws -> [LibrarySavedSong] {
        try connection.read { db in
            let columns = "SELECT id, catalogID, isInLibrary, playKind IS 'musicVideo' FROM librarySong"
            let byID = try db.cachedStatement(sql: "\(columns) WHERE id = ?")
            let byCatalogID = try db.cachedStatement(sql: "\(columns) WHERE catalogID = ? AND isInLibrary = 1")
            return try items.map { item in
                let saved = try Row.fetchOne(byID, arguments: [item.id])
                var song = LibrarySavedSong(memberID: nil, catalogID: item.catalogID ?? saved?[1], isVideo: saved?[3] ?? false)
                if let saved, saved[2] {
                    song.memberID = saved[0]
                } else if let catalogID = song.catalogID {
                    song.memberID = try Row.fetchOne(byCatalogID, arguments: [catalogID])?[0]
                }
                return song
            }
        }
    }

    /// Los identificadores de todas las canciones de la biblioteca, sin las que solo están en playlists.
    public func librarySongIDs() throws -> Set<String> {
        try connection.read { try String.fetchSet($0, sql: "SELECT id FROM librarySong WHERE isInLibrary = 1") }
    }

    /// El número de catálogo de una canción, esté en la biblioteca o solo en playlists.
    public func catalogID(ofSong id: String) throws -> String? {
        try connection.read { try String.fetchOne($0, sql: "SELECT catalogID FROM librarySong WHERE id = ?", arguments: [id]) }
    }

    /// Los números de catálogo de varias canciones de la biblioteca. Faltan las que no lo tienen.
    public func catalogIDs(ofSongs ids: Set<String>) throws -> [String: String] {
        guard !ids.isEmpty else { return [:] }
        return try connection.read { db in
            let statement = try db.cachedStatement(sql: "SELECT catalogID FROM librarySong WHERE id = ?")
            return try ids.reduce(into: [:]) { $0[$1] = try String.fetchOne(statement, arguments: [$1]) }
        }
    }

    /// Identificadores de todos los favoritos conocidos de una clase: el de catálogo si lo tienen.
    public func favorites(_ kind: LibraryFavoriteKind) throws -> Set<String> {
        try marked(kind.rawValue)
    }

    /// Las canciones con «Sugerir menos» que se conocen, por su número de catálogo.
    public func suggestedLess() throws -> Set<String> { try marked(LibraryFavoriteKind.suggestedLess) }

    private func marked(_ kind: String) throws -> Set<String> {
        try connection.read { try String.fetchSet($0, sql: "SELECT id FROM libraryFavorite WHERE kind = ?", arguments: [kind]) }
    }

    /// Las canciones favoritas, con su identificador de catálogo y con el de la biblioteca.
    public func favoriteSongIDs() throws -> Set<String> { try markedSongIDs(LibraryFavoriteKind.song.rawValue) }

    /// Lo mismo con las que tienen «Sugerir menos».
    public func suggestedLessSongIDs() throws -> Set<String> { try markedSongIDs(LibraryFavoriteKind.suggestedLess) }

    private func markedSongIDs(_ kind: String) throws -> Set<String> {
        try connection.read { db in
            try String.fetchSet(db, sql: """
                SELECT id FROM libraryFavorite WHERE kind = :kind
                UNION ALL SELECT librarySong.id FROM libraryFavorite JOIN librarySong ON catalogID = libraryFavorite.id WHERE kind = :kind
                """, arguments: ["kind": kind])
        }
    }

    public func isFavorite(_ kind: LibraryFavoriteKind, _ item: LibraryItemKey) throws -> Bool { try isMarked(kind.rawValue, item) }

    public func isSuggestedLess(_ song: LibraryItemKey) throws -> Bool { try isMarked(LibraryFavoriteKind.suggestedLess, song) }

    private func isMarked(_ kind: String, _ item: LibraryItemKey) throws -> Bool {
        try connection.read { db in
            try Row.fetchOne(
                db.cachedStatement(sql: "SELECT 1 FROM libraryFavorite WHERE kind = ? AND id = ?"),
                arguments: [kind, item.catalogID ?? item.id]
            ) != nil
        }
    }

    /// Playlists a las que se pueden añadir canciones, por nombre.
    public func editablePlaylists() throws -> [LibraryPlaylist] {
        try connection.read { try Self.playlists($0, "WHERE canEdit = 1 ORDER BY nameSort, key", []).map(\.playlist) }
    }

    /// Las playlists en las que está una canción, por nombre. Solo las que ya tienen sus canciones descargadas.
    public func playlists(containing song: LibraryItemKey) throws -> [LibraryPlaylist] {
        try connection.read { db in
            try Self.playlists(db, """
                WHERE key IN (
                    SELECT playlistKey FROM libraryPlaylistTrack WHERE songKey IN (SELECT librarySong.key FROM librarySong WHERE librarySong.id = ?1 OR librarySong.catalogID = ?2)
                ) ORDER BY nameSort, key
                """, [song.id, song.catalogID]).map(\.playlist)
        }
    }

    /// Cuántas veces está una canción en una playlist.
    public func copies(of song: LibraryItemKey, inPlaylist id: String) throws -> Int {
        try connection.read { db in
            try Int.fetchOne(db, sql: """
                SELECT COUNT(*) FROM libraryPlaylistTrack JOIN librarySong ON librarySong.key = songKey
                WHERE playlistKey = (SELECT key FROM libraryPlaylist WHERE id = ?) AND (librarySong.id = ? OR catalogID = ?)
                """, arguments: [id, song.id, song.catalogID])!
        }
    }
}
