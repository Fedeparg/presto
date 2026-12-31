import Foundation
import GRDB

/// Tipos de elemento que se sincronizan por separado.
public enum LibraryKind: String, Sendable, Hashable, CaseIterable {
    case albums, songs, artists, playlists

    var table: String {
        switch self {
        case .albums: "libraryAlbum"
        case .songs: "librarySong"
        case .artists: "libraryArtist"
        case .playlists: "libraryPlaylist"
        }
    }
}

/// Por dónde va la sincronización de un tipo.
package struct LibrarySyncState: Sendable, Equatable {
    /// Total que dijo el servidor la última vez.
    package var total: Int?
    /// Primer elemento al ordenar por fecha de añadido, el más reciente primero.
    package var newestID: String?
    /// Cuántos elementos cuenta el servidor de más sobre los guardados, comprobado con una lectura
    /// completa. Sin apuntarlo, una diferencia permanente obligaría a releer la lista cada vez.
    package var discrepancy = 0
    /// La lectura inicial terminó.
    package var isComplete = false
    /// Hay que volver a leer la lista entera, aunque se cierre la app antes.
    package var needsRelist = false
    package var checkedAt: Date?
    /// Elementos guardados. Se calcula al leer; al escribir se ignora.
    package var storedCount = 0
    /// Recuentos que se explican porque Apple aún no ha pasado a sus listas lo que el usuario acaba de
    /// añadir o quitar: tarda unos segundos (5,4 s un álbum, medido). También se calcula al leer.
    package var explainedCounts = 0...0

    package init() {}
}

/// Lo que se sabe de las pistas guardadas de una playlist.
package struct LibraryPlaylistSyncState: Sendable, Equatable {
    package var id: String
    package var lastModified: String?
    package var trackCount: Int?
    package var serverTrackCount: Int?
    package var tracksRevision: String?

    /// Nunca se han pedido, o la playlist ha cambiado desde entonces.
    package var needsTracks: Bool { trackCount == nil || lastModified != tracksRevision }
    /// Nunca se han pedido. Si se pidieron y Apple no las sabe dar, se siguen pidiendo, pero ya no es una
    /// lectura a medias.
    package var isUnread: Bool { trackCount == nil && tracksRevision == nil }
}

extension LibraryStore {
    package func syncState(_ kind: LibraryKind) throws -> LibrarySyncState {
        var state = try connection.read { try LibraryTransaction($0).syncState(kind) }
        // Lo que el usuario ha añadido o quitado y aún no consta en Apple no cuenta: si no, parecería
        // que la lista no cuadra y se releería entera.
        edits.journal.withLock { journal in
            let (removed, added) = journal.differences(kind)
            let received = state.storedCount - removed - added
            state.explainedCounts = received + removed...received + added
            state.storedCount -= journal.surplus(kind)
        }
        return state
    }

    /// Si la lectura inicial de todos estos tipos terminó: mientras no, las listas están a medias.
    package func isComplete(_ kinds: Set<LibraryKind>) throws -> Bool {
        try connection.read { db in
            let complete = try String.fetchAll(db.cachedStatement(sql: "SELECT kind FROM librarySync WHERE isComplete = 1"))
            return kinds.allSatisfy { complete.contains($0.rawValue) }
        }
    }

    /// Cuándo acabó la última lectura de la biblioteca entera. `nil` si no consta.
    package func fullSyncDate() throws -> Date? {
        try connection.read { try Double.fetchOne($0, sql: "SELECT fullSyncAt FROM libraryInfo").map(Date.init(timeIntervalSince1970:)) }
    }

    /// Páginas ya guardadas de una lectura inicial a medias.
    package func syncedPages(_ kind: LibraryKind) throws -> Set<Int> {
        try connection.read { try Set(Int.fetchAll($0, sql: "SELECT offset FROM librarySyncPage WHERE kind = ?", arguments: [kind.rawValue])) }
    }

    /// En el orden de la barra lateral, más o menos: primero las de la raíz.
    package func playlistSyncStates() throws -> [LibraryPlaylistSyncState] {
        try connection.read { try Self.playlistSyncStates($0, "ORDER BY parentID, position") }
    }

    package func playlistSyncState(id: String) throws -> LibraryPlaylistSyncState? {
        try connection.read { try Self.playlistSyncStates($0, "WHERE id = ?", [id]).first }
    }

    private static func playlistSyncStates(_ db: Database, _ clauses: String, _ arguments: StatementArguments = []) throws -> [LibraryPlaylistSyncState] {
        try Row.fetchAll(db, sql: "SELECT id, lastModified, trackCount, serverTrackCount, tracksRevision FROM libraryPlaylist \(clauses)", arguments: arguments)
            .map { LibraryPlaylistSyncState(id: $0[0], lastModified: $0[1], trackCount: $0[2], serverTrackCount: $0[3], tracksRevision: $0[4]) }
    }
}

extension LibraryTransaction {
    package func syncState(_ kind: LibraryKind) throws -> LibrarySyncState {
        var state = LibrarySyncState()
        if let row = try Row.fetchOne(db, sql: "SELECT total, newestID, discrepancy, isComplete, needsRelist, checkedAt FROM librarySync WHERE kind = ?", arguments: [kind.rawValue]) {
            state.total = row[0]
            state.newestID = row[1]
            state.discrepancy = row[2]
            state.isComplete = row[3]
            state.needsRelist = row[4]
            state.checkedAt = (row[5] as Double?).map(Date.init(timeIntervalSince1970:))
        }
        state.storedCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(kind.table)\(kind == .songs ? " WHERE isInLibrary = 1" : "")")!
        state.explainedCounts = state.storedCount...state.storedCount
        return state
    }

    package func setSyncState(_ state: LibrarySyncState, for kind: LibraryKind) throws {
        try db.execute(sql: """
            INSERT OR REPLACE INTO librarySync (kind, total, newestID, discrepancy, isComplete, needsRelist, checkedAt) VALUES (?, ?, ?, ?, ?, ?, ?)
            """, arguments: [kind.rawValue, state.total, state.newestID, state.discrepancy, state.isComplete, state.needsRelist, state.checkedAt?.timeIntervalSince1970])
        // Las canciones guardadas son las que tiene Apple: ya se sabe si cada álbum está vacío.
        if kind == .songs, state.isComplete, !state.needsRelist, state.storedCount + state.discrepancy == state.total { try settleAwaitedAlbums() }
    }

    /// Deja de esperar las canciones de los álbumes que ya las tienen y de los que siguen sin ellas
    /// pasado el tiempo que las listas de Apple tardan en enterarse de un cambio.
    private func settleAwaitedAlbums() throws {
        try db.execute(sql: """
            DELETE FROM libraryAwaitedAlbum WHERE since < ?
            OR EXISTS (SELECT 1 FROM librarySong WHERE isInLibrary = 1 AND albumID = libraryAwaitedAlbum.id)
            """, arguments: [Date().addingTimeInterval(-LibraryStore.confirmedEditLifetime).timeIntervalSince1970])
    }

    package func updateSyncState(_ kind: LibraryKind, _ change: (inout LibrarySyncState) -> Void) throws {
        var state = try syncState(kind)
        change(&state)
        try setSyncState(state, for: kind)
    }

    package func setFullSyncDate(_ date: Date) throws {
        try db.execute(sql: "UPDATE libraryInfo SET fullSyncAt = ?", arguments: [date.timeIntervalSince1970])
    }

    package func markPage(_ kind: LibraryKind, offset: Int) throws {
        try db.execute(sql: "INSERT OR IGNORE INTO librarySyncPage (kind, offset) VALUES (?, ?)", arguments: [kind.rawValue, offset])
    }

    /// Olvida las páginas a partir de `offset`.
    package func forgetPages(_ kind: LibraryKind, from offset: Int = 0) throws {
        try db.execute(sql: "DELETE FROM librarySyncPage WHERE kind = ? AND offset >= ?", arguments: [kind.rawValue, offset])
    }
}
