import Foundation

// Lo que se le da a la biblioteca para guardar.

public struct LibrarySongRecord: Sendable, Hashable {
    public var id: String
    /// `false` para las que llegan como pista de una playlist. Nunca saca de la biblioteca a una
    /// canción que ya esté en ella.
    public var isInLibrary: Bool
    public var title: String
    public var artist: String
    public var album: String?
    /// `nil` conserva el que hubiera: las pistas de playlist llegan sin él. Igual con `artistIDs`
    /// (vacío) y `addedOrder`.
    public var albumID: String?
    public var artistIDs: [String]
    public var artwork: LibraryArtwork?
    public var isExplicit: Bool
    public var discNumber: Int?
    public var trackNumber: Int?
    public var durationInMillis: Int?
    public var genre: String?
    public var releaseDate: String?
    /// Puesto por fecha de añadido: mayor es más reciente.
    public var addedOrder: Int?
    public var catalogID: String?
    public var playParameters: LibraryPlayParameters?

    public init(
        id: String, isInLibrary: Bool = true, title: String, artist: String, album: String? = nil, albumID: String? = nil,
        artistIDs: [String] = [], artwork: LibraryArtwork? = nil, isExplicit: Bool = false, discNumber: Int? = nil,
        trackNumber: Int? = nil, durationInMillis: Int? = nil, genre: String? = nil, releaseDate: String? = nil,
        addedOrder: Int? = nil, catalogID: String? = nil, playParameters: LibraryPlayParameters? = nil
    ) {
        self.id = id
        self.isInLibrary = isInLibrary
        self.title = title
        self.artist = artist
        self.album = album
        self.albumID = albumID
        self.artistIDs = artistIDs
        self.artwork = artwork
        self.isExplicit = isExplicit
        self.discNumber = discNumber
        self.trackNumber = trackNumber
        self.durationInMillis = durationInMillis
        self.genre = genre
        self.releaseDate = releaseDate
        self.addedOrder = addedOrder
        self.catalogID = catalogID
        self.playParameters = playParameters
    }
}

public struct LibraryAlbumRecord: Sendable, Hashable {
    public var id: String
    public var title: String
    public var artist: String
    public var artwork: LibraryArtwork?
    public var isExplicit: Bool
    public var trackCount: Int?
    public var genre: String?
    public var releaseDate: String?
    public var dateAdded: Date?
    public var catalogID: String?
    public var playParameters: LibraryPlayParameters?
    /// Reseña del catálogo, con las etiquetas HTML que traiga.
    public var notes: String?

    public init(
        id: String, title: String, artist: String, artwork: LibraryArtwork? = nil, isExplicit: Bool = false,
        trackCount: Int? = nil, genre: String? = nil, releaseDate: String? = nil, dateAdded: Date? = nil,
        catalogID: String? = nil, playParameters: LibraryPlayParameters? = nil, notes: String? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.artwork = artwork
        self.isExplicit = isExplicit
        self.trackCount = trackCount
        self.genre = genre
        self.releaseDate = releaseDate
        self.dateAdded = dateAdded
        self.catalogID = catalogID
        self.playParameters = playParameters
        self.notes = notes
    }
}

public struct LibraryArtistRecord: Sendable, Hashable {
    public var id: String
    public var name: String
    public var catalogID: String?
    public var artwork: LibraryArtwork?

    public init(id: String, name: String, catalogID: String? = nil, artwork: LibraryArtwork? = nil) {
        self.id = id
        self.name = name
        self.catalogID = catalogID
        self.artwork = artwork
    }
}

public struct LibraryPlaylistRecord: Sendable, Hashable {
    public var id: String
    public var name: String
    /// `nil` conserva la que hubiera, igual que `curator` y `artwork`: la petición de comprobación no
    /// los trae.
    public var description: String?
    public var curator: String?
    public var artwork: LibraryArtwork?
    public var canEdit: Bool
    public var dateAdded: Date?
    public var lastModified: String?
    public var catalogID: String?
    public var playParameters: LibraryPlayParameters?

    public init(
        id: String, name: String, description: String? = nil, curator: String? = nil, artwork: LibraryArtwork? = nil, canEdit: Bool = false,
        dateAdded: Date? = nil, lastModified: String? = nil, catalogID: String? = nil, playParameters: LibraryPlayParameters? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.curator = curator
        self.artwork = artwork
        self.canEdit = canEdit
        self.dateAdded = dateAdded
        self.lastModified = lastModified
        self.catalogID = catalogID
        self.playParameters = playParameters
    }
}

/// Barra lateral que se guarda: solo identificadores, en orden.
public enum LibraryPlaylistPlacement: Sendable, Hashable {
    case playlist(id: String)
    case folder(id: String, name: String, children: [LibraryPlaylistPlacement])
}
