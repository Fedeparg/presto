import Foundation
import GRDB
import Metrics

/// Biblioteca del usuario en local: consultas para pintar las pantallas y escritura por lotes.
///
/// Las lecturas son síncronas y no esperan a las escrituras en curso. Son para llamarlas desde el fondo. Desde el hilo
/// principal solo las de una fila, que tardan décimas de milisegundo por su propia conexión, y la primera ventana de una
/// página que nadie ha adelantado; `MainThreadWait` avisa de las demás. Las que devuelven una lista admiten ventana
/// (`offset` y `limit`); sin `limit`, llegan hasta el final.
public final class LibraryStore: Sendable {
    let connection: StoreConnection
    /// Cambios del usuario que se aplican encima de lo sincronizado.
    let edits = LibraryEditState()

    init(connection: StoreConnection) { self.connection = connection }

    // MARK: - Canciones

    /// Canciones de la biblioteca. `reversed` invierte solo el criterio principal: con `.artist`,
    /// de la Z a la A, pero cada álbum sigue de la primera pista a la última.
    public func songs(by order: LibrarySongOrder = .title, reversed: Bool = false, offset: Int = 0, limit: Int? = nil) throws -> [LibrarySong] {
        try read("library.songs") { db in
            try Self.songs(
                db, "\(Self.listClauses(order, reversed: reversed)) LIMIT ? OFFSET ?",
                [limit ?? -1, max(0, offset)]
            )
        }
    }

    public func song(id: String) throws -> LibrarySong? {
        try read("library.song") { try Self.songs($0, "WHERE id = ?", [id]).first }
    }

    /// Pistas de un álbum que están en la biblioteca, por disco y número.
    public func tracks(ofAlbum id: String) throws -> [LibrarySong] {
        try read("library.albumTracks") {
            try Self.songs($0, "WHERE isInLibrary = 1 AND albumID = ? ORDER BY discNumber, trackNumber, key", [id])
        }
    }

    /// Canciones de un artista, por álbum, disco y pista.
    public func songs(ofArtist id: String) throws -> [LibrarySong] {
        try read("library.artistSongs") {
            try Self.songs($0, "WHERE isInLibrary = 1 AND \(Self.songIsByArtist) ORDER BY albumSort, albumID, discNumber, trackNumber, key", [id])
        }
    }

    /// Las carátulas de los álbumes, las playlists y los artistas, en ese orden.
    public func artworks() throws -> [LibraryArtwork] {
        try read("library.artworks") { db in
            try Row.fetchAll(db, sql: """
                SELECT url, width, height, background FROM libraryArtwork WHERE key IN (SELECT artworkKey FROM libraryAlbum)
                UNION ALL SELECT artworkURL, artworkWidth, artworkHeight, artworkBackground FROM libraryPlaylist WHERE artworkURL IS NOT NULL
                UNION ALL SELECT artworkURL, artworkWidth, artworkHeight, artworkBackground FROM libraryArtist WHERE artworkURL IS NOT NULL
                """).compactMap { Self.artwork($0, from: 0) }
        }
    }

    // MARK: - Álbumes

    /// Los que tienen alguna canción en la biblioteca. Al añadir a una playlist una canción que no
    /// está en ella, Apple apunta también su álbum, vacío.
    ///
    /// Mientras no se hayan leído todas las canciones no se sabe cuáles son: salen todos. Y los que se
    /// añaden desde Presto salen aunque sus canciones no hayan llegado, también cuando Apple ya los ha
    /// confirmado (`libraryAwaitedAlbum`).
    static let hasSongs = """
        (EXISTS (SELECT 1 FROM librarySong WHERE isInLibrary = 1 AND albumID = libraryAlbum.id) \
        OR libraryAlbum.id IN (SELECT id FROM libraryAwaitedAlbum) OR NOT EXISTS (SELECT 1 FROM librarySync WHERE kind = 'songs' AND isComplete = 1))
        """

    public func albums(by order: LibraryAlbumOrder = .title, reversed: Bool = false, offset: Int = 0, limit: Int? = nil) throws -> [LibraryAlbum] {
        try read("library.albums") { db in
            try Self.albums(db, "\(Self.listClauses(order, reversed: reversed)) LIMIT ? OFFSET ?", [limit ?? -1, max(0, offset)])
        }
    }

    /// Últimos álbumes añadidos, el más reciente primero.
    public func recentlyAddedAlbums(limit: Int) throws -> [LibraryAlbum] { try albums(by: .dateAdded, limit: limit) }

    public func album(id: String) throws -> LibraryAlbum? {
        try read("library.album") { try Self.albums($0, "WHERE id = ?", [id]).first }
    }

    /// Reseña de un álbum, tal como la manda Apple (puede traer etiquetas HTML).
    public func notes(ofAlbum id: String) throws -> String? {
        try read("library.albumNotes") { try String.fetchOne($0.cachedStatement(sql: "SELECT notes FROM libraryAlbum WHERE id = ?"), arguments: [id]) }
    }

    /// Álbumes de un artista, del más nuevo al más antiguo según su publicación: los que tienen
    /// alguna canción suya y los firmados con su nombre.
    public func albums(ofArtist id: String) throws -> [LibraryAlbum] {
        try read("library.artistAlbums") {
            try Self.albums($0, """
                WHERE id IN (SELECT albumID FROM librarySong WHERE isInLibrary = 1 AND \(Self.songIsByArtist))
                    OR artistSort = (SELECT nameSort FROM libraryArtist WHERE id = ?1) AND \(Self.hasSongs)
                ORDER BY releaseDate DESC, titleSort, key
                """, [id])
        }
    }

    // MARK: - Artistas

    /// Los que tienen algo suyo en la biblioteca: alguna canción o algún álbum firmado con su nombre, que
    /// es lo que enseña su página. La lista de Apple solo se relee cuando llega algo nuevo, así que tras
    /// quitar lo último de un artista el suyo sigue guardado. Como los álbumes, salen todos mientras no se
    /// hayan leído todas las canciones.
    static let hasMusic = """
        (EXISTS (SELECT 1 FROM librarySong WHERE isInLibrary = 1 AND artistID = libraryArtist.id) \
        OR EXISTS (SELECT 1 FROM librarySongExtraArtist AS extra JOIN librarySong ON librarySong.key = songKey WHERE extra.artistID = libraryArtist.id AND isInLibrary = 1) \
        OR EXISTS (SELECT 1 FROM libraryAlbum WHERE artistSort = libraryArtist.nameSort AND \(hasSongs)) \
        OR NOT EXISTS (SELECT 1 FROM librarySync WHERE kind = 'songs' AND isComplete = 1))
        """

    public func artists(reversed: Bool = false, offset: Int = 0, limit: Int? = nil) throws -> [LibraryArtist] {
        try read("library.artists") {
            try Self.artists($0, "WHERE \(Self.hasMusic) ORDER BY nameSort \(reversed ? "DESC" : "ASC"), key LIMIT ? OFFSET ?", [limit ?? -1, max(0, offset)])
        }
    }

    public func artist(id: String) throws -> LibraryArtist? {
        try read("library.artist") { try Self.artists($0, "WHERE id = ?", [id]).first }
    }

    /// Los que se llaman así, sin distinguir mayúsculas ni acentos.
    public func artists(named names: [String]) throws -> [LibraryArtist] {
        try read("library.artistsNamed") { db in
            try names.flatMap { try Self.artists(db, "WHERE nameSort = ? ORDER BY key", [TextKey.sort($0)]) }
        }
    }

    /// Los de una canción, el principal primero.
    public func artists(ofSong id: String) throws -> [LibraryArtist] {
        try read("library.songArtists") { db in
            let main = try Self.artists(db, "WHERE id = (SELECT artistID FROM librarySong WHERE id = ?)", [id])
            return main + (try Self.artists(db, "WHERE id IN (SELECT artistID FROM librarySongExtraArtist WHERE songKey = (SELECT key FROM librarySong WHERE id = ?)) ORDER BY key", [id]))
        }
    }

    // MARK: - Playlists

    public func playlist(id: String) throws -> LibraryPlaylist? {
        let id = edits.canonical(id)
        return try read("library.playlist") { try Self.playlists($0, "WHERE id = ?", [id]).first?.playlist }
    }

    /// Últimas playlists añadidas, la más reciente primero.
    public func recentlyAddedPlaylists(limit: Int) throws -> [LibraryPlaylist] {
        try read("library.recentPlaylists") { try Self.playlists($0, "ORDER BY dateAdded DESC, key DESC LIMIT ?", [limit]).map(\.playlist) }
    }

    /// Playlists y carpetas en el orden de la barra lateral. Lo que apunte a una carpeta que no
    /// existe sale al final de la raíz, para no perderlo de vista.
    public func playlistTree() throws -> [LibraryPlaylistNode] {
        try read("library.playlistTree") { db in
            typealias Entry = (parent: String?, position: Int, node: LibraryPlaylistNode)
            let folders = try Row.fetchAll(db, sql: "SELECT id, name, parentID, position FROM libraryPlaylistFolder")
            let known = Set(folders.map { $0[0] as String })
            var entries: [Entry] = folders.map { ($0[2], $0[3], .folder(id: $0[0], name: $0[1], children: [])) }
            entries += try Self.playlists(db, "ORDER BY nameSort", []).map { ($0.parent, $0.position, .playlist($0.playlist)) }
            var children = Dictionary(grouping: entries) { entry in entry.parent.flatMap { known.contains($0) ? $0 : nil } }

            // Cada grupo se saca del diccionario al usarlo: un ciclo entre carpetas no se repite sin fin.
            func nodes(in parent: String?) -> [LibraryPlaylistNode] {
                (children.removeValue(forKey: parent) ?? []).sorted { a, b in
                    let isMisplaced = (a.parent != parent, b.parent != parent)
                    return isMisplaced.0 == isMisplaced.1 ? a.position < b.position : isMisplaced.1
                }.map { entry in
                    guard case .folder(let id, let name, _) = entry.node else { return entry.node }
                    return .folder(id: id, name: name, children: nodes(in: id))
                }
            }
            return nodes(in: nil)
        }
    }

    /// Pistas de una playlist en su orden. Vacío si está vacía o si aún no se han descargado: lo
    /// distingue `LibraryPlaylist.trackCount`.
    public func tracks(ofPlaylist id: String, offset: Int = 0, limit: Int? = nil) throws -> [LibraryPlaylistTrack] {
        let id = edits.canonical(id)
        return try read("library.playlistTracks") { db in
            let artworks = ArtworkLoader(db)
            let rows = try Row.fetchCursor(db.cachedStatement(sql: """
                SELECT \(Self.songColumns), position
                FROM libraryPlaylistTrack JOIN librarySong ON librarySong.key = songKey
                WHERE playlistKey = (SELECT key FROM libraryPlaylist WHERE id = ?) AND position >= ?
                ORDER BY position LIMIT ?
                """), arguments: [id, offset, limit ?? -1])
            var result: [LibraryPlaylistTrack] = []
            while let row = try rows.next() {
                result.append(LibraryPlaylistTrack(position: row[Self.songColumnCount], song: try Self.song(row, artworks)))
            }
            return result
        }
    }

    // MARK: - Totales e índice

    /// Cuántas filas tiene la lista completa, para dibujar la barra de desplazamiento.
    public func count(of list: LibraryList) throws -> Int {
        try read("library.count") { db in
            let source = switch list {
            case .songs: "librarySong WHERE isInLibrary = 1"
            case .albums: "libraryAlbum WHERE \(Self.hasSongs)"
            case .artists: "libraryArtist WHERE \(Self.hasMusic)"
            }
            return try Int.fetchOne(db.cachedStatement(sql: "SELECT COUNT(*) FROM \(source)"))!
        }
    }

    /// Primera fila de cada letra, en el orden de la lista. Solo salen las letras que tienen
    /// filas; vacío si la lista no va por orden alfabético.
    public func sections(of list: LibraryList, reversed: Bool = false) throws -> [LibrarySection] {
        let (table, column): (String, String)
        switch list {
        case .songs(.title): (table, column) = ("librarySong WHERE isInLibrary = 1 AND", "titleSort")
        case .songs(.artist): (table, column) = ("librarySong WHERE isInLibrary = 1 AND", "artistSort")
        case .songs(.album): (table, column) = ("librarySong WHERE isInLibrary = 1 AND", "albumSort")
        case .albums(.title): (table, column) = ("libraryAlbum WHERE \(Self.hasSongs) AND", "titleSort")
        case .albums(.artist): (table, column) = ("libraryAlbum WHERE \(Self.hasSongs) AND", "artistSort")
        case .artists: (table, column) = ("libraryArtist WHERE \(Self.hasMusic) AND", "nameSort")
        case .songs(.dateAdded), .songs(.duration), .albums(.dateAdded): return []
        }
        return try read("library.sections") { db in
            // Un recuento por letra sobre el índice, en vez de agrupar: así SQLite no ordena nada.
            let statement = try db.cachedStatement(sql: "SELECT COUNT(*) FROM \(table) \(column) >= ? AND \(column) < ?")
            // En ASCII, «{» es el carácter que sigue a la «z».
            var bounds = (UInt8(ascii: "a")...UInt8(ascii: "z")).map { (String(UnicodeScalar($0)), String(UnicodeScalar($0 + 1))) }
            bounds.append(("{", "\u{10FFFF}"))
            if reversed { bounds.reverse() }
            var offset = 0
            return try bounds.compactMap { lower, upper in
                let count = try Int.fetchOne(statement, arguments: [lower, upper])!
                defer { offset += count }
                return count == 0 ? nil : LibrarySection(letter: TextKey.section(firstCharacter: lower), offset: offset, count: count)
            }
        }
    }

    // MARK: - Piezas comunes

    func read<T>(_ name: StaticString, _ body: (Database) throws -> T) throws -> T {
        try Metrics.measureSync(name) { try connection.read(name, body) }
    }

    // El índice se dice a mano: sin estadísticas, SQLite elige otro cualquiera cuando el orden va
    // del revés y acaba ordenando la tabla entera.

    static func listClauses(_ order: LibrarySongOrder, reversed: Bool) -> String {
        let direction = reversed ? "DESC" : "ASC"
        let (index, terms) = switch order {
        case .title: ("ByTitle", "titleSort \(direction), artistSort, key")
        case .artist: ("ByArtist", "artistSort \(direction), albumSort, discNumber, trackNumber, key")
        case .album: ("ByAlbum", "albumSort \(direction), albumID, discNumber, trackNumber, key")
        // Lo que no tiene dato va siempre al final.
        case .dateAdded: ("ByAddedOrder", reversed ? "addedOrder ASC NULLS LAST, key" : "addedOrder DESC, key DESC")
        case .duration: ("ByDuration", reversed ? "duration DESC, key DESC" : "duration ASC NULLS LAST, key")
        }
        return "INDEXED BY librarySong\(index) WHERE isInLibrary = 1 ORDER BY \(terms)"
    }

    static func listClauses(_ order: LibraryAlbumOrder, reversed: Bool) -> String {
        let direction = reversed ? "DESC" : "ASC"
        let (index, terms) = switch order {
        case .title: ("ByTitle", "titleSort \(direction), artistSort, key")
        case .artist: ("ByArtist", "artistSort \(direction), titleSort, key")
        case .dateAdded: ("ByDateAdded", reversed ? "dateAdded ASC NULLS LAST, key" : "dateAdded DESC, key DESC")
        }
        return "INDEXED BY libraryAlbum\(index) WHERE \(hasSongs) ORDER BY \(terms)"
    }

    /// El primer parámetro de la consulta es el identificador del artista.
    private static let songIsByArtist = "(artistID = ?1 OR key IN (SELECT songKey FROM librarySongExtraArtist WHERE artistID = ?1))"

    static let songColumns = """
        id, title, artist, album, albumID, artistID, artworkKey, genre, releaseDate, catalogID, playID, playKind, \
        playIsLibrary, duration, discNumber, trackNumber, isExplicit, isInLibrary
        """
    static let songColumnCount = 18

    static func song(_ row: Row, _ artworks: ArtworkLoader) throws -> LibrarySong {
        LibrarySong(
            id: row[0], title: row[1], artist: row[2], album: row[3], albumID: row[4], artistID: row[5],
            artwork: try artworks.artwork(key: row[6]), genre: row[7], releaseDate: row[8], catalogID: row[9],
            playID: row[10], playKind: row[11], durationMilliseconds: row[13], disc: row[14], track: row[15],
            playIsLibrary: row[12] ?? false, isExplicit: row[16], isInLibrary: row[17]
        )
    }

    static func songs(_ db: Database, _ clauses: String, _ arguments: StatementArguments) throws -> [LibrarySong] {
        let artworks = ArtworkLoader(db)
        let rows = try Row.fetchCursor(db.cachedStatement(sql: "SELECT \(songColumns) FROM librarySong \(clauses)"), arguments: arguments)
        var result: [LibrarySong] = []
        while let row = try rows.next() { result.append(try song(row, artworks)) }
        return result
    }

    static func albums(_ db: Database, _ clauses: String, _ arguments: StatementArguments) throws -> [LibraryAlbum] {
        let artworks = ArtworkLoader(db)
        let rows = try Row.fetchCursor(db.cachedStatement(sql: """
            SELECT id, title, artist, artworkKey, isExplicit, trackCount, genre, releaseDate, dateAdded, catalogID, playID, playKind, playIsLibrary
            FROM libraryAlbum \(clauses)
            """), arguments: arguments)
        var result: [LibraryAlbum] = []
        while let row = try rows.next() {
            result.append(LibraryAlbum(
                id: row[0], title: row[1], artist: row[2], artwork: try artworks.artwork(key: row[3]), isExplicit: row[4],
                trackCount: row[5], genre: row[6], releaseDate: row[7], dateAdded: date(row[8]), catalogID: row[9],
                playParameters: playParameters(row, from: 10, id: row[0], catalogID: row[9])
            ))
        }
        return result
    }

    static func artists(_ db: Database, _ clauses: String, _ arguments: StatementArguments) throws -> [LibraryArtist] {
        let rows = try Row.fetchCursor(db.cachedStatement(sql: """
            SELECT id, name, catalogID, artworkURL, artworkWidth, artworkHeight, artworkBackground FROM libraryArtist \(clauses)
            """), arguments: arguments)
        var result: [LibraryArtist] = []
        while let row = try rows.next() {
            result.append(LibraryArtist(id: row[0], name: row[1], catalogID: row[2], artwork: artwork(row, from: 3)))
        }
        return result
    }

    static func playlists(_ db: Database, _ clauses: String, _ arguments: StatementArguments) throws -> [(playlist: LibraryPlaylist, parent: String?, position: Int)] {
        let rows = try Row.fetchCursor(db.cachedStatement(sql: """
            SELECT id, name, description, canEdit, dateAdded, lastModified, catalogID, playID, playKind, playIsLibrary,
                artworkURL, artworkWidth, artworkHeight, artworkBackground, trackCount, parentID, position, curator
            FROM libraryPlaylist \(clauses)
            """), arguments: arguments)
        var result: [(LibraryPlaylist, String?, Int)] = []
        while let row = try rows.next() {
            let playlist = LibraryPlaylist(
                id: row[0], name: row[1], description: row[2], curator: row[17], artwork: artwork(row, from: 10), canEdit: row[3],
                dateAdded: date(row[4]), lastModified: row[5], catalogID: row[6],
                playParameters: playParameters(row, from: 7, id: row[0], catalogID: row[6]), trackCount: row[14]
            )
            result.append((playlist, row[15], row[16]))
        }
        return result
    }

    private static func date(_ seconds: Int?) -> Date? { seconds.map { Date(timeIntervalSince1970: Double($0)) } }

    /// Lee `playID`, `playKind` y `playIsLibrary`, seguidas a partir de `index`.
    private static func playParameters(_ row: Row, from index: Int, id: String, catalogID: String?) -> LibraryPlayParameters? {
        guard let kind: String = row[index + 1] else { return nil }
        return LibraryPlayParameters(id: row[index] ?? id, kind: kind, isLibrary: row[index + 2] ?? false, catalogID: catalogID)
    }

    /// Lee las cuatro columnas de carátula, seguidas a partir de `index`.
    private static func artwork(_ row: Row, from index: Int) -> LibraryArtwork? {
        guard let url: String = row[index] else { return nil }
        return LibraryArtwork(urlTemplate: url, width: row[index + 1], height: row[index + 2], backgroundHex: row[index + 3])
    }
}

/// Carátulas de una consulta. Cada una se lee una vez y la comparten todas las filas que la usan.
final class ArtworkLoader {
    private let db: Database
    private var loaded: [Int64: LibraryArtwork] = [:]

    init(_ db: Database) { self.db = db }

    func artwork(key: Int64?) throws -> LibraryArtwork? {
        guard let key else { return nil }
        if let artwork = loaded[key] { return artwork }
        let statement = try db.cachedStatement(sql: "SELECT url, width, height, background FROM libraryArtwork WHERE key = ?")
        let rows = try Row.fetchCursor(statement, arguments: [key])
        // La fila deja de valer en cuanto se libera el cursor.
        return try withExtendedLifetime(rows) {
            guard let row = try rows.next() else { return nil }
            let artwork = LibraryArtwork(urlTemplate: row[0], width: row[1], height: row[2], backgroundHex: row[3])
            loaded[key] = artwork
            return artwork
        }
    }
}
