import Foundation

/// Lo que se sabe de una canción, un videoclip, un álbum o una playlist, para «Obtener información».
///
/// Solo lleva lo que ya ha llegado: lo que dice su fila o su tarjeta, lo que guarda la biblioteca y lo que
/// trajo la página de su álbum. Lo que no se sabe se queda en `nil` y no se enseña.
public struct ItemInfo: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable { case song, musicVideo, album, playlist }

    public var id: String
    public var kind: Kind
    public var title: String
    /// Quién lo firma. En una playlist, quién la ha hecho.
    public var artist: String?
    /// Quién ha escrito una canción.
    public var composer: String?
    /// El álbum de una canción.
    public var album: String?
    public var artwork: ArtworkSpec?
    public var trackNumber: Int?
    public var discNumber: Int?
    /// Canciones de un álbum o de una playlist. En una canción, las de su disco: la numeración empieza en cada uno.
    public var trackCount: Int?
    /// Lo que dura una canción, o todas las de un álbum o una playlist.
    public var durationMs: Int?
    public var genre: String?
    /// `2020-01-31` o solo `2020`, como lo da Apple.
    public var releaseDate: String?
    /// La fecha del álbum de una canción, que puede no ser la suya: salió antes como sencillo, o es una recopilación.
    public var albumReleaseDate: String?
    public var recordLabel: String?
    public var copyright: String?
    /// El código de barras de un álbum.
    public var upc: String?
    /// `lossless`, `atmos`…, como los nombra Apple.
    public var audioTraits: [String]
    public var isExplicit: Bool
    public var isSingle: Bool
    public var isCompilation: Bool
    public var dateAdded: Date?
    /// Último cambio de una playlist.
    public var lastModified: Date?
    /// `nil` si no se sabe, igual que `isFavorite`.
    public var isInLibrary: Bool?
    public var isFavorite: Bool?
    /// Su página en Apple Music.
    public var link: URL?

    public init(
        id: String, kind: Kind, title: String, artist: String? = nil, album: String? = nil, artwork: ArtworkSpec? = nil,
        trackNumber: Int? = nil, discNumber: Int? = nil, trackCount: Int? = nil, durationMs: Int? = nil, genre: String? = nil,
        releaseDate: String? = nil, albumReleaseDate: String? = nil, recordLabel: String? = nil, copyright: String? = nil, upc: String? = nil, audioTraits: [String] = [],
        isExplicit: Bool = false, isSingle: Bool = false, isCompilation: Bool = false, dateAdded: Date? = nil, lastModified: Date? = nil,
        isInLibrary: Bool? = nil, isFavorite: Bool? = nil, link: URL? = nil, composer: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.artist = artist
        self.album = album
        self.artwork = artwork
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.trackCount = trackCount
        self.durationMs = durationMs
        self.genre = genre
        self.releaseDate = releaseDate
        self.albumReleaseDate = albumReleaseDate
        self.recordLabel = recordLabel
        self.copyright = copyright
        self.upc = upc
        self.audioTraits = audioTraits
        self.isExplicit = isExplicit
        self.isSingle = isSingle
        self.isCompilation = isCompilation
        self.dateAdded = dateAdded
        self.lastModified = lastModified
        self.isInLibrary = isInLibrary
        self.isFavorite = isFavorite
        self.link = link
        self.composer = composer
    }

    /// Lo que dice de sí la fila o la tarjeta, sin preguntar nada a nadie. `nil` para lo que no tiene
    /// información que enseñar: un artista, una emisora o una tarjeta que lleva a una lista.
    public init?(_ target: LibraryTarget) {
        switch target {
        case .track(let track, _):
            self.init(track)
        case .card(let card):
            if case .track(let track) = card.playable, card.route == nil {
                self.init(track)
                artwork = artwork ?? card.artwork
                return
            }
            if case .video(let item) = card.playable, card.route == nil {
                self.init(id: "video:" + item.id, kind: .musicVideo, title: item.title, artist: item.artist.nonEmpty ?? card.subtitle?.nonEmpty, artwork: card.artwork, isExplicit: card.isExplicit)
                return
            }
            switch card.route {
            case .album:
                self.init(id: "album:" + card.id, kind: .album, title: card.title, artist: card.subtitle?.nonEmpty, artwork: card.artwork, isExplicit: card.isExplicit)
            case .playlist:
                self.init(id: "playlist:" + card.id, kind: .playlist, title: card.title, artist: card.subtitle?.nonEmpty, artwork: card.artwork, isExplicit: card.isExplicit)
            default:
                return nil
            }
        }
    }

    private init(_ track: TrackRow) {
        self.init(
            id: (track.isVideo ? "video:" : "song:") + track.id, kind: track.isVideo ? .musicVideo : .song, title: track.title,
            artist: track.artist.nonEmpty, album: track.album?.nonEmpty, artwork: track.artwork, trackNumber: track.number,
            durationMs: track.durationMs, isExplicit: track.isExplicit
        )
    }
}

extension String {
    /// `nil` si está vacío: un texto vacío no es un dato.
    fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}

extension ItemInfo {
    /// Con lo que añade la página en la que está, si es la suya y ya está pintada: una canción de un álbum
    /// no lleva carátula propia, y el álbum o la playlist que se ve ya tiene contadas sus canciones.
    func adding(_ content: PageContent?, of route: Route, to target: LibraryTarget) -> ItemInfo {
        guard case .detail(let header, let tracks, _) = content else { return self }
        var info = self
        switch target {
        case .track(_, let page) where page == route:
            info.artwork = info.artwork ?? header.artwork
            // Cuántas son no se dice aquí: la página no separa los discos, y en la biblioteca puede no estar entero.
            if route.isAlbum { info.album = info.album ?? header.title.nonEmpty }
        case .card(let card) where card.route == route:
            info.artwork = info.artwork ?? header.artwork
            info.artist = info.artist ?? header.subtitle?.nonEmpty
            // A medio cargar, las que hay no son las que son: el total lo dirá la fuente, si lo tiene guardado.
            if header.hasAllTracks, !tracks.isEmpty {
                info.trackCount = info.trackCount ?? tracks.count
                let known = tracks.compactMap(\.durationMs)
                // Con alguna sin duración, la suma se quedaría corta.
                if known.count == tracks.count { info.durationMs = info.durationMs ?? known.reduce(0, +) }
            }
        default:
            break
        }
        return info
    }

    /// Con lo que el menú de la biblioteca ya sabe de ello: si está en ella y si es favorito.
    func adding(_ library: LibraryMenuState?) -> ItemInfo {
        guard let library else { return self }
        var info = self
        if let membership = library.membership { info.isInLibrary = info.isInLibrary ?? (membership == .canRemove) }
        info.isFavorite = info.isFavorite ?? library.isFavorite
        return info
    }
}
