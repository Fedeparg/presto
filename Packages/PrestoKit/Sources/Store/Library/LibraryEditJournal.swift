import Foundation
import GRDB
import Synchronization

/// Identifica un cambio local mientras sigue en el diario.
public struct LibraryEditToken: Sendable, Hashable {
    let number: Int
}

/// Los cambios locales que la sincronización aún no puede dar por recogidos, en orden.
///
/// Todo lo que se escribe en la biblioteca hace antes lo mismo: deshacer los cambios (queda lo que
/// dijo el servidor), escribir y volver a aplicarlos. Va en una sola transacción, así que nadie ve el
/// paso intermedio. Así una sincronización no deshace una orden a medias, ni se cree que lo que el
/// usuario acaba de quitar o añadir es un cambio del servidor.
///
/// Vive en memoria: si la app se cierra con una orden a medias, la siguiente sincronización pone la
/// biblioteca como diga Apple.
struct LibraryEditJournal: Sendable {
    struct Entry: Sendable {
        let token: LibraryEditToken
        var change: LibraryLocalChange
        /// Cómo deshacerlo, tal como se aplicó la última vez.
        var undo: [UndoStep]
        /// Cuándo lo confirmó Apple. Se sigue aplicando un tiempo: sus listas tardan en enterarse.
        var confirmedAt: Date?
        /// Cuántas filas de más (o de menos) deja en cada lista sobre lo que ha dicho Apple. Cero cuando la
        /// sincronización ya lo ha traído.
        var difference: [LibraryKind: Int] = [:]
    }

    var entries: [Entry] = []
    var lastNumber = 0

    /// Apple los ha aceptado.
    mutating func confirm(_ tokens: Set<LibraryEditToken>, at date: Date) {
        // Las valoraciones no vienen en la sincronización: no hay nada de lo que protegerlas.
        entries.removeAll { entry in
            switch entry.change {
            case .setFavorite, .suggestLess: tokens.contains(entry.token)
            default: false
            }
        }
        for index in entries.indices where tokens.contains(entries[index].token) { entries[index].confirmedAt = date }
    }

    /// Lo que los cambios sin confirmar suman al recuento.
    func surplus(_ kind: LibraryKind) -> Int {
        entries.reduce(0) { $1.confirmedAt == nil ? $0 + $1.difference[kind, default: 0] : $0 }
    }

    /// Lo que restan todos los que quitan algo y lo que suman todos los que añaden, estén confirmados o no.
    func differences(_ kind: LibraryKind) -> (removed: Int, added: Int) {
        entries.reduce(into: (0, 0)) { sum, entry in
            let difference = entry.difference[kind, default: 0]
            if difference < 0 { sum.0 += difference } else { sum.1 += difference }
        }
    }
}

final class LibraryEditState: Sendable {
    let journal = Mutex(LibraryEditJournal())
    /// Identificadores provisionales de playlists y carpetas recién creadas y el que les dio Apple: quien tenga
    /// abierta la página con el provisional la sigue viendo.
    let aliases = Mutex<[String: String]>([:])

    func canonical(_ id: String) -> String { aliases.withLock { $0[id] ?? id } }
}

extension LibraryStore {
    /// Cuánto se sigue imponiendo un cambio confirmado sobre lo que traiga la sincronización.
    public static let confirmedEditLifetime: TimeInterval = 600

    /// Aplica unos cambios: todos o ninguno. Al volver, se ven en la siguiente lectura.
    ///
    /// Escribir espera a las escrituras en marcha, que pueden ser las de una sincronización: por eso no bloquea.
    /// - Parameter epoch: el de cuando se decidieron. Si la biblioteca es ya otra, lanza `StoreError.libraryChangedOwner`.
    public func applyEdits(_ changes: [LibraryLocalChange], ifEpoch epoch: Int) async throws -> [LibraryEditToken] {
        try await connection.writeAsync { [edits] db in
            guard try Self.info(db).epoch == epoch else { throw StoreError.libraryChangedOwner }
            // Mientras esperaba su turno, Apple ha podido dar su identificador a una playlist recién creada.
            let aliases = edits.aliases.withLock { $0 }
            let changes = aliases.reduce(changes) { changes, alias in changes.map { $0.retargeted(from: alias.key, to: alias.value) } }
            return try Self.editJournal(edits, in: db) { journal in try changes.map { try Self.append($0, to: &journal, in: db) } }
        }
    }

    /// Apple lo ha aceptado, sin dar identificadores nuevos. Si los da, `settleEdits`.
    public func confirmEdit(_ token: LibraryEditToken, at date: Date = Date()) async throws {
        try await connection.writeAsync { [edits] db in Self.editJournal(edits, in: db) { $0.confirm([token], at: date) } }
    }

    private static func append(_ change: LibraryLocalChange, to journal: inout LibraryEditJournal, in db: Database) throws -> LibraryEditToken {
        journal.lastNumber += 1
        let token = LibraryEditToken(number: journal.lastNumber)
        var entry = LibraryEditJournal.Entry(token: token, change: change, undo: [])
        var counts = try counts(db)
        try apply(&entry, in: db, counts: &counts)
        journal.entries.append(entry)
        return token
    }

    // Las de las pruebas: bloquean el hilo que llama.

    package func applyEdit(_ change: LibraryLocalChange) throws -> LibraryEditToken {
        try connection.write { [edits] db in try Self.editJournal(edits, in: db) { try Self.append(change, to: &$0, in: db) } }
    }

    package func confirmEdit(_ token: LibraryEditToken, at date: Date = Date()) throws {
        try connection.write { [edits] db in Self.editJournal(edits, in: db) { $0.confirm([token], at: date) } }
    }

    /// Deshace estos cambios y deja los demás como estaban.
    package func revertEdits(_ tokens: [LibraryEditToken]) throws {
        try connection.write { [edits] db in try Self.rebase(edits, in: db) { journal in journal.entries.removeAll { tokens.contains($0.token) } } }
    }

    /// Deja de imponer el orden de las canciones de una playlist que Apple ya había aceptado: hay otro más nuevo. Los que
    /// están por confirmar siguen. Devuelve si había alguno.
    @discardableResult
    public func forgetConfirmedOrders(ofPlaylist id: String) async throws -> Bool {
        @Sendable func isForgotten(_ entry: LibraryEditJournal.Entry) -> Bool {
            guard entry.confirmedAt != nil, case .orderTracks(id, _) = entry.change else { return false }
            return true
        }
        guard edits.journal.withLock({ $0.entries.contains(where: isForgotten) }) else { return false }
        try await connection.writeAsync { [edits] db in try Self.rebase(edits, in: db) { $0.entries.removeAll(where: isForgotten) } }
        return true
    }

    /// Lo que ha contestado Apple a varios cambios, de una vez y fuera del hilo que lo pide: cada vuelta
    /// deshace y rehace el diario entero. Los de una biblioteca que ya no está se pasan por alto.
    ///
    /// - Parameters:
    ///   - confirmed: los aceptados tal cual.
    ///   - replaced: los aceptados, con los identificadores que ha dado Apple.
    ///   - reverted: los que no ha aceptado.
    public func settleEdits(
        confirmed: Set<LibraryEditToken> = [], replaced: [LibraryEditToken: LibraryLocalChange] = [:], reverted: Set<LibraryEditToken> = [], at date: Date = Date()
    ) async throws {
        try await connection.writeAsync { [edits] db in
            var journal = edits.journal.withLock { $0 }
            try Self.unapply(journal, in: db)
            journal.entries.removeAll { reverted.contains($0.token) }
            for index in journal.entries.indices {
                if let change = replaced[journal.entries[index].token] { journal.entries[index].change = change }
            }
            try Self.reapply(&journal, in: db)
            // Al final: una favorita sale del diario tal como ha quedado puesta.
            journal.confirm(confirmed.union(replaced.keys), at: date)
            Self.keep(journal, in: edits, after: db)
        }
    }

    /// Cambia el identificador de una playlist o de una carpeta recién creada en los cambios que quedan.
    public func renameEditedPlaylist(from old: String, to new: String) async throws {
        try await connection.writeAsync { [edits] db in
            try Self.rebase(edits, in: db) { journal in
                for index in journal.entries.indices { journal.entries[index].change = journal.entries[index].change.retargeted(from: old, to: new) }
            }
            // Con lo guardado: antes, quien buscara el nuevo no encontraría nada.
            db.afterNextTransaction { _ in edits.aliases.withLock { $0[old] = new } }
        }
    }

    /// El identificador con el que está guardada una playlist, o una carpeta, que se creó con uno provisional.
    public func canonicalPlaylistID(_ id: String) -> String { edits.canonical(id) }

    /// Los provisionales con los que se creó una playlist o una carpeta: sus páginas pueden seguir abiertas con ellos.
    public func provisionalPlaylistIDs(of id: String) -> [String] { edits.aliases.withLock { $0.filter { $0.value == id }.map(\.key) } }

    /// Se acaba de mover o de borrar desde aquí, y Apple aún puede enseñarla donde estaba.
    public func hasJustLeft(playlistOrFolder id: String) -> Bool {
        edits.journal.withLock { journal in
            journal.entries.contains { entry in
                switch entry.change {
                case .movePlaylist(let moved, _), .moveFolder(let moved, _), .removeFolder(let moved): moved == id
                case .removePlaylist(let item): item.id == id
                default: false
                }
            }
        }
    }

    /// Cambios que aún se aplican encima de lo que dice el servidor.
    public var pendingEditCount: Int { edits.journal.withLock { $0.entries.count { $0.confirmedAt == nil } } }

    /// Deshace el diario, lo cambia y lo vuelve a aplicar.
    private static func rebase(_ edits: LibraryEditState, in db: Database, _ change: (inout LibraryEditJournal) -> Void) throws {
        try editJournal(edits, in: db) { journal in
            try unapply(journal, in: db)
            change(&journal)
            try reapply(&journal, in: db)
        }
    }

    private static func editJournal<T>(_ edits: LibraryEditState, in db: Database, _ body: (inout LibraryEditJournal) throws -> T) rethrows -> T {
        var journal = edits.journal.withLock { $0 }
        let result = try body(&journal)
        keep(journal, in: edits, after: db)
        return result
    }

    /// El diario solo cambia si la transacción se guarda.
    static func keep(_ journal: LibraryEditJournal, in state: LibraryEditState, after db: Database) {
        db.afterNextTransaction { _ in state.journal.withLock { $0 = journal } }
    }

    static func unapply(_ journal: LibraryEditJournal, in db: Database) throws {
        for entry in journal.entries.reversed() { try LocalChangeRecorder.undo(entry.undo, in: db) }
    }

    static func reapply(_ journal: inout LibraryEditJournal, in db: Database) throws {
        var counts = try counts(db)
        for index in journal.entries.indices { try apply(&journal.entries[index], in: db, counts: &counts) }
    }

    /// - Parameter counts: los recuentos de antes del cambio; al volver, los de después.
    private static func apply(_ entry: inout LibraryEditJournal.Entry, in db: Database, counts: inout [LibraryKind: Int]) throws {
        entry.undo = try LocalChangeRecorder.apply(entry.change, to: db)
        let after = try Self.counts(db)
        entry.difference = after.reduce(into: [:]) { $0[$1.key] = $1.value - counts[$1.key, default: 0] }
        counts = after
    }

    private static func counts(_ db: Database) throws -> [LibraryKind: Int] {
        let row = try Row.fetchOne(db.cachedStatement(sql: """
            SELECT (SELECT COUNT(*) FROM librarySong WHERE isInLibrary = 1), (SELECT COUNT(*) FROM libraryAlbum), (SELECT COUNT(*) FROM libraryPlaylist)
            """))!
        return [.songs: row[0], .albums: row[1], .playlists: row[2]]
    }
}

extension LibraryLocalChange {
    func retargeted(from old: String, to new: String) -> Self {
        func moved(_ id: String) -> String { id == old ? new : id }
        switch self {
        case .addPlaylist(var playlist, let isNew):
            guard playlist.id == old else { return self }
            playlist.id = new
            playlist.playParameters = playlist.playParameters.map { LibraryPlayParameters(id: new, kind: $0.kind, isLibrary: $0.isLibrary, catalogID: $0.catalogID) }
            return .addPlaylist(playlist, isNew: isNew)
        case .removePlaylist(var item):
            item.id = moved(item.id)
            return .removePlaylist(item)
        case .setFavorite(let kind, var item, let value):
            item.id = moved(item.id)
            return .setFavorite(kind, item, value)
        case .suggestLess(let kind, var item, let value):
            item.id = moved(item.id)
            return .suggestLess(kind, item, value)
        case .renamePlaylist(let id, let name): return .renamePlaylist(id: moved(id), name: name)
        case .addTracks(let playlist, let additions): return .addTracks(playlist: moved(playlist), additions)
        case .removeTrack(let playlist, let item): return .removeTrack(playlist: moved(playlist), item)
        case .orderTracks(let playlist, let order): return .orderTracks(playlist: moved(playlist), order)
        case .addFolder(let id, let name, let parent): return .addFolder(id: moved(id), name: name, parent: parent.map(moved))
        case .renameFolder(let id, let name): return .renameFolder(id: moved(id), name: name)
        case .removeFolder(let id): return .removeFolder(id: moved(id))
        case .movePlaylist(let id, let folder): return .movePlaylist(id: moved(id), folder: folder.map(moved))
        case .moveFolder(let id, let folder): return .moveFolder(id: moved(id), folder: folder.map(moved))
        case .pin(var pin):
            pin.id = moved(pin.id)
            return .pin(pin)
        case .unpin(let id): return .unpin(id: moved(id))
        case .movePin(let id, let previous): return .movePin(id: moved(id), after: previous.map(moved))
        case .addSong, .addAlbum, .removeSong, .removeAlbum: return self
        }
    }
}
