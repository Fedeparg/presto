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
}

/// Lo que suena al pulsar algo que no abre página.
public indirect enum Playable: Hashable, Sendable {
    case track(TrackRow)
    /// `isLive`: emisión en directo, sin cola ni posición.
    case station(id: String, isLive: Bool)
    /// Varias canciones seguidas, empezando por la primera.
    case tracks([TrackRow])
}

/// Tarjeta con carátula: álbum, playlist, artista, emisora…
public struct MediaCard: Identifiable, Hashable, Sendable {
    public enum Shape: Hashable, Sendable { case square, circle }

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

    public init(id: String, title: String, subtitle: String? = nil, artwork: ArtworkSpec? = nil, shape: Shape = .square, isExplicit: Bool = false, route: Route? = nil, playable: Playable? = nil, badge: String? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.artwork = artwork
        self.shape = shape
        self.isExplicit = isExplicit
        self.route = route
        self.playable = playable
        self.badge = badge
    }

    /// Lo que añade a `NowPlaying.trackIDs` quien reproduce esta tarjeta, para que su botón sepa que
    /// lo que suena salió de ella: las canciones de un álbum no llevan el identificador del álbum.
    public var markID: String { "card:" + id }
}

/// Fila horizontal de tarjetas con título, como las de Inicio.
public struct Shelf: Identifiable, Hashable, Sendable {
    public enum Style: Hashable, Sendable { case cards, largeCards }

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

    public init(id: String, number: Int? = nil, title: String, artist: String, album: String? = nil, durationMs: Int? = nil, artwork: ArtworkSpec? = nil, isExplicit: Bool = false, isPlayable: Bool = true, albumRoute: Route? = nil, artists: [ArtistLink] = []) {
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

    public init(title: String, subtitle: String? = nil, artists: [ArtistLink] = [], caption: String? = nil, artwork: ArtworkSpec? = nil, description: String? = nil, footnote: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.artists = artists
        self.caption = caption
        self.artwork = artwork
        self.description = description
        self.footnote = footnote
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
    /// Lo primero que se ve bajo la cabecera. `nil`: ni lanzamiento ni canciones.
    public var highlights: ArtistHighlights?

    public init(id: String? = nil, name: String, artwork: ArtworkSpec? = nil, playables: [MediaCard] = [], highlights: ArtistHighlights? = nil) {
        self.id = id
        self.name = name
        self.artwork = artwork
        self.playables = playables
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
    /// Sección que aún no existe.
    case placeholder(title: String, message: String)
}

/// Estado de una página. `content` puede venir de la caché mientras `isRefreshing` es `true`.
public struct PageState: Sendable, Hashable {
    public var content: PageContent?
    public var isRefreshing: Bool
    public var errorMessage: String?

    public init(content: PageContent? = nil, isRefreshing: Bool = false, errorMessage: String? = nil) {
        self.content = content
        self.isRefreshing = isRefreshing
        self.errorMessage = errorMessage
    }
}

/// Playlist o carpeta en la barra lateral.
public struct SidebarPlaylist: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var route: Route?
    /// Si no está vacío, es una carpeta.
    public var children: [SidebarPlaylist]

    public init(id: String, name: String, route: Route? = nil, children: [SidebarPlaylist] = []) {
        self.id = id
        self.name = name
        self.route = route
        self.children = children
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
    /// Aviso de que el usuario probablemente abra esta página (ratón encima). No debe bloquear.
    func prefetch(_ route: Route)
    /// Playlists de la barra lateral: primero la caché, luego la red.
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]>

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
    /// Pone la canción en la cola justo después de la que suena.
    func playNext(_ track: TrackRow, in route: Route)
    /// Pone la canción al final de la cola.
    func playLast(_ track: TrackRow, in route: Route)
    /// Lo mismo con todas las canciones de un álbum o una playlist: después de la que suena
    /// (`next`) o al final de la cola.
    func enqueue(_ card: MediaCard, next: Bool)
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

    // Edición de la biblioteca. Ver `LibraryEditing.swift`.

    /// Se puede editar la biblioteca. Con `false` no se enseña ningún menú de edición.
    var canEditLibrary: Bool { get }
    /// Qué se puede hacer con esto ahora. Se pregunta al abrir el menú: no puede tocar la red.
    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState?
    /// Pide una orden. El cambio tiene que verse al volver; lo que tarde Apple va aparte.
    func editLibrary(_ command: LibraryCommand, on target: LibraryTarget)
    /// Avisos para el usuario, como que una orden no se ha podido hacer.
    func libraryNotices() -> AsyncStream<LibraryNotice>

    /// Favoritos conocidos. `nil` si esta fuente no sabe de ellos: no se enseña ninguna estrella.
    var favorites: FavoriteMarks? { get }
    /// Se ve esta fila: hay que saber si es favorita. Se llama con cada fila que aparece, así que
    /// tiene que volver en microsegundos; el estado llega después por `favorites`.
    func loadFavorite(of track: TrackRow, at index: Int, in route: Route)
    /// Lo mismo para el artista de una página, por su identificador de catálogo.
    func loadFavorite(ofArtist id: String)
}

// Una fuente sin reproductor solo tiene que implementar lo demás.
extension PageSource {
    public func prepare(_ track: TrackRow, in route: Route) {}
    public func cancelPreparation(of track: TrackRow) {}
    public func playAll(in route: Route, shuffled: Bool) {}
    public func play(_ card: MediaCard) {}
    public func play(_ card: MediaCard, orElse others: [MediaCard]) { play(card) }
    public func playNext(_ track: TrackRow, in route: Route) {}
    public func playLast(_ track: TrackRow, in route: Route) {}
    public func enqueue(_ card: MediaCard, next: Bool) {}
    public func links(of target: LibraryTarget) -> MusicLinks {
        guard case .track(let track, _) = target else { return MusicLinks() }
        return MusicLinks(album: track.albumRoute, artists: track.artists)
    }
    public func findLinks(of target: LibraryTarget) async -> MusicLinks? { links(of: target) }
    public var canEditLibrary: Bool { false }
    public func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? { nil }
    public func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) {}
    public func libraryNotices() -> AsyncStream<LibraryNotice> { AsyncStream { $0.finish() } }
    public var favorites: FavoriteMarks? { nil }
    public func loadFavorite(of track: TrackRow, at index: Int, in route: Route) {}
    public func loadFavorite(ofArtist id: String) {}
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
