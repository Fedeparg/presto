import Foundation

/// De dónde saca la interfaz sus datos. AppCore lo implementa con la API y la caché;
/// UIPreview, con datos de mentira.
///
/// Son cinco encargos que no se necesitan entre sí. Ninguno trae nada hecho: si a una fuente le falta una
/// orden, no compila, en vez de no hacer nada al pulsarla. Los dobles de las pruebas sí la traen vacía
/// (`EmptyPageSource.swift`).
public protocol PageSource: PageFeed, PlaybackOrders, LibraryOrders, FavoriteOrders, SongFactOrders {}

/// Las páginas y la barra lateral.
@MainActor
public protocol PageFeed: AnyObject {
    /// Lo que haya en memoria o en caché para pintar en el primer fotograma. No toca la red y debe volver en microsegundos.
    func cachedState(for route: Route) -> PageState?
    /// Estados sucesivos de la página: primero la caché (si hay), luego la respuesta de la red, y más valores según llegan más elementos.
    func states(for route: Route) -> AsyncStream<PageState>
    /// Vuelve a pedir la página aunque lo que hay sea reciente (⌘R). Lo nuevo llega por `states(for:)`;
    /// mientras tanto no se quita nada de lo que se ve.
    func reload(_ route: Route)
    /// Aviso de que el usuario probablemente abra esta página (ratón encima). No debe bloquear.
    func prefetch(_ route: Route)
    /// The beginning of a list of the library in another order, which is also kept on the Mac: read at once, for the first frame. `nil` if it is not
    /// kept in that order, or is not all here.
    func firstRows(of route: Route, by sort: ListSort) -> PageContent?
    /// Where the order of its list is kept from one time to the next. `nil`: nowhere.
    func savedOrder(of route: Route) -> SavedOrderStore?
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
}

/// Reproducción. Todas deben volver enseguida, con `PlayerBarModel` ya cambiado a
/// «cargando» (o la cola actualizada): lo que tarde el motor va aparte.
@MainActor
public protocol PlaybackOrders: AnyObject {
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
    /// Reproduce, barajado, el álbum o la playlist de una tarjeta sin entrar en ella.
    func shuffle(_ card: MediaCard)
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
    /// Lo mismo en el sitio de la cola donde se ha soltado.
    func enqueue(_ card: MediaCard, at place: QueuePlace)
    /// Reproduce la lista de una página tal como se ve, ordenada o filtrada por el usuario: la cola es ella, en
    /// ese orden, y empieza por `track`. Sin él, por la primera o, con `shuffled`, barajada. Si aún no ha llegado
    /// entera, lo que falte también tiene que acabar en la cola, puesto según `arrangement`.
    func play(_ tracks: [TrackRow], from track: TrackRow?, shuffled: Bool, in route: Route, as arrangement: ListArrangement)
    /// Reproduce varias canciones elegidas en una página, en este orden: la cola son ellas y nada más.
    func play(_ tracks: [TrackRow], in route: Route)
    /// Pone en la cola varias canciones elegidas en una página, en este orden: después de la que
    /// suena (`next`) o al final.
    func enqueue(_ tracks: [TrackRow], in route: Route, next: Bool)
    /// Lo mismo en el sitio de la cola donde se han soltado.
    func enqueue(_ tracks: [TrackRow], in route: Route, at place: QueuePlace)
    /// El ratón está sobre una canción: conviene dejarla lista por si se pulsa. No cambia lo que
    /// suena ni la cola que se ve.
    func prepare(_ track: TrackRow, in route: Route)
    /// El ratón ha salido de esa canción.
    func cancelPreparation(of track: TrackRow)
    /// El ratón está, o ya no, sobre el botón que reproduce la página en orden. No le pide la página a nadie.
    func preparePlayAll(in route: Route, isInside: Bool)
    /// Lo mismo con el de una tarjeta.
    func preparePlay(_ card: MediaCard, isInside: Bool)
}

extension PageSource {
    public func firstRows(of route: Route, by sort: ListSort) -> PageContent? { nil }
    public func savedOrder(of route: Route) -> SavedOrderStore? { nil }
}

extension PlaybackOrders {
    public func preparePlayAll(in route: Route, isInside: Bool) {}
    public func preparePlay(_ card: MediaCard, isInside: Bool) {}
}

/// Lo que se sabe de una canción, un álbum o una playlist, y la edición de la biblioteca. Ver
/// `LibraryEditing.swift`.
@MainActor
public protocol LibraryOrders: AnyObject {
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
    /// - Parameter shown: la lista tal como se ve, que es de la que son los puestos. Si la playlist ya no es así, no se
    ///   mueve nada.
    @discardableResult
    func moveTracks(at places: IndexSet, to destination: Int, of shown: [TrackRow], in route: Route) -> Bool
    /// Si las canciones de esta página se pueden cambiar de orden.
    func canReorderTracks(in route: Route) -> Bool
    /// Leerlo desde el `body` de una vista la suscribe a los cambios de la biblioteca: lo que enseñe de
    /// `libraryMenu(for:)` se vuelve a preguntar. `nil` si esta fuente no los tiene.
    var libraryRevision: LibraryRevision? { get }
    /// Avisos para el usuario, como que una orden no se ha podido hacer.
    func libraryNotices() -> AsyncStream<LibraryNotice>
}

/// Las estrellas.
@MainActor
public protocol FavoriteOrders: AnyObject {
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

/// Lo que la tabla de canciones enseña y no llega con ellas.
@MainActor
public protocol SongFactOrders: AnyObject {
    /// Cuántas veces ha sonado cada una. `nil` si esta fuente no lo sabe: no hay columna.
    var plays: PlayCounts? { get }
    /// Se ve la tabla: conviene tener `plays` al día. Vuelve en el acto.
    func loadPlays()
    /// Con qué ordenar estas canciones: primero lo que ya se sepa y, si cambia al preguntarlo todo, otra vez.
    func songFacts(_ kind: SongFacts.Kind, of tracks: [TrackRow]) -> AsyncStream<SongFacts>
}

extension FavoriteOrders {
    /// Whether the row has a dot. In an album of the library it may be known after the row is on screen. Elsewhere the same song has none.
    func isPopular(_ track: TrackRow, in route: Route) -> Bool {
        track.isPopular || (route.isAlbum && favorites?.isPopular(track: track.id) == true)
    }

    /// Una tarjeta suelta.
    public func loadFavorite(of card: MediaCard) { loadFavorite(of: card, at: 0, among: [card]) }
}
