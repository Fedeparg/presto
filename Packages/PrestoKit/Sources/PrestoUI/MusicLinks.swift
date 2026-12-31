import Foundation

/// Adónde se puede ir desde una canción, un álbum o una playlist, y su dirección en Apple Music.
public struct MusicLinks: Hashable, Sendable {
    /// De qué puede partir una emisora de Apple Music, con su número de catálogo.
    public enum StationSeed: Hashable, Sendable { case song(String), artist(String) }

    /// El álbum de una canción.
    public var album: Route?
    /// Quién la firma, por orden.
    public var artists: [ArtistLink]
    /// Su página en `music.apple.com`, para compartirla. `nil` si no está en el catálogo.
    public var address: URL?
    /// Lo que falta se le puede preguntar a Apple con `PageSource.findLinks`.
    public var canFindMore: Bool
    /// De qué se puede hacer una emisora. `nil` si no se puede.
    public var station: StationSeed?

    public init(album: Route? = nil, artists: [ArtistLink] = [], address: URL? = nil, canFindMore: Bool = false, station: StationSeed? = nil) {
        self.album = album
        self.artists = artists
        self.address = address
        self.canFindMore = canFindMore
        self.station = station
    }
}
