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
    public enum Kind: Hashable, Sendable { case album, playlist, artist }

    public var kind: Kind
    /// Identificador del catálogo, aunque la página sea de la biblioteca.
    public var id: String
    /// Para una tarjeta con imagen vertical: el vídeo vertical, si lo hay.
    public var isTall = false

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
    /// De dónde sacar la carátula en movimiento. `nil` si no se anima.
    public var motion: MotionSource?

    public init(id: String, title: String, subtitle: String? = nil, artwork: ArtworkSpec? = nil, shape: Shape = .square, isExplicit: Bool = false, route: Route? = nil, playable: Playable? = nil, badge: String? = nil, motion: MotionSource? = nil) {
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
    }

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

        /// Todas a la vista, sin desplazarse hacia los lados.
        var isGrid: Bool { self == .tiles || self == .compact }
    }

    public var id: String
    public var title: String
    public var subtitle: String?
    public var style: Style
    public var items: [MediaCard]
    public var seeAll: Route?

    public init(id: String, title: String, subtitle: String? = nil, style: Style = .cards, items: [MediaCard], seeAll: Route? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.style = style
        self.items = items
        self.seeAll = seeAll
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

    public init(id: String, number: Int? = nil, title: String, artist: String, album: String? = nil, durationMs: Int? = nil, artwork: ArtworkSpec? = nil, isExplicit: Bool = false, isPlayable: Bool = true, albumRoute: Route? = nil, artists: [ArtistLink] = [], isVideo: Bool = false, hasLyrics: Bool? = nil) {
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
    }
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

/// De dónde saca la interfaz sus datos. AppCore lo implementa con la API y la caché;
/// UIPreview, con datos de mentira.
@MainActor
public protocol PageSource: AnyObject {
    /// Lo que haya en memoria o en caché para pintar en el primer fotograma. No toca la red y debe volver en microsegundos.
    func cachedState(for route: Route) -> PageState?
    /// Estados sucesivos de la página: primero la caché (si hay), luego la respuesta de la red, y más valores según llegan más elementos.
    func states(for route: Route) -> AsyncStream<PageState>
    /// Vuelve a pedir la página aunque lo que hay sea reciente (⌘R). Lo nuevo llega por `states(for:)`;
    /// mientras tanto no se quita nada de lo que se ve.
    func reload(_ route: Route)
    /// Aviso de que el usuario probablemente abra esta página (ratón encima). No debe bloquear.
    func prefetch(_ route: Route)
    /// Lo que se sepa ya de la barra lateral, para pintarla entera en el primer fotograma. No toca la red.
    func cachedSidebar() -> SidebarContents
    /// Playlists de la barra lateral: primero la caché, luego la red.
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]>
    /// Lo fijado, en su orden: primero la caché, luego la red.
    func sidebarPins() -> AsyncStream<[SidebarPin]>
    /// La cuenta, o `nil` si no hay sesión.
    func sidebarAccount() -> AsyncStream<SidebarAccount?>
    /// Vídeo de una carátula: una lista HLS o un fichero. `nil` si no tiene o no se ha podido saber.
    /// Solo se llama con la cabecera a la vista y las carátulas animadas encendidas.
    func motionVideo(for source: MotionSource) async -> URL?
    /// Nada de lo que hay en pantalla vale: la cuenta es otra o se ha cerrado la sesión. La página abierta
    /// se monta de cero, en vez de conservar lo que se ve hasta que llegue lo nuevo.
    func pageResets() -> AsyncStream<Void>
    /// Cuántas veces ha pasado eso. Quien no estaba escuchando, porque tenía la ventana cerrada, lo nota al volver.
    var pageGeneration: Int { get }

    // Reproducción. Todas deben volver enseguida, con `PlayerBarModel` ya cambiado a
    // «cargando» (o la cola actualizada): lo que tarde el motor va aparte.

    /// Reproduce esta canción y deja como cola el resto de la página.
    func play(_ track: TrackRow, in route: Route)
    /// Reproduce todas las canciones de una página de álbum o playlist: en orden, desde la
    /// primera, o barajadas.
    func playAll(in route: Route, shuffled: Bool)
    /// Reproduce lo que representa una tarjeta sin entrar en ella. Solo se llama con tarjetas
    /// que llevan `playable` (canción o emisora) o cuya `route` es un álbum, una playlist o
    /// una emisora.
    func play(_ card: MediaCard)
    /// Lo mismo y, si no llega a sonar, prueba con estas, por orden. Si no suena ninguna, avisa.
    func play(_ card: MediaCard, orElse others: [MediaCard])
    /// Le pide a Apple la emisora de una canción o de un artista y la pone. Si no la hay o no se puede, avisa.
    ///
    /// - Parameter target: de quién es, para enseñarlo mientras llega.
    func createStation(from seed: MusicLinks.StationSeed, of target: LibraryTarget)
    /// Pone la canción en la cola justo después de la que suena.
    func playNext(_ track: TrackRow, in route: Route)
    /// Pone la canción al final de la cola.
    func playLast(_ track: TrackRow, in route: Route)
    /// Lo mismo con todas las canciones de un álbum o una playlist: después de la que suena
    /// (`next`) o al final de la cola.
    func enqueue(_ card: MediaCard, next: Bool)
    /// Reproduce varias canciones elegidas en una página, en este orden: la cola son ellas y nada más.
    func play(_ tracks: [TrackRow], in route: Route)
    /// Pone en la cola varias canciones elegidas en una página, en este orden: después de la que
    /// suena (`next`) o al final.
    func enqueue(_ tracks: [TrackRow], in route: Route, next: Bool)
    /// El ratón está sobre una canción: conviene dejarla lista por si se pulsa. No cambia lo que
    /// suena ni la cola que se ve.
    func prepare(_ track: TrackRow, in route: Route)
    /// El ratón ha salido de esa canción.
    func cancelPreparation(of track: TrackRow)

    /// Adónde se puede ir desde esto, con lo que ya se sabe. Se pregunta al abrir un menú o al pasar
    /// el ratón: no puede tocar la red.
    func links(of target: LibraryTarget) -> MusicLinks
    /// Lo mismo, preguntándole a Apple lo que falte. Si no se puede, avisa y devuelve `nil`.
    func findLinks(of target: LibraryTarget) async -> MusicLinks?
    /// Completa lo que ya se sabe de algo, para «Obtener información», con lo que haya guardado de ello.
    /// Puede leer del disco, pero no le pide nada a Apple.
    func completeInfo(_ info: ItemInfo, of target: LibraryTarget) async -> ItemInfo
    /// Cómo pedirle a Apple los créditos de una canción. `nil` si no puede tenerlos.
    func credits(of target: LibraryTarget) -> CreditsRequest?

    // Edición de la biblioteca. Ver `LibraryEditing.swift`.

    /// Se puede editar la biblioteca. Con `false` no se enseña ningún menú de edición.
    var canEditLibrary: Bool { get }
    /// Qué se puede hacer con esto ahora. Se pregunta al abrir el menú: no puede tocar la red.
    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState?
    /// Lo mismo de varias canciones de una página, por muchas que sean: tiene que volver en milisegundos.
    func librarySelection(of tracks: [TrackRow], in route: Route) -> LibrarySelection
    /// Pide una orden. El cambio tiene que verse al volver; lo que tarde Apple va aparte.
    func editLibrary(_ command: LibraryCommand, on target: LibraryTarget)
    /// La misma orden para varias canciones elegidas en una página, en este orden. Tiene que volver
    /// enseguida aunque sean miles.
    func editLibrary(_ command: LibraryCommand, on tracks: [TrackRow], in route: Route)
    /// Pide una orden sobre la barra lateral: carpetas y sitio de los fijados. Se ve al volver, como las demás.
    func organizeSidebar(_ command: SidebarCommand)
    /// Lleva unas canciones de una playlist propia delante de la que ocupa ese puesto, contando todas; si es el
    /// total, al final. `false` si esa página no se puede ordenar: entonces no hace nada.
    @discardableResult
    func moveTracks(at places: IndexSet, to destination: Int, in route: Route) -> Bool
    /// Si las canciones de esta página se pueden cambiar de orden.
    func canReorderTracks(in route: Route) -> Bool
    /// Leerlo desde el `body` de una vista la suscribe a los cambios de la biblioteca: lo que enseñe de
    /// `libraryMenu(for:)` se vuelve a preguntar. `nil` si esta fuente no los tiene.
    var libraryRevision: LibraryRevision? { get }
    /// Avisos para el usuario, como que una orden no se ha podido hacer.
    func libraryNotices() -> AsyncStream<LibraryNotice>

    /// Favoritos conocidos. `nil` si esta fuente no sabe de ellos: no se enseña ninguna estrella.
    var favorites: FavoriteMarks? { get }
    /// Se ve esta fila: hay que saber si es favorita. Se llama con cada fila que aparece, así que
    /// tiene que volver en microsegundos; el estado llega después por `favorites`.
    func loadFavorite(of track: TrackRow, at index: Int, in route: Route)
    /// Lo mismo para el artista de una página, por su identificador de catálogo.
    func loadFavorite(ofArtist id: String)
    /// Lo mismo para lo que representa una tarjeta.
    /// - Parameter cards: las que van con ella en su fila o en su rejilla: se preguntan juntas.
    func loadFavorite(of card: MediaCard, at index: Int, among cards: [MediaCard])
}

// Una fuente sin reproductor solo tiene que implementar lo demás.
extension PageSource {
    public func reload(_ route: Route) {}
    public func cachedSidebar() -> SidebarContents { SidebarContents() }
    public func sidebarPins() -> AsyncStream<[SidebarPin]> { AsyncStream { $0.finish() } }
    public func sidebarAccount() -> AsyncStream<SidebarAccount?> { AsyncStream { $0.finish() } }
    public func motionVideo(for source: MotionSource) async -> URL? { nil }
    public func pageResets() -> AsyncStream<Void> { AsyncStream { $0.finish() } }
    public var pageGeneration: Int { 0 }
    public func prepare(_ track: TrackRow, in route: Route) {}
    public func cancelPreparation(of track: TrackRow) {}
    public func playAll(in route: Route, shuffled: Bool) {}
    public func play(_ card: MediaCard) {}
    public func play(_ card: MediaCard, orElse others: [MediaCard]) { play(card) }
    public func playNext(_ track: TrackRow, in route: Route) {}
    public func playLast(_ track: TrackRow, in route: Route) {}
    public func enqueue(_ card: MediaCard, next: Bool) {}
    public func createStation(from seed: MusicLinks.StationSeed, of target: LibraryTarget) {}
    public func play(_ tracks: [TrackRow], in route: Route) {}
    public func enqueue(_ tracks: [TrackRow], in route: Route, next: Bool) {}
    public func links(of target: LibraryTarget) -> MusicLinks {
        guard case .track(let track, _) = target else { return MusicLinks() }
        return MusicLinks(album: track.albumRoute, artists: track.artists)
    }
    public func findLinks(of target: LibraryTarget) async -> MusicLinks? { links(of: target) }
    public func completeInfo(_ info: ItemInfo, of target: LibraryTarget) async -> ItemInfo { info }
    public func credits(of target: LibraryTarget) -> CreditsRequest? { nil }
    public var canEditLibrary: Bool { false }
    public func organizeSidebar(_ command: SidebarCommand) {}
    public func moveTracks(at places: IndexSet, to destination: Int, in route: Route) -> Bool { false }
    public func canReorderTracks(in route: Route) -> Bool { false }
    public func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? { nil }
    /// Preguntando por cada una: vale para una fuente que lo tenga todo en memoria.
    public func librarySelection(of tracks: [TrackRow], in route: Route) -> LibrarySelection {
        tracks.reduce(into: LibrarySelection()) { selection, track in
            guard let state = libraryMenu(for: .track(track, route: route)) else { return }
            switch state.membership {
            case .canRemove: if !selection.removable.contains(where: { $0.id == track.id }) { selection.removable.append(track) }
            case .canAdd: selection.canAdd = true
            case nil: break
            }
            switch state.isFavorite {
            case true?: selection.hasFavorite = true
            case false?: selection.canFavorite = true
            case nil: break
            }
            switch state.isSuggestedLess {
            case true?: selection.hasSuggestedLess = true
            case false?: selection.canSuggestLess = true
            case nil: break
            }
        }
    }
    public func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) {}
    public func editLibrary(_ command: LibraryCommand, on tracks: [TrackRow], in route: Route) {}
    public var libraryRevision: LibraryRevision? { nil }
    public func libraryNotices() -> AsyncStream<LibraryNotice> { AsyncStream { $0.finish() } }
    public var favorites: FavoriteMarks? { nil }
    public func loadFavorite(of track: TrackRow, at index: Int, in route: Route) {}
    public func loadFavorite(ofArtist id: String) {}
    public func loadFavorite(of card: MediaCard, at index: Int, among cards: [MediaCard]) {}
    /// Una tarjeta suelta.
    public func loadFavorite(of card: MediaCard) { loadFavorite(of: card, at: 0, among: [card]) }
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

extension MediaCard {
    /// Se puede reproducir sin entrar en ella.
    var isPlayable: Bool {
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
