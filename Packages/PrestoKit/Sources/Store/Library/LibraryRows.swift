import Foundation

// Lo que devuelven las consultas de la biblioteca: valores compactos, sin nada de GRDB.

/// Carátula. Es una clase para que las canciones de un mismo álbum compartan un solo objeto:
/// en la lista completa hay unas cuatro canciones por imagen.
public final class LibraryArtwork: Sendable, Hashable {
    /// Plantilla con `{w}` y `{h}`, o una URL fija en algunas playlists.
    public let urlTemplate: String
    public let width: Int?
    public let height: Int?
    /// Color de fondo en hexadecimal sin almohadilla.
    public let backgroundHex: String?

    public init(urlTemplate: String, width: Int? = nil, height: Int? = nil, backgroundHex: String? = nil) {
        self.urlTemplate = urlTemplate
        self.width = width
        self.height = height
        self.backgroundHex = backgroundHex
    }

    public static func == (a: LibraryArtwork, b: LibraryArtwork) -> Bool {
        a === b || (a.urlTemplate == b.urlTemplate && a.width == b.width && a.height == b.height && a.backgroundHex == b.backgroundHex)
    }

    public func hash(into hasher: inout Hasher) { hasher.combine(urlTemplate) }
}

/// Lo que necesita el reproductor: los `playParams` de Apple.
public struct LibraryPlayParameters: Sendable, Hashable {
    public let id: String
    /// `song`, `album`, `playlist`, `musicVideo`…
    public let kind: String
    public let isLibrary: Bool
    /// `catalogId`, o `globalId` si es una playlist.
    public let catalogID: String?

    public init(id: String, kind: String, isLibrary: Bool, catalogID: String? = nil) {
        self.id = id
        self.kind = kind
        self.isLibrary = isLibrary
        self.catalogID = catalogID
    }
}

/// Canción (o vídeo musical, dentro de una playlist).
public struct LibrarySong: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let artist: String
    public let album: String?
    public let albumID: String?
    public let artistID: String?
    public let artwork: LibraryArtwork?
    public let genre: String?
    /// `2020-01-31` o solo `2020`.
    public let releaseDate: String?
    /// Identificador de catálogo. Lo tienen casi todas (2.991 de 3.031 en la biblioteca medida).
    public let catalogID: String?
    /// Solo si es distinto de `id`.
    let playID: String?
    let playKind: String?
    let durationMilliseconds: Int32?
    let disc: Int16?
    let track: Int16?
    let playIsLibrary: Bool
    public let isExplicit: Bool
    /// `false` si solo está en alguna playlist.
    public let isInLibrary: Bool

    public var duration: Duration? { durationMilliseconds.map { .milliseconds($0) } }
    public var durationInMillis: Int? { durationMilliseconds.map(Int.init) }
    public var discNumber: Int? { disc.map(Int.init) }
    public var trackNumber: Int? { track.map(Int.init) }
    public var releaseYear: Int? { releaseDate.flatMap { Int($0.prefix(4)) } }
    public var isPlayable: Bool { playKind != nil }
    /// `nil` si no se puede reproducir.
    public var playParameters: LibraryPlayParameters? {
        playKind.map { LibraryPlayParameters(id: playID ?? id, kind: $0, isLibrary: playIsLibrary, catalogID: catalogID) }
    }
}

public struct LibraryAlbum: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let artist: String
    public let artwork: LibraryArtwork?
    public let isExplicit: Bool
    public let trackCount: Int?
    public let genre: String?
    /// `2020-01-31` o solo `2020`.
    public let releaseDate: String?
    public let dateAdded: Date?
    public let catalogID: String?
    /// `nil` si no se puede reproducir.
    public let playParameters: LibraryPlayParameters?

    public var releaseYear: Int? { releaseDate.flatMap { Int($0.prefix(4)) } }
}

public struct LibraryArtist: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let catalogID: String?
    public let artwork: LibraryArtwork?
}

public struct LibraryPlaylist: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let description: String?
    /// Quién la firma. Llega con las pistas.
    public let curator: String?
    public let artwork: LibraryArtwork?
    public let canEdit: Bool
    public let dateAdded: Date?
    /// Texto tal como lo da Apple; sirve para comparar, no para enseñar.
    public let lastModified: String?
    public let catalogID: String?
    public let playParameters: LibraryPlayParameters?
    /// Pistas guardadas. `nil`: aún no se han descargado.
    public let trackCount: Int?
}

/// Puesto en una playlist. Una misma canción puede ocupar varios, así que el identificador de la
/// fila es la posición.
public struct LibraryPlaylistTrack: Sendable, Hashable, Identifiable {
    public let position: Int
    public let song: LibrarySong
    public var id: Int { position }
}

/// Elemento de la barra lateral.
public enum LibraryPlaylistNode: Sendable, Hashable, Identifiable {
    case playlist(LibraryPlaylist)
    case folder(id: String, name: String, children: [LibraryPlaylistNode])

    public var id: String {
        switch self {
        case .playlist(let playlist): playlist.id
        case .folder(let id, _, _): id
        }
    }

    public var name: String {
        switch self {
        case .playlist(let playlist): playlist.name
        case .folder(_, let name, _): name
        }
    }
}

// MARK: - Órdenes e índice

public enum LibrarySongOrder: Sendable, Hashable, CaseIterable {
    case title
    /// Artista, álbum, disco y pista.
    case artist
    /// Álbum, disco y pista.
    case album
    /// La más reciente primero.
    case dateAdded
    /// La más corta primero.
    case duration
}

public enum LibraryAlbumOrder: Sendable, Hashable, CaseIterable {
    case title
    /// Artista y título.
    case artist
    /// El más reciente primero.
    case dateAdded
}

/// Lista de la que se piden el total o las letras.
public enum LibraryList: Sendable, Hashable {
    case songs(LibrarySongOrder)
    case albums(LibraryAlbumOrder)
    case artists
}

/// Letra del índice lateral.
public struct LibrarySection: Sendable, Hashable, Identifiable {
    /// `A`…`Z`, o `#` para números, símbolos y otros alfabetos, que van al final.
    public let letter: String
    /// Posición en la lista de la primera fila con esa letra.
    public let offset: Int
    public let count: Int
    public var id: String { letter }
}

public struct LibrarySearchResults: Sendable, Hashable {
    public var songs: [LibrarySong] = []
    public var albums: [LibraryAlbum] = []
    public var artists: [LibraryArtist] = []
    public var playlists: [LibraryPlaylist] = []
    public var isEmpty: Bool { songs.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty }
}
