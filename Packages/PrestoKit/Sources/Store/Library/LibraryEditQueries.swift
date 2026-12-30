import Foundation
import GRDB

// Lo que hay que saber para ofrecer y enviar las órdenes de edición. Todo va por índice.

/// Lo que la biblioteca sabe de un elemento.
public struct LibraryMembership: Sendable, Hashable {
    public var id: String
    public var catalogID: String?
}

extension LibraryStore {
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
        try connection.read { try String.fetchSet($0, sql: "SELECT id FROM libraryFavorite WHERE kind = ?", arguments: [kind.rawValue]) }
    }

    public func isFavorite(_ kind: LibraryFavoriteKind, _ item: LibraryItemKey) throws -> Bool {
        try connection.read { db in
            try Row.fetchOne(
                db.cachedStatement(sql: "SELECT 1 FROM libraryFavorite WHERE kind = ? AND id = ?"),
                arguments: [kind.rawValue, item.catalogID ?? item.id]
            ) != nil
        }
    }

    /// Playlists a las que se pueden añadir canciones, por nombre.
    public func editablePlaylists() throws -> [LibraryPlaylist] {
        try connection.read { try Self.playlists($0, "WHERE canEdit = 1 ORDER BY nameSort, key", []).map(\.playlist) }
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
