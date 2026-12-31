import GRDB

// Lo que hace falta de cada canción para elegir una mezcla: textos cortos y números, sin carátulas.

/// Una canción de la biblioteca que se puede reproducir.
public struct LibraryMixSong: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    /// Sin mayúsculas, acentos ni signos: dos ediciones de la misma canción lo tienen igual.
    public let titleKey: String
    public let artist: String
    public let artistKey: String
    public let genre: String?
    public let year: Int?
    /// Puesto por fecha de añadido: mayor es más reciente. La fecha de una canción no la da Apple.
    public let addedOrder: Int?
    public let durationInMillis: Int?
    public let isFavorite: Bool
    public let catalogID: String?

    public init(id: String, title: String, artist: String, genre: String? = nil, year: Int? = nil, addedOrder: Int? = nil, durationInMillis: Int? = nil, isFavorite: Bool = false, catalogID: String? = nil) {
        self.init(id: id, title: title, titleKey: TextKey.sort(title), artist: artist, artistKey: TextKey.sort(artist), genre: genre, year: year, addedOrder: addedOrder, durationInMillis: durationInMillis, isFavorite: isFavorite, catalogID: catalogID)
    }

    init(id: String, title: String, titleKey: String, artist: String, artistKey: String, genre: String?, year: Int?, addedOrder: Int?, durationInMillis: Int?, isFavorite: Bool, catalogID: String?) {
        self.id = id
        self.title = title
        self.titleKey = titleKey
        self.artist = artist
        self.artistKey = artistKey
        self.genre = genre
        self.year = year
        self.addedOrder = addedOrder
        self.durationInMillis = durationInMillis
        self.isFavorite = isFavorite
        self.catalogID = catalogID
    }
}

/// Las canciones de la biblioteca que están juntas en una playlist.
public struct LibraryMixPlaylist: Sendable, Hashable {
    /// Cuántas canciones tiene, estén o no en la biblioteca.
    public let size: Int
    /// Es del usuario, y no una que sigue.
    public let isOwn: Bool
    /// Puestos en `LibraryMixSource.songs`.
    public let songs: [Int]

    public init(size: Int, isOwn: Bool, songs: [Int]) { (self.size, self.isOwn, self.songs) = (size, isOwn, songs) }
}

public struct LibraryMixSource: Sendable {
    public let songs: [LibraryMixSong]
    public let playlists: [LibraryMixPlaylist]

    public init(songs: [LibraryMixSong], playlists: [LibraryMixPlaylist] = []) { (self.songs, self.playlists) = (songs, playlists) }
}

extension LibraryStore {
    /// Una lista más larga es un cajón: que dos canciones estén en ella no dice que peguen.
    public static let largestMixPlaylist = 1_000

    /// Las canciones de la biblioteca entre las que se puede elegir una mezcla: las que Apple deja reproducir, que no son
    /// vídeos ni llevan «Sugerir menos». Las recién añadidas desde Presto esperan a tener su identificador de Apple.
    public func mixSource() throws -> LibraryMixSource {
        try read("library.mixSource") { db in
            var songs: [LibraryMixSong] = [], places: [String: Int] = [:]
            let rows = try Row.fetchCursor(db.cachedStatement(sql: """
                SELECT id, title, titleSort, artist, artistSort, genre, releaseDate, addedOrder, duration, catalogID,
                    EXISTS (SELECT 1 FROM libraryFavorite WHERE kind = '\(LibraryFavoriteKind.song.rawValue)' AND id IN (librarySong.id, catalogID))
                FROM librarySong
                WHERE isInLibrary = 1 AND playKind IS NOT NULL AND playKind <> 'musicVideo' AND id NOT LIKE 'local.%'
                    AND NOT EXISTS (SELECT 1 FROM libraryFavorite WHERE kind = '\(LibraryFavoriteKind.suggestedLess)' AND id IN (librarySong.id, catalogID))
                ORDER BY key
                """))
            while let row = try rows.next() {
                let song = LibraryMixSong(
                    id: row[0], title: row[1], titleKey: row[2], artist: row[3], artistKey: row[4], genre: row[5],
                    year: (row[6] as String?).flatMap { Int($0.prefix(4)) }, addedOrder: row[7], durationInMillis: row[8], isFavorite: row[10], catalogID: row[9]
                )
                // En una playlist, la misma canción suele ir con el identificador del catálogo.
                places[song.catalogID ?? song.id] = songs.count
                songs.append(song)
            }
            return LibraryMixSource(songs: songs, playlists: try Self.mixPlaylists(db, places))
        }
    }

    private static func mixPlaylists(_ db: Database, _ places: [String: Int]) throws -> [LibraryMixPlaylist] {
        let lists = try Row.fetchAll(db.cachedStatement(sql: "SELECT key, trackCount, canEdit FROM libraryPlaylist WHERE trackCount BETWEEN 2 AND ? ORDER BY key"), arguments: [largestMixPlaylist])
        let tracks = try db.cachedStatement(sql: "SELECT COALESCE(catalogID, id) FROM libraryPlaylistTrack JOIN librarySong ON key = songKey WHERE playlistKey = ?")
        return try lists.compactMap { list in
            let songs = Set(try String.fetchAll(tracks, arguments: [list[0] as Int64]).compactMap { places[$0] })
            return songs.isEmpty ? nil : LibraryMixPlaylist(size: list[1], isOwn: list[2], songs: songs.sorted())
        }
    }

    /// Estas canciones, en este orden. Faltan las que ya no estén.
    public func songs(ids: [String]) throws -> [LibrarySong] {
        try read("library.songsByID") { db in try ids.compactMap { try Self.songs(db, "WHERE id = ?", [$0]).first } }
    }
}
