import Foundation

// Modelos de presentación. La interfaz solo conoce estos tipos: no sabe nada de
// la API de Apple Music ni de la base de datos. AppCore los construye.

/// Carátula tal como la describe Apple: una plantilla de URL con el tamaño por rellenar.
public struct ArtworkSpec: Hashable, Sendable, Codable {
    /// Plantilla con `{w}` y `{h}` (y a veces `{f}` para el formato y `{c}` para el recorte).
    public var urlTemplate: String
    public var width: Int?
    public var height: Int?
    /// Color de fondo en hexadecimal sin almohadilla, p. ej. `1a2b3c`. Se pinta mientras llega la imagen.
    public var backgroundHex: String?

    public init(urlTemplate: String, width: Int? = nil, height: Int? = nil, backgroundHex: String? = nil) {
        self.urlTemplate = urlTemplate
        self.width = width
        self.height = height
        self.backgroundHex = backgroundHex
    }
}

/// Recurso del catálogo cuya carátula puede tener una versión en movimiento. Que la tenga o no se
/// averigua al ir a enseñarla: ver `PageSource.motionVideo(for:)`.
public struct MotionSource: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case album, playlist, artist, station }

    public var kind: Kind
    /// Identificador del catálogo, aunque la página sea de la biblioteca.
    public var id: String
    /// Para una tarjeta con imagen vertical: el vídeo vertical, si lo hay.
    public var isTall = false
    /// Moves only with the video Apple made for a vertical card: one without it stays still, instead of cropping
    /// the video of its page. The large cards of Home, as in Music.
    public var needsTallVideo = false

    public init(kind: Kind, id: String, isTall: Bool = false) {
        self.kind = kind
        self.id = id
        self.isTall = isTall
    }

    /// `nil` para lo que no está en el catálogo o nunca tiene vídeo: las playlists que crea la gente.
    public init?(_ kind: Kind, catalogID: String?) {
        guard let catalogID, !catalogID.isEmpty, !catalogID.hasPrefix("pl.u-") else { return nil }
        self.init(kind: kind, id: catalogID)
    }
}

/// Destino de navegación.
public enum Route: Hashable, Sendable, Codable {
    case search
    case home
    case browse
    case radio
    case recentlyAdded
    case libraryArtists
    case libraryAlbums
    case librarySongs
    case album(id: String, library: Bool)
    case playlist(id: String, library: Bool)
    case artist(id: String, library: Bool)
    case station(id: String)
    /// Página «Ver todo» de una fila.
    case shelf(id: String, title: String)
    /// Todas las playlists de la biblioteca, en rejilla.
    case libraryPlaylists
    /// Lo que el usuario tiene fijado.
    case pins
    case libraryMusicVideos
    /// Las playlists que Apple hace para el usuario y tiene en su biblioteca.
    case madeForYou
    case concert(id: String)
}

/// Lo que suena al pulsar algo que no abre página.
public indirect enum Playable: Hashable, Sendable {
    case track(TrackRow)
    /// `isLive`: emisión en directo, sin cola ni posición.
    case station(id: String, isLive: Bool)
    /// Varias canciones seguidas, empezando por la primera.
    case tracks([TrackRow])
    /// Se abre en su ventana.
    case video(VideoItem)
}

/// Tarjeta con carátula: álbum, playlist, artista, emisora…
public struct MediaCard: Identifiable, Hashable, Sendable {
    public enum Shape: Hashable, Sendable {
        case square, circle
        /// Apaisada, 16:9: un vídeo.
        case wide
    }


    public var id: String
    public var title: String
    public var subtitle: String?
    public var artwork: ArtworkSpec?
    public var shape: Shape
    public var isExplicit: Bool
    /// Adónde lleva el clic. `nil` si la tarjeta no navega.
    public var route: Route?
    /// Lo que suena si es una canción o una emisora.
    public var playable: Playable?
    /// Antetítulo de una tarjeta destacada, p. ej. «PLAYLIST ACTUALIZADA».
    public var badge: String?
    /// De dónde sacar la carátula en movimiento. `nil` si no se anima, como las de los álbumes.
    public var motion: MotionSource?
    /// `false` en una tarjeta grande que no escribe su nombre porque ya está en la imagen, como los mixes
    /// personales. VoiceOver y la ayuda lo dicen siempre.
    public var showsTitle: Bool
    /// Cuándo se emite algo con hora. Mientras dura, la tarjeta grande dice que está en directo (`isLive(at:)`).
    public var airing: DateInterval?
    /// Cuándo y dónde, si es un concierto: su tarjeta es otra (`ConcertCardView`).
    public var concert: ConcertSummary?

    public init(id: String, title: String, subtitle: String? = nil, artwork: ArtworkSpec? = nil, shape: Shape = .square, isExplicit: Bool = false, route: Route? = nil, playable: Playable? = nil, badge: String? = nil, motion: MotionSource? = nil, showsTitle: Bool = true, airing: DateInterval? = nil, concert: ConcertSummary? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.artwork = artwork
        self.shape = shape
        self.isExplicit = isExplicit
        self.route = route
        self.playable = playable
        self.badge = badge
        self.motion = motion
        self.showsTitle = showsTitle
        self.airing = airing
        self.concert = concert
    }

    /// Se está emitiendo. Se mira al dibujar: la página guardada puede ser de antes o de después.
    public func isLive(at date: Date = .now) -> Bool { airing?.contains(date) == true }

    /// Tiene hora y no es esta: ha acabado o no ha empezado, y no se puede poner.
    public func isOffAir(at date: Date = .now) -> Bool { airing != nil && !isLive(at: date) }

    /// Lo que añade a `NowPlaying.trackIDs` quien reproduce esta tarjeta, para que su botón sepa que
    /// lo que suena salió de ella: las canciones de un álbum no llevan el identificador del álbum.
    public var markID: String { "card:" + id }
}

/// Tarjetas con título: en una fila que se desplaza, como las de Inicio, o todas a la vista en una rejilla.
public struct Shelf: Identifiable, Hashable, Sendable {
    public enum Style: Hashable, Sendable {
        case cards, largeCards
        /// Fichas apaisadas con el nombre dentro, en rejilla: las categorías de Buscar.
        case tiles
        /// Fichas bajas, con la imagen a un lado y el texto al otro, en rejilla: los mejores resultados.
        case compact
        /// Conciertos: la foto del artista con el día encima, y la sala y la ciudad debajo.
        case concerts

        /// Todas a la vista, sin desplazarse hacia los lados.
        var isGrid: Bool { self == .tiles || self == .compact }
    }

    public var id: String
    public var title: String
    public var subtitle: String?
    public var style: Style
    public var items: [MediaCard]
    public var seeAll: Route?
    /// Aún no ha llegado: ocupa ya su sitio, vacío, para no mover lo demás cuando llegue.
    public var isLoading: Bool

    public init(id: String, title: String, subtitle: String? = nil, style: Style = .cards, items: [MediaCard], seeAll: Route? = nil, isLoading: Bool = false) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.style = style
        self.items = items
        self.seeAll = seeAll
        self.isLoading = isLoading
    }
}

/// Canción en una lista.
public struct TrackRow: Identifiable, Hashable, Sendable {
    public var id: String
    public var number: Int?
    public var title: String
    public var artist: String
    public var album: String?
    public var durationMs: Int?
    public var artwork: ArtworkSpec?
    public var isExplicit: Bool
    public var isPlayable: Bool
    /// Su álbum y sus artistas, si llegaron con ella. Lo que falte lo sabe `PageSource.links`.
    public var albumRoute: Route?
    public var artists: [ArtistLink]
    /// Es un videoclip: reproducirlo abre la ventana de vídeo, y no entra en la cola.
    public var isVideo: Bool
    /// Cuántas veces ha salido ya esta canción en su lista: en una playlist puede estar repetida, y es lo
    /// único que distingue una de otra. 0 en la primera.
    public var occurrence = 0
    /// Si tiene letra. `nil` si no se sabe.
    public var hasLyrics: Bool?
    /// Su sitio en su álbum, si se sabe: para ordenar por artista o por álbum y para separar los discos.
    public var place: AlbumPlace?
    /// Solo en las de la biblioteca.
    public var genre: String?
    /// One of the most played of its album. Only known in the page of a catalog album; in one of the library, see `FavoriteMarks.isPopular`.
    public var isPopular: Bool

    public init(id: String, number: Int? = nil, title: String, artist: String, album: String? = nil, durationMs: Int? = nil, artwork: ArtworkSpec? = nil, isExplicit: Bool = false, isPlayable: Bool = true, albumRoute: Route? = nil, artists: [ArtistLink] = [], isVideo: Bool = false, hasLyrics: Bool? = nil, place: AlbumPlace? = nil, genre: String? = nil, isPopular: Bool = false) {
        self.id = id
        self.number = number
        self.title = title
        self.artist = artist
        self.album = album
        self.durationMs = durationMs
        self.artwork = artwork
        self.isExplicit = isExplicit
        self.isPlayable = isPlayable
        self.albumRoute = albumRoute
        self.artists = artists
        self.isVideo = isVideo
        self.hasLyrics = hasLyrics
        self.place = place
        self.genre = genre
        self.isPopular = isPopular
    }
}

/// El disco y el número de una canción en su álbum.
public struct AlbumPlace: Hashable, Comparable, Sendable {
    public var disc: Int
    public var track: Int

    public init(disc: Int, track: Int) {
        self.disc = disc
        self.track = track
    }

    /// `nil` si no se sabe el número. Sin disco, es el primero.
    public init?(disc: Int?, track: Int?) {
        guard let track else { return nil }
        self.init(disc: disc ?? 1, track: track)
    }

    public static func < (a: AlbumPlace, b: AlbumPlace) -> Bool { (a.disc, a.track) < (b.disc, b.track) }
}

extension [TrackRow] {
    /// Las mismas filas, con las canciones repetidas numeradas.
    public func countingRepeats() -> [TrackRow] {
        var seen: [TrackRow.ID: Int] = [:]
        seen.reserveCapacity(count)
        return map { row in
            var row = row
            row.occurrence = seen[row.id, default: 0]
            seen[row.id] = row.occurrence + 1
            return row
        }
    }
}

/// Un artista de los que firman un álbum y su página.
public struct ArtistLink: Hashable, Sendable {
    /// Vacío si no se sabe: entonces se anuncia lo que diga la firma.
    public var name: String
    public var route: Route

    public init(name: String, route: Route) {
        self.name = name
        self.route = route
    }
}

/// Cabecera de una página de álbum o playlist.
public struct DetailHeader: Hashable, Sendable {
    public var title: String
    public var subtitle: String?
    /// Los artistas de un álbum: pulsar el nombre de cada uno en el subtítulo lleva a su página.
    /// Vacío: el subtítulo solo es texto.
    public var artists: [ArtistLink]
    /// Línea pequeña bajo el subtítulo, p. ej. «Pop · 2024».
    public var caption: String?
    public var artwork: ArtworkSpec?
    public var description: String?
    /// Pie de la lista, p. ej. «12 canciones, 43 minutos».
    public var footnote: String?
    /// De dónde sacar la carátula en movimiento. `nil` si no puede tenerla.
    public var motion: MotionSource?
    /// `false` si a la lista le faltan canciones, porque aún no han llegado o porque sin red solo hay una parte
    /// guardada: contarlas o sumar lo que duran daría un total falso.
    public var hasAllTracks: Bool

    public init(title: String, subtitle: String? = nil, artists: [ArtistLink] = [], caption: String? = nil, artwork: ArtworkSpec? = nil, description: String? = nil, footnote: String? = nil, motion: MotionSource? = nil, hasAllTracks: Bool = true) {
        self.title = title
        self.subtitle = subtitle
        self.artists = artists
        self.caption = caption
        self.artwork = artwork
        self.description = description
        self.footnote = footnote
        self.motion = motion
        self.hasAllTracks = hasAllTracks
    }
}

/// Cabecera de una página de artista: su nombre sobre su foto.
public struct ArtistHeader: Hashable, Sendable {
    /// Identificador de catálogo, para poder marcarlo como favorito.
    public var id: String?
    public var name: String
    /// Apaisada, o cuadrada que el servidor recorta al hueco. `nil`: el artista no tiene foto.
    public var artwork: ArtworkSpec?
    /// Lo que suena con el botón de reproducir: lo primero que llegue a sonar. Vacío, no hay botón.
    public var playables: [MediaCard]
    /// De dónde sacar la cabecera en movimiento. `nil` si no puede tenerla.
    public var motion: MotionSource?
    /// Lo primero que se ve bajo la cabecera. `nil`: ni lanzamiento ni canciones.
    public var highlights: ArtistHighlights?

    public init(id: String? = nil, name: String, artwork: ArtworkSpec? = nil, playables: [MediaCard] = [], motion: MotionSource? = nil, highlights: ArtistHighlights? = nil) {
        self.id = id
        self.name = name
        self.artwork = artwork
        self.playables = playables
        self.motion = motion
        self.highlights = highlights
    }
}

/// Primer bloque de la página de un artista: un lanzamiento destacado y sus canciones más populares.
public struct ArtistHighlights: Hashable, Sendable {
    public struct Release: Hashable, Sendable {
        /// «Último lanzamiento», «Playlist destacada»…
        public var heading: String
        /// El álbum o la playlist: título, carátula y adónde lleva.
        public var card: MediaCard
        /// Fecha de salida, ya escrita.
        public var date: String?
        /// «16 canciones», o la frase que describe una playlist.
        public var detail: String?

        public init(heading: String, card: MediaCard, date: String? = nil, detail: String? = nil) {
            self.heading = heading
            self.card = card
            self.date = date
            self.detail = detail
        }
    }

    public var release: Release?
    /// Título de las canciones.
    public var title: String
    public var songs: [TrackRow]
    /// Segunda línea de cada canción, «Lover · 2019». Tantas como canciones.
    public var details: [String]
    /// La lista entera, si hay más.
    public var seeAll: Route?

    public init(release: Release? = nil, title: String, songs: [TrackRow], details: [String], seeAll: Route? = nil) {
        self.release = release
        self.title = title
        self.songs = songs
        self.details = details
        self.seeAll = seeAll
    }
}

/// Lo que hay de un artista en la biblioteca: sus álbumes, cada uno con sus canciones debajo.
public struct SavedArtist: Hashable, Sendable {
    public struct Album: Hashable, Sendable {
        /// Título, carátula y adónde lleva. Sin página, si Apple no dice de qué álbum son esas canciones.
        public var card: MediaCard
        /// «Pop · 2024».
        public var caption: String?
        /// Vacío si aún no han llegado.
        public var tracks: [TrackRow]

        public init(card: MediaCard, caption: String? = nil, tracks: [TrackRow] = []) {
            self.card = card
            self.caption = caption
            self.tracks = tracks
        }
    }

    /// El artista en una tarjeta. Con su página del catálogo, si se sabe cuál es.
    public var card: MediaCard
    /// «19 álbumes, 207 canciones».
    public var summary: String?
    public var albums: [Album]

    public init(card: MediaCard, summary: String? = nil, albums: [Album]) {
        self.card = card
        self.summary = summary
        self.albums = albums
    }

    /// Todas sus canciones, como se ven: es también la cola de cualquiera de ellas.
    public var tracks: [TrackRow] { albums.flatMap(\.tracks) }
}

/// Lo que puede pintar una página.
public enum PageContent: Hashable, Sendable {
    /// Filas de tarjetas: Inicio, Novedades, Radio.
    case shelves(title: String, [Shelf])
    /// Rejilla de tarjetas: álbumes, artistas, añadidos recientemente.
    case grid(title: String, [MediaCard])
    /// Lista de canciones: Canciones de la biblioteca.
    case tracks(title: String, [TrackRow])
    /// Álbum o playlist: cabecera, canciones y filas relacionadas.
    case detail(DetailHeader, tracks: [TrackRow], more: [Shelf])
    /// Artista: cabecera, grande si tiene foto, y filas.
    case artist(ArtistHeader, [Shelf])
    /// Lo de un artista en la biblioteca.
    case libraryArtist(SavedArtist)
    case concert(ConcertDetail)
    /// Sin nada que enseñar, y por qué: una sección que aún no existe, algo que ya no está.
    case placeholder(title: String, message: String, symbol: String = "hammer")
}

/// Estado de una página. `content` puede venir de la caché mientras `isRefreshing` es `true`.
public struct PageState: Sendable, Hashable {
    public var content: PageContent?
    public var isRefreshing: Bool
    public var errorMessage: String?
    /// Dónde se arregla, si no basta con reintentar.
    public var errorFix: PageErrorFix?
    /// `content` solo trae los primeros elementos: el resto aún no ha llegado. No es lo mismo que
    /// `isRefreshing`: al recargar con ⌘R, lo que se ve está entero.
    public var isPartial: Bool

    public init(content: PageContent? = nil, isRefreshing: Bool = false, errorMessage: String? = nil, errorFix: PageErrorFix? = nil, isPartial: Bool = false) {
        self.content = content
        self.isRefreshing = isRefreshing
        self.errorMessage = errorMessage
        self.errorFix = errorFix
        self.isPartial = isPartial
    }
}

/// Lo que hay que abrir para que una página pueda cargarse.
public enum PageErrorFix: Sendable, Hashable {
    /// La sesión está cerrada en Presto.
    case prestoSettings
    /// Falta el permiso de Apple Music, que solo se da en los Ajustes del Sistema.
    case musicPrivacy
    /// No hay ninguna sesión en el Mac: se inicia en la app Música.
    case musicApp

    var title: L10n {
        switch self {
        case .prestoSettings: .openPrestoSettings
        case .musicPrivacy: .openSystemSettings
        case .musicApp: .openMusic
        }
    }

    /// Lo que se abre fuera de Presto. `nil`: los ajustes de Presto.
    var address: URL? {
        switch self {
        case .prestoSettings: nil
        // Privacidad y seguridad › Multimedia y Apple Music, en macOS 26.
        case .musicPrivacy: URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Media")
        case .musicApp: URL(string: "music://")
        }
    }
}

/// Playlist o carpeta en la barra lateral.
public struct SidebarPlaylist: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var route: Route?
    /// Si no está vacío, es una carpeta.
    public var children: [SidebarPlaylist]
    /// Miniatura. Las playlists vacías no tienen.
    public var artwork: ArtworkSpec?
    /// «Canciones favoritas»: va la primera y con su propio icono.
    public var isFavorites: Bool
    /// Es del usuario: se le pueden meter canciones.
    public var canEdit: Bool

    /// Una carpeta no tiene página.
    public var isFolder: Bool { route == nil }

    public init(id: String, name: String, route: Route? = nil, children: [SidebarPlaylist] = [], artwork: ArtworkSpec? = nil, isFavorites: Bool = false, canEdit: Bool = false) {
        self.id = id
        self.name = name
        self.route = route
        self.children = children
        self.artwork = artwork
        self.isFavorites = isFavorites
        self.canEdit = canEdit
    }
}

/// Álbum, playlist, artista o canción fijados, en la barra lateral.
public struct SidebarPin: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var artwork: ArtworkSpec?
    public var shape: MediaCard.Shape
    /// Página que abre. Una canción abre su álbum.
    public var route: Route
    /// La canción o el vídeo, si es eso lo fijado: su menú es el suyo y no el del álbum que abre.
    public var track: TrackRow?

    public init(id: String, title: String, artwork: ArtworkSpec? = nil, shape: MediaCard.Shape = .square, route: Route, track: TrackRow? = nil) {
        self.id = id
        self.title = title
        self.artwork = artwork
        self.shape = shape
        self.route = route
        self.track = track
    }
}

/// De quién es la cuenta, para la fila de abajo de la barra lateral.
public struct SidebarAccount: Hashable, Sendable {
    /// Vacío si hay sesión pero Apple no ha dicho el nombre: se enseña un texto genérico.
    public let name: String
    /// Dos letras como mucho, según el orden de nombre y apellido de cada idioma. Vacío sin nombre.
    public let initials: String
    /// Foto del perfil. Casi nadie la tiene.
    public let artwork: ArtworkSpec?

    /// Hay sesión y no se sabe más.
    public static let unnamed = SidebarAccount(name: "")

    public init(name: String, artwork: ArtworkSpec? = nil) {
        self.name = name
        self.artwork = artwork
        let components = try? PersonNameComponents(name, strategy: .name)
        initials = String((components?.formatted(.name(style: .abbreviated)) ?? "").prefix(2)).uppercased()
    }
}

/// Lo que la barra lateral enseña del usuario.
public struct SidebarContents: Hashable, Sendable {
    public var playlists: [SidebarPlaylist]
    public var pins: [SidebarPin]
    public var account: SidebarAccount?

    public init(playlists: [SidebarPlaylist] = [], pins: [SidebarPin] = [], account: SidebarAccount? = nil) {
        self.playlists = playlists
        self.pins = pins
        self.account = account
    }
}

extension MediaCard.Shape {
    /// Tamaño de la carátula en una columna de este ancho.
    func size(width: CGFloat) -> CGSize {
        CGSize(width: width, height: self == .wide ? (width * 9 / 16).rounded() : width)
    }

    /// Símbolo cuando no hay carátula.
    var placeholder: String {
        switch self {
        case .square: "music.note"
        case .circle: "music.microphone"
        case .wide: "music.note.tv"
        }
    }
}

extension Shelf {
    /// Solo vídeos: van apaisados.
    var isOfVideos: Bool { style == .cards && items.areVideos }
}

extension [MediaCard] {
    var areVideos: Bool { !isEmpty && allSatisfy { $0.shape == .wide } }
}

extension MediaCard {
    /// Un vídeo entre álbumes va cuadrado como ellos: en una fila o una rejilla todas miden lo mismo de alto.
    var inMixedRow: MediaCard {
        guard shape == .wide else { return self }
        var card = self
        card.shape = .square
        return card
    }

    /// Se puede reproducir sin entrar en ella.
    var isPlayable: Bool {
        if isOffAir() { return false }
        if playable != nil { return true }
        switch route {
        case .album, .playlist, .station: return true
        default: return false
        }
    }

    /// No tiene página propia: pulsarla la reproduce.
    var playsOnClick: Bool {
        if case .station = route { return true }
        return route == nil && playable != nil
    }
}
