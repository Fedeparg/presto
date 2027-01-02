import Foundation

/// Tipo de recurso de la API. No es una enumeración cerrada: Apple añade tipos nuevos.
public struct ResourceType: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let songs = Self(rawValue: "songs")
    public static let albums = Self(rawValue: "albums")
    public static let artists = Self(rawValue: "artists")
    public static let playlists = Self(rawValue: "playlists")
    public static let stations = Self(rawValue: "stations")
    public static let musicVideos = Self(rawValue: "music-videos")
    public static let curators = Self(rawValue: "curators")
    public static let appleCurators = Self(rawValue: "apple-curators")
    public static let librarySongs = Self(rawValue: "library-songs")
    public static let libraryAlbums = Self(rawValue: "library-albums")
    public static let libraryArtists = Self(rawValue: "library-artists")
    public static let libraryPlaylists = Self(rawValue: "library-playlists")
    public static let libraryPlaylistFolders = Self(rawValue: "library-playlist-folders")
    public static let libraryMusicVideos = Self(rawValue: "library-music-videos")
    /// Vídeos subidos por artistas. Llegan como `MusicVideo`.
    public static let uploadedVideos = Self(rawValue: "uploaded-videos")
    public static let editorialItems = Self(rawValue: "editorial-items")
    public static let editorialElements = Self(rawValue: "editorial-elements")
    public static let groupings = Self(rawValue: "groupings")
    public static let multirooms = Self(rawValue: "multirooms")
    public static let rooms = Self(rawValue: "rooms")
    public static let personalRecommendation = Self(rawValue: "personal-recommendation")
    public static let concerts = Self(rawValue: "concerts")
    public static let venues = Self(rawValue: "venues")

    public var isLibrary: Bool { rawValue.hasPrefix("library-") }
}

/// Página de resultados. También es la forma que tienen las relaciones (`tracks`, `artists`…).
public struct Page<Element: Decodable & Sendable>: Decodable, Sendable {
    public let data: [Element]
    /// Ruta de la página siguiente. Para pedirla, `APIRequest.next(after:)`.
    public let next: String?
    /// Total de elementos en el servidor, si lo dice.
    public let total: Int?
    /// Elementos descartados por no poder decodificarse.
    public let droppedCount: Int

    public init(data: [Element], next: String? = nil, total: Int? = nil) {
        self.data = data
        self.next = next
        self.total = total
        droppedCount = 0
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        let list = try container.decode(LossyArray<Element>.self, forKey: "data")
        data = list.elements
        droppedCount = list.dropped
        let fields = Fields(container: container)
        next = fields("next")
        total = fields.nested("meta")("total")
    }
}

extension Page: Equatable where Element: Equatable {}
extension Page: Hashable where Element: Hashable {}

/// Sección de la página de un artista, un álbum o una playlist (`views`): canciones más
/// populares, sencillos… Las claves conocidas están en `ViewName`. Para pedir lo que falta,
/// `APIRequest.next(within:)` con `page`.
public struct ResourceView: Decodable, Sendable, Hashable {
    public let title: String?
    public let page: Page<Resource>

    public init(from decoder: any Decoder) throws {
        page = try Page(from: decoder)
        title = Fields(container: try decoder.container(keyedBy: JSONKey.self)).nested("attributes").text("title")
    }
}

/// Vistas conocidas, tal como las nombra la API.
public enum ViewName {
    // Artista
    public static let topSongs = "top-songs"
    public static let latestRelease = "latest-release"
    /// Lo que Apple prefiere destacar en lugar del último lanzamiento: un álbum o una playlist.
    public static let featuredRelease = "featured-release"
    public static let fullAlbums = "full-albums"
    public static let singles = "singles"
    public static let playlists = "playlists"
    public static let topMusicVideos = "top-music-videos"
    public static let appearsOnAlbums = "appears-on-albums"
    public static let similarArtists = "similar-artists"
    // Álbum
    public static let moreByArtist = "more-by-artist"
    public static let youMightAlsoLike = "you-might-also-like"
    public static let otherVersions = "other-versions"
    public static let appearsOn = "appears-on"
    public static let relatedVideos = "related-videos"
    // Playlist
    public static let featuredArtists = "featured-artists"
    public static let moreByCurator = "more-by-curator"
}

// MARK: - Atributos compartidos

public struct Artwork: Decodable, Sendable, Hashable {
    /// Plantilla con `{w}` y `{h}`. Algunas carátulas de playlists de la biblioteca llegan
    /// como URL fija, sin huecos.
    public let urlTemplate: String
    public let width: Int?
    public let height: Int?
    /// Colores en hexadecimal sin almohadilla. Los recursos de la biblioteca no los traen.
    public let bgColor: String?
    public let textColor1: String?
    public let textColor2: String?

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        urlTemplate = try container.decode(String.self, forKey: "url")
        let fields = Fields(container: container)
        width = fields("width")
        height = fields("height")
        bgColor = fields.text("bgColor")
        textColor1 = fields.text("textColor1")
        textColor2 = fields.text("textColor2")
    }

    /// URL de la imagen al tamaño pedido, en píxeles.
    public func url(width: Int, height: Int) -> URL? {
        URL(string: urlTemplate
            .replacingOccurrences(of: "{w}", with: String(width))
            .replacingOccurrences(of: "{h}", with: String(height))
            .replacingOccurrences(of: "{c}", with: "bb")
            .replacingOccurrences(of: "{f}", with: "jpg"))
    }
}

/// Lo que hace falta para reproducir. Es `Codable` y conserva todos los campos vistos porque
/// MusicKit construye sus elementos a partir de este mismo JSON.
public struct PlayParams: Codable, Sendable, Hashable {
    public let id: String
    /// `song`, `album`, `playlist`, `radioStation`…
    public let kind: String
    public let isLibrary: Bool?
    /// Identificador de catálogo de una canción de la biblioteca.
    public let catalogId: String?
    /// Identificador de catálogo de una playlist de la biblioteca.
    public let globalId: String?
    public let versionHash: String?
    public let reporting: Bool?
    public let reportingId: String?
    /// Solo emisoras: `tracks` o `stream`.
    public let format: String?
    public let stationHash: String?
    public let hasDrm: Bool?
    public let mediaType: Int?
}

/// Textos editoriales. Sirve para `editorialNotes` y para `description`.
public struct EditorialNotes: Decodable, Sendable, Hashable {
    public let name: String?
    public let tagline: String?
    public let short: String?
    public let standard: String?

    public init(from decoder: any Decoder) throws {
        let fields = Fields(container: try decoder.container(keyedBy: JSONKey.self))
        name = fields.text("name")
        tagline = fields.text("tagline")
        short = fields.text("short")
        standard = fields.text("standard")
    }
}

public enum ContentRating: String, Decodable, Sendable, Hashable {
    case explicit, clean
}

/// Conversión de las fechas de la API. Los modelos guardan el texto: interpretarlo al
/// decodificar costaría tiempo en listas largas para un dato que casi nunca se usa.
public enum APIDate {
    /// Fecha y hora (`dateAdded`, `lastModifiedDate`): `2024-05-01T10:20:30Z`.
    public static func timestamp(_ text: String) -> Date? { try? Date(text, strategy: .iso8601) }

    /// Año de `releaseDate`, que puede ser `2024-05-01` o solo `2024`.
    public static func year(_ text: String) -> Int? { Int(text.prefix(4)) }
}

// MARK: - Recursos

/// Cualquier recurso. Un tipo desconocido se conserva como `.unknown`.
public enum Resource: Decodable, Sendable, Hashable, Identifiable {
    case song(Song)
    case album(Album)
    case artist(Artist)
    case playlist(Playlist)
    case playlistFolder(PlaylistFolder)
    case station(Station)
    case musicVideo(MusicVideo)
    case curator(Curator)
    case recommendation(Recommendation)
    case editorialItem(EditorialItem)
    case unknown(id: String, type: ResourceType)

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        let type = ResourceType(rawValue: try container.decode(String.self, forKey: "type"))
        switch type {
        case .songs, .librarySongs: self = .song(try Song(from: decoder))
        case .albums, .libraryAlbums: self = .album(try Album(from: decoder))
        case .artists, .libraryArtists: self = .artist(try Artist(from: decoder))
        case .playlists, .libraryPlaylists: self = .playlist(try Playlist(from: decoder))
        case .libraryPlaylistFolders: self = .playlistFolder(try PlaylistFolder(from: decoder))
        case .stations: self = .station(try Station(from: decoder))
        case .musicVideos, .libraryMusicVideos, .uploadedVideos: self = .musicVideo(try MusicVideo(from: decoder))
        case .curators, .appleCurators: self = .curator(try Curator(from: decoder))
        case .personalRecommendation: self = .recommendation(try Recommendation(from: decoder))
        case .editorialItems: self = .editorialItem(try EditorialItem(from: decoder))
        default: self = .unknown(id: try container.decode(String.self, forKey: "id"), type: type)
        }
    }

    public var id: String {
        switch self {
        case .song(let value): value.id
        case .album(let value): value.id
        case .artist(let value): value.id
        case .playlist(let value): value.id
        case .playlistFolder(let value): value.id
        case .station(let value): value.id
        case .musicVideo(let value): value.id
        case .curator(let value): value.id
        case .recommendation(let value): value.id
        case .editorialItem(let value): value.id
        case .unknown(let id, _): id
        }
    }

    public var type: ResourceType {
        switch self {
        case .song(let value): value.type
        case .album(let value): value.type
        case .artist(let value): value.type
        case .playlist(let value): value.type
        case .playlistFolder: .libraryPlaylistFolders
        case .station: .stations
        case .musicVideo(let value): value.type
        case .curator(let value): value.type
        case .recommendation: .personalRecommendation
        case .editorialItem: .editorialItems
        case .unknown(_, let type): type
        }
    }

    public var name: String? {
        switch self {
        case .song(let value): value.name
        case .album(let value): value.name
        case .artist(let value): value.name
        case .playlist(let value): value.name
        case .playlistFolder(let value): value.name
        case .station(let value): value.name
        case .musicVideo(let value): value.name
        case .curator(let value): value.name
        case .recommendation(let value): value.title
        case .editorialItem(let value): value.name
        case .unknown: nil
        }
    }

    public var artwork: Artwork? {
        switch self {
        case .song(let value): value.artwork
        case .album(let value): value.artwork
        case .artist(let value): value.artwork
        case .playlist(let value): value.artwork
        case .station(let value): value.artwork
        case .musicVideo(let value): value.artwork
        case .curator(let value): value.artwork
        case .editorialItem(let value): value.artwork
        case .playlistFolder, .recommendation, .unknown: nil
        }
    }
}

/// Canción del catálogo o de la biblioteca.
///
/// En este y en los demás recursos, `isReference` indica que la API solo mandó el
/// identificador: los textos obligatorios están vacíos y hay que pedir el recurso aparte.
public struct Song: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let type: ResourceType
    public let isReference: Bool
    public let name: String
    public let artistName: String
    public let albumName: String?
    public let albumArtistName: String?
    public let composerName: String?
    public let artwork: Artwork?
    public let durationInMillis: Int?
    public let trackNumber: Int?
    public let discNumber: Int?
    public let contentRating: ContentRating?
    public let playParams: PlayParams?
    public let releaseDate: String?
    public let dateAdded: String?
    public let genreNames: [String]
    /// `nil` si la respuesta no lo dice, que no es lo mismo que no tenerla.
    public let hasLyrics: Bool?
    public let isrc: String?
    public let url: String?
    /// How much it is played next to the rest of its album, from 0 to 1. Only comes with the songs of an album, and only
    /// if the request asks for it.
    public let popularity: Double?
    public let albums: Page<Album>?
    public let artists: Page<Artist>?
    public let catalog: Page<Song>?

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.songs, .librarySongs])
        let attributes = resource.attributes
        id = resource.id
        type = resource.type
        isReference = resource.isReference
        name = attributes("name") ?? ""
        artistName = attributes("artistName") ?? ""
        albumName = attributes.text("albumName")
        albumArtistName = attributes.text("albumArtistName")
        composerName = attributes.text("composerName")
        artwork = attributes("artwork")
        durationInMillis = attributes("durationInMillis")
        trackNumber = attributes("trackNumber")
        discNumber = attributes("discNumber")
        contentRating = attributes("contentRating")
        playParams = attributes("playParams")
        releaseDate = attributes.text("releaseDate")
        dateAdded = attributes.text("dateAdded")
        genreNames = attributes("genreNames") ?? []
        hasLyrics = attributes("hasLyrics")
        isrc = attributes.text("isrc")
        url = attributes.text("url")
        popularity = resource.meta("popularity")
        albums = resource.relationships("albums")
        artists = resource.relationships("artists")
        catalog = resource.relationships("catalog")
    }

    /// Identificador de catálogo, venga la canción de donde venga.
    public var catalogID: String? { type.isLibrary ? playParams?.catalogId ?? catalog?.data.first?.id : id }
}

public struct Album: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let type: ResourceType
    public let isReference: Bool
    public let name: String
    public let artistName: String
    public let artwork: Artwork?
    public let trackCount: Int?
    public let contentRating: ContentRating?
    public let playParams: PlayParams?
    public let releaseDate: String?
    public let dateAdded: String?
    public let genreNames: [String]
    public let editorialNotes: EditorialNotes?
    public let copyright: String?
    public let recordLabel: String?
    /// Código de barras. Solo llega con el álbum entero, no en las listas.
    public let upc: String?
    /// `lossless`, `hi-res-lossless`, `atmos`, `spatial`, `lossy-stereo`. Igual que `upc`.
    public let audioTraits: [String]
    public let isSingle: Bool
    public let isCompilation: Bool
    public let isPrerelease: Bool
    public let url: String?
    public let tracks: Page<Resource>?
    public let artists: Page<Artist>?
    public let catalog: Page<Album>?
    public let views: [String: ResourceView]
    /// Claves de `views` en el orden que recomienda Apple. Incluye las que llegan vacías.
    public let viewOrder: [String]

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.albums, .libraryAlbums])
        let attributes = resource.attributes
        id = resource.id
        type = resource.type
        isReference = resource.isReference
        name = attributes("name") ?? ""
        artistName = attributes("artistName") ?? ""
        artwork = attributes("artwork")
        trackCount = attributes("trackCount")
        contentRating = attributes("contentRating")
        playParams = attributes("playParams")
        releaseDate = attributes.text("releaseDate")
        dateAdded = attributes.text("dateAdded")
        genreNames = attributes("genreNames") ?? []
        editorialNotes = attributes("editorialNotes")
        copyright = attributes.text("copyright")
        recordLabel = attributes.text("recordLabel")
        upc = attributes.text("upc")
        audioTraits = attributes("audioTraits") ?? []
        isSingle = attributes.flag("isSingle")
        isCompilation = attributes.flag("isCompilation")
        isPrerelease = attributes.flag("isPrerelease")
        url = attributes.text("url")
        tracks = resource.relationships("tracks")
        artists = resource.relationships("artists")
        catalog = resource.relationships("catalog")
        views = resource.resourceViews()
        viewOrder = resource.viewOrder
    }
}

/// Artista. Los de la biblioteca solo traen el nombre: la foto está en `catalog`, si se pide.
public struct Artist: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let type: ResourceType
    public let isReference: Bool
    public let name: String
    public let artwork: Artwork?
    /// Foto apaisada para la cabecera. Solo llega si la petición la pide, y no todos la tienen.
    public let wideArtwork: Artwork?
    public let genreNames: [String]
    public let editorialNotes: EditorialNotes?
    public let url: String?
    /// Fuera de una petición de artista suelen ser referencias sin atributos.
    public let albums: Page<Album>?
    public let catalog: Page<Artist>?
    /// Lo que reproduce el botón de su página: la emisora con canciones suyas (`ra.a-<id>`, de clase
    /// `artistOnly`). Solo llega si se pide; no está en la documentación de Apple.
    public let playableContent: Page<Resource>?
    /// Su emisora. Esta sí está documentada, y también hay que pedirla.
    public let station: Page<Resource>?
    public let views: [String: ResourceView]
    /// Claves de `views` en el orden que recomienda Apple. Incluye las que llegan vacías.
    public let viewOrder: [String]

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.artists, .libraryArtists])
        let attributes = resource.attributes
        id = resource.id
        type = resource.type
        isReference = resource.isReference
        name = attributes("name") ?? ""
        artwork = attributes("artwork")
        wideArtwork = attributes.editorialArtwork(["subscriptionHero", "bannerUber", "storeFlowcase", "superHeroWide", "centeredFullscreenBackground"])
        genreNames = attributes("genreNames") ?? []
        editorialNotes = attributes("editorialNotes")
        url = attributes.text("url")
        albums = resource.relationships("albums")
        catalog = resource.relationships("catalog")
        playableContent = resource.relationships("default-playable-content")
        station = resource.relationships("station")
        views = resource.resourceViews()
        viewOrder = resource.viewOrder
    }
}

public struct Playlist: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let type: ResourceType
    public let isReference: Bool
    public let name: String
    public let curatorName: String?
    public let description: EditorialNotes?
    public let editorialNotes: EditorialNotes?
    /// «Night Tram, Kobo Lane and more». Solo si la petición lo pide (`extend[playlists]`).
    public let artistNames: String?
    /// Las playlists vacías de la biblioteca no tienen carátula.
    public let artwork: Artwork?
    public let playParams: PlayParams?
    public let playlistType: String?
    public let lastModifiedDate: String?
    public let dateAdded: String?
    public let isChart: Bool
    public let isPublic: Bool
    public let canEdit: Bool
    public let canDelete: Bool
    public let hasCatalog: Bool
    public let hasCollaboration: Bool
    /// Total de canciones. Solo llega si la petición lo pide.
    public let trackCount: Int?
    /// Marcas de Apple. Solo llegan si la petición las pide (`extend`).
    public let tags: [String]
    public let url: String?
    /// Canciones y vídeos. En playlists largas solo llega la primera página.
    public let tracks: Page<Resource>?
    public let curator: Page<Curator>?
    public let catalog: Page<Playlist>?
    public let views: [String: ResourceView]
    /// Claves de `views` en el orden que recomienda Apple. Incluye las que llegan vacías.
    public let viewOrder: [String]

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.playlists, .libraryPlaylists])
        let attributes = resource.attributes
        id = resource.id
        type = resource.type
        isReference = resource.isReference
        name = attributes("name") ?? ""
        curatorName = attributes.text("curatorName")
        description = attributes("description")
        editorialNotes = attributes("editorialNotes") ?? attributes("plainEditorialNotes")
        artistNames = attributes.text("artistNames")
        artwork = attributes("artwork")
        playParams = attributes("playParams")
        playlistType = attributes.text("playlistType")
        lastModifiedDate = attributes.text("lastModifiedDate")
        dateAdded = attributes.text("dateAdded")
        isChart = attributes.flag("isChart")
        isPublic = attributes.flag("isPublic")
        canEdit = attributes.flag("canEdit")
        canDelete = attributes.flag("canDelete")
        hasCatalog = attributes.flag("hasCatalog")
        hasCollaboration = attributes.flag("hasCollaboration")
        tags = attributes("tags") ?? []
        trackCount = attributes("trackCount")
        url = attributes.text("url")
        tracks = resource.relationships("tracks")
        curator = resource.relationships("curator")
        catalog = resource.relationships("catalog")
        views = resource.resourceViews()
        viewOrder = resource.viewOrder
    }

    /// «Canciones favoritas», la que Apple llena sola con lo que se marca con la estrella.
    public var isFavorites: Bool { tags.contains("favorited") }
}

/// Carpeta de playlists de la biblioteca. Su contenido se pide con `libraryPlaylistFolderChildren`.
public struct PlaylistFolder: Decodable, Sendable, Hashable, Identifiable {
    /// La carpeta que contiene todo lo demás: lo que está en ella se ve suelto.
    public static let rootID = "p.playlistsroot"

    public let id: String
    public let name: String
    public let dateAdded: String?

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.libraryPlaylistFolders])
        id = resource.id
        name = resource.attributes("name") ?? ""
        dateAdded = resource.attributes.text("dateAdded")
    }
}

public struct Station: Decodable, Sendable, Hashable, Identifiable {
    /// Qué suena al ponerla.
    public enum Playback: Sendable, Hashable {
        /// Emisión en directo, de Apple o de una emisora externa: sin cola ni posición.
        case live
        /// Programa ya emitido, con principio y fin.
        case episode
        /// Cola de canciones que Apple va eligiendo.
        case songs
        case unknown
    }

    public let id: String
    public let isReference: Bool
    public let name: String
    public let artwork: Artwork?
    public let isLive: Bool
    /// `streaming`, `editorial`, `artistSeeded`, `songSeeded`, `user`… No llega en todas las
    /// peticiones: para saber cómo se reproduce, `playback`.
    public let kind: String?
    /// `Episode`, `Shoutcast`… Solo en algunas emisiones.
    public let streamingRadioSubType: String?
    /// Duración de un episodio.
    public let durationInMillis: Int?
    public let mediaKind: String?
    public let stationProviderName: String?
    public let requiresSubscription: Bool
    public let contentRating: ContentRating?
    public let editorialNotes: EditorialNotes?
    public let playParams: PlayParams?
    public let url: String?
    /// Cuándo se emite, si es algo con hora: un concierto, una fiesta de fin de año. Las emisoras que están
    /// siempre en antena no lo traen, y solo llega si la petición lo pide (`extend[stations]`).
    public let airing: DateInterval?

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.stations])
        let attributes = resource.attributes
        id = resource.id
        isReference = resource.isReference
        name = attributes("name") ?? ""
        artwork = attributes("artwork")
        isLive = attributes.flag("isLive")
        kind = attributes.text("kind")
        streamingRadioSubType = attributes.text("streamingRadioSubType")
        durationInMillis = attributes("durationInMillis")
        mediaKind = attributes.text("mediaKind")
        stationProviderName = attributes.text("stationProviderName")
        requiresSubscription = attributes.flag("requiresSubscription")
        contentRating = attributes("contentRating")
        editorialNotes = attributes("editorialNotes") ?? attributes("plainEditorialNotes")
        playParams = attributes("playParams")
        url = attributes.text("url")
        airing = attributes.flag("supportsAirTimeUpdates") ? Self.interval(resource.meta.nested("inflectionPoints")) ?? Self.interval(attributes.nested("airTime")) : nil
    }

    private static func interval(_ fields: Fields) -> DateInterval? {
        guard let start = fields.text("start").flatMap(APIDate.timestamp), let end = fields.text("end").flatMap(APIDate.timestamp), start < end else { return nil }
        return DateInterval(start: start, end: end)
    }

    public var playback: Playback {
        switch playParams?.format {
        case "tracks": .songs
        case "stream": isLive ? .live : .episode
        default: isLive ? .live : .unknown
        }
    }

    /// Emite vídeo. No todas las peticiones traen `mediaKind`; `mediaType` va con los parámetros de reproducción.
    public var isVideo: Bool { mediaKind == "video" || playParams?.mediaType == 1 }

    /// Emisora personal del usuario.
    public var isPersonal: Bool { kind == "user" || id.hasPrefix("ra.u-") }
}

/// Vídeo musical, o vídeo subido por un artista (`type == .uploadedVideos`), que no es del
/// catálogo de vídeos musicales y tiene otro `kind` en `playParams`.
public struct MusicVideo: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let type: ResourceType
    public let isReference: Bool
    public let name: String
    public let artistName: String
    public let albumName: String?
    public let artwork: Artwork?
    public let durationInMillis: Int?
    public let trackNumber: Int?
    public let discNumber: Int?
    public let contentRating: ContentRating?
    public let playParams: PlayParams?
    public let releaseDate: String?
    public let dateAdded: String?
    public let genreNames: [String]
    public let url: String?
    /// Like `Song.popularity`: how much it is played next to the rest of its album, from 0 to 1. Only comes with the songs of an album, and only
    /// if the request asks for it.
    public let popularity: Double?
    public let albums: Page<Album>?
    public let artists: Page<Artist>?
    /// El mismo vídeo en el catálogo, con su carátula apaisada.
    public let catalog: Page<MusicVideo>?

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.musicVideos, .libraryMusicVideos, .uploadedVideos])
        let attributes = resource.attributes
        id = resource.id
        type = resource.type
        isReference = resource.isReference
        name = attributes("name") ?? ""
        artistName = attributes("artistName") ?? ""
        albumName = attributes.text("albumName")
        artwork = attributes("artwork")
        durationInMillis = attributes("durationInMillis") ?? attributes("durationInMilliseconds")
        trackNumber = attributes("trackNumber")
        discNumber = attributes("discNumber")
        contentRating = attributes("contentRating")
        playParams = attributes("playParams")
        releaseDate = attributes.text("releaseDate")
        dateAdded = attributes.text("dateAdded")
        genreNames = attributes("genreNames") ?? []
        url = attributes.text("url")
        popularity = resource.meta("popularity")
        albums = resource.relationships("albums")
        artists = resource.relationships("artists")
        catalog = resource.relationships("catalog")
    }
}

/// Curador de playlists, de Apple o de terceros. Los de Apple son también las categorías de la
/// búsqueda (`kind` = `Genre`; se enseña `shortName`) y los programas de radio (`Show`).
public struct Curator: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let type: ResourceType
    public let isReference: Bool
    public let name: String
    public let shortName: String?
    public let kind: String?
    public let artwork: Artwork?
    public let editorialNotes: EditorialNotes?
    public let url: String?
    /// Estanterías de su página. Solo llegan con `APIRequest.curatorPage(id:)`.
    public let grouping: Page<EditorialPage>?

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.curators, .appleCurators])
        let attributes = resource.attributes
        id = resource.id
        type = resource.type
        isReference = resource.isReference
        name = attributes("name") ?? ""
        shortName = attributes.text("shortName")
        kind = attributes.text("kind")
        artwork = attributes("artwork")
        editorialNotes = attributes("editorialNotes")
        url = attributes.text("url")
        grouping = resource.relationships("grouping")
    }
}

/// Cómo presenta Apple un recurso en una fila destacada de Inicio.
public struct RecommendationPlacement: Decodable, Sendable, Hashable {
    /// Imagen vertical hecha para la tarjeta, y su frase.
    public struct Card: Decodable, Sendable, Hashable {
        public let artwork: Artwork?
        public let notes: EditorialNotes?

        public init(from decoder: any Decoder) throws {
            let fields = Fields(container: try decoder.container(keyedBy: JSONKey.self))
            artwork = fields.editorialArtwork(["superHeroTall"])
            notes = fields("plainEditorialNotes")
        }
    }

    public let id: String
    /// Por qué está ahí: «Made for You», «New Release», «Featuring Kobo Lane».
    public let reason: String?
    public let card: Card?

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder)
        id = resource.id
        reason = resource.meta.nested("reason").text("stringForDisplay")
        // `meta` dice qué tarjeta toca. A veces nombra una que no viene, y entonces la que haya.
        let cards = resource.attributes.nested("plainEditorialCard")
        let wanted = resource.meta.text("editorialCard").flatMap(JSONKey.init(stringValue:))
        card = wanted.flatMap { cards($0) } ?? cards.keys.min { $0.stringValue < $1.stringValue }.flatMap { cards($0) }
    }
}

/// Fila de Inicio.
public struct Recommendation: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String?
    /// Título sin el nombre propio que lo acompaña, cuando Apple lo separa.
    public let titleWithoutName: String?
    /// `music-recommendations`, `recently-played`…
    public let kind: String?
    /// Estilo de la fila en la app de Apple: `MusicCoverShelf`, `MusicNotesHeroShelf`…
    public let displayKind: String?
    /// Las tarjetas dicen encima por qué están ahí (`RecommendationPlacement.reason`).
    public let showsReasons: Bool
    /// Por identificador del recurso. Vacío en las filas corrientes, que no lo enseñan.
    public let placements: [String: RecommendationPlacement]
    public let hasSeeAll: Bool
    public let isGroupRecommendation: Bool
    public let resourceTypes: [ResourceType]
    public let nextUpdateDate: String?
    public let contents: Page<Resource>?

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder, accepting: [.personalRecommendation])
        let attributes = resource.attributes
        id = resource.id
        title = attributes.nested("title").text("stringForDisplay")
        titleWithoutName = attributes.nested("titleWithoutName").text("stringForDisplay")
        kind = attributes.text("kind")
        let display = attributes.nested("display")
        displayKind = display.text("kind")
        showsReasons = display("decorations", as: [String].self)?.contains("explanation") == true
        hasSeeAll = attributes.flag("hasSeeAll")
        isGroupRecommendation = attributes.flag("isGroupRecommendation")
        resourceTypes = (attributes("resourceTypes", as: [String].self) ?? []).map(ResourceType.init(rawValue:))
        nextUpdateDate = attributes.text("nextUpdateDate")
        contents = resource.relationships("contents")
        let placed = Self.isHighlighted(displayKind) ? resource.relationships.nested("contents")("data", as: LossyArray<RecommendationPlacement>.self)?.elements : nil
        placements = Dictionary((placed ?? []).map { ($0.id, $0) }) { first, _ in first }
    }

    /// Fila de tarjetas grandes: «Recomendaciones» y las playlists hechas para el usuario.
    public var isHighlighted: Bool { Self.isHighlighted(displayKind) }
    /// Una sola cosa, a lo grande: el mix de un DJ o un estreno. No trae título.
    public var isSingleHighlight: Bool { displayKind == "MusicSuperHeroShelf" }
    private static func isHighlighted(_ kind: String?) -> Bool { kind == "MusicNotesHeroShelf" || kind == "MusicSuperHeroShelf" }

    /// Secciones con título propio que hay dentro de algunas filas al pedir «Ver todo». Vacío en
    /// una fila normal, donde `contents` trae los recursos directamente.
    public var sections: [Recommendation] {
        (contents?.data ?? []).compactMap { if case .recommendation(let section) = $0 { section } else { nil } }
    }
}

public struct Storefront: Decodable, Sendable, Hashable, Identifiable {
    /// Código de país en minúsculas, p. ej. `es`.
    public let id: String
    public let name: String?
    public let defaultLanguageTag: String?
    public let supportedLanguageTags: [String]

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder)
        id = resource.id
        name = resource.attributes.text("name")
        defaultLanguageTag = resource.attributes.text("defaultLanguageTag")
        supportedLanguageTags = resource.attributes("supportedLanguageTags") ?? []
    }
}

// MARK: - Respuestas que no son una página

/// Resultados de búsqueda, del catálogo o de la biblioteca, en el orden que recomienda Apple.
public struct SearchResults: Decodable, Sendable, Hashable {
    public struct Section: Sendable, Hashable, Identifiable {
        /// Tipo de los resultados, o `topResults`.
        public let id: String
        public let page: Page<Resource>
    }

    public let sections: [Section]

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        let results = Fields(container: try container.nestedContainer(keyedBy: JSONKey.self, forKey: "results"))
        let order: [String] = Fields(container: container).nested("meta").nested("results")("order") ?? []
        let ranks = Dictionary(zip(order, 0...), uniquingKeysWith: { first, _ in first })
        sections = results.keys
            .compactMap { key in results(key).map { Section(id: key.stringValue, page: $0) } }
            .sorted { (ranks[$0.id] ?? .max, $0.id) < (ranks[$1.id] ?? .max, $1.id) }
    }

    public subscript(type: ResourceType) -> Page<Resource>? { sections.first { $0.id == type.rawValue }?.page }

    /// Mejores resultados mezclados. Solo llega si la petición lo pide.
    public var topResults: Page<Resource>? { sections.first { $0.id == "topResults" }?.page }
}

/// Listas de éxitos, agrupadas por tipo de recurso.
public struct Charts: Decodable, Sendable, Hashable {
    public struct Chart: Decodable, Sendable, Hashable, Identifiable {
        /// Nombre interno, p. ej. `most-played`. Se repite entre tipos.
        public let id: String
        public let name: String
        public let page: Page<Resource>

        public init(from decoder: any Decoder) throws {
            page = try Page(from: decoder)
            let fields = Fields(container: try decoder.container(keyedBy: JSONKey.self))
            id = fields("chart") ?? ""
            name = fields("name") ?? ""
        }
    }

    public let byType: [ResourceType: [Chart]]

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        let results = Fields(container: try container.nestedContainer(keyedBy: JSONKey.self, forKey: "results"))
        byType = results.keys.reduce(into: [:]) { charts, key in
            charts[ResourceType(rawValue: key.stringValue)] = results(key, as: LossyArray<Chart>.self)?.elements
        }
    }

    public subscript(type: ResourceType) -> [Chart] { byType[type] ?? [] }
}

/// Estado de la cuenta.
public struct Account: Decodable, Sendable, Hashable {
    /// `nil` si la respuesta no lo dice.
    public let hasActiveSubscription: Bool?
    public let storefront: String?

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONKey.self)
        let subscription = Fields(container: container).nested("meta").nested("subscription")
        hasActiveSubscription = subscription("active")
        storefront = subscription.text("storefront")
    }
}

/// Perfil del usuario en Apple Music: el nombre que enseña Música al pie de la barra lateral.
public struct SocialProfile: Decodable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    /// Foto, si ha puesto una.
    public let artwork: Artwork?

    public init(from decoder: any Decoder) throws {
        let resource = try ResourceEnvelope(from: decoder)
        id = resource.id
        name = resource.attributes("name") ?? ""
        artwork = resource.attributes("artwork")
    }
}
