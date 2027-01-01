import Foundation

/// Adónde se puede ir desde una canción, un álbum o una playlist, y su dirección en Apple Music.
public struct MusicLinks: Hashable, Sendable {
    /// De qué puede partir una emisora de Apple Music, con su número de catálogo.
    public enum StationSeed: Hashable, Sendable { case song(String), artist(String) }

    /// El álbum de una canción.
    public var album: Route?
    /// El álbum en la biblioteca, si está: el suyo o el de la canción.
    public var libraryAlbum: Route?
    /// La página del catálogo de lo que está en la biblioteca: la suya o la del álbum de la canción.
    public var catalogPage: Route?
    /// El artista de una canción que está en la biblioteca, en su página de la biblioteca.
    public var libraryArtist: Route?
    /// Las playlists de la biblioteca en las que está una canción, de las que ya se han descargado las canciones.
    public var playlists: [LibraryPlaylistChoice]
    /// Quién la firma, por orden.
    public var artists: [ArtistLink]
    /// Su página en `music.apple.com`, para compartirla. `nil` si no está en el catálogo.
    public var address: URL?
    /// Lo que falta se le puede preguntar a Apple con `PageSource.findLinks`.
    public var canFindMore: Bool
    /// De qué se puede hacer una emisora. `nil` si no se puede.
    public var station: StationSeed?

    public init(album: Route? = nil, artists: [ArtistLink] = [], address: URL? = nil, canFindMore: Bool = false, station: StationSeed? = nil, libraryAlbum: Route? = nil, catalogPage: Route? = nil, libraryArtist: Route? = nil, playlists: [LibraryPlaylistChoice] = []) {
        self.album = album
        self.artists = artists
        self.address = address
        self.canFindMore = canFindMore
        self.station = station
        self.libraryAlbum = libraryAlbum
        self.catalogPage = catalogPage
        self.libraryArtist = libraryArtist
        self.playlists = playlists
    }
}
