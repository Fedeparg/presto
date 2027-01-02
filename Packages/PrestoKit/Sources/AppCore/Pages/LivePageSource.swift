import Foundation
import LibrarySync
import Metrics
import MusicAPI
import PrestoUI
import Store

/// Fuente de datos real de la interfaz: la biblioteca local para lo que es del usuario y la API de
/// Apple Music, con la caché delante, para lo demás.
@MainActor
public final class LivePageSource: PageSource {
    private let access: APIAccess
    private let cache: ResponseCache
    private let library: LibraryService
    private let sidebar: SidebarFeed
    private let pins: SidebarDetail<ListRecipe<Resource, [SidebarPin]>>
    private let pinPresenter: PinPresenter
    private let account: SidebarDetail<ListRecipe<SocialProfile, SidebarAccount>>
    private let recipes: (Route) -> any PageRecipe<PageContent>
    private let motionVideos: MotionVideoRepository
    private let concerts: ConcertSearchBox
    private var hasCheckedConcerts = false
    private var loaders: [Route: any RouteLoading] = [:]
    /// Rutas por orden de uso, la más reciente al final.
    private var recency: [Route] = []
    /// Páginas que se conservan montadas en memoria para volver a ellas sin leer el disco.
    private let capacity: Int
    /// Quien reproduce. Sin él, pulsar una canción no hace nada.
    var player: PlayerCoordinator? {
        didSet {
            player?.onError = { [weak self] in self?.notices.send(ErrorText.describe($0)) }
            player?.onEnqueue = { [weak self] in self?.notices.send(.queued($0, next: $1)) }
        }
    }
    /// Quien hace las mezclas de la biblioteca.
    var mixer: LibraryMixer? {
        didSet { mixer?.onNotice = { [weak self] in self?.notices.send($0) } }
    }
    /// Avisos que no son de la edición de la biblioteca: lo que no se ha podido reproducir.
    private let ownNotices = NoticeHub()
    private var notices: NoticeHub { editor?.hub ?? ownNotices }
    /// Quien enseña los vídeos. Sin él, pulsar uno no hace nada.
    var videos: VideoCoordinator?
    /// Quien edita la biblioteca. Sin él, o desactivado, no se ofrece ninguna orden.
    var editor: LibraryEditor? {
        didSet {
            editor?.onChange = { [weak self] in self?.libraryEdited($0) }
            editor?.onAnswer = { [weak self] in self?.answered($0) }
            editor?.pinned = { [weak self] in self?.pins.current()?.map(\.id) }
            editor?.onFavoriteChange = { [weak self] in
                self?.favoriteFeed.edited($0, $1)
                self?.refreshSongOrderSoon()
            }
            editor?.videos.page = { [weak self] in
                guard let loader = self?.loader(for: .libraryMusicVideos) else { return nil }
                let state = loader.cachedState()
                if state?.content == nil { loader.prefetch() }
                return state
            }
            editor?.videos.onChange = { [weak self] in
                guard let self else { return }
                library.revision.bump()
                loaders.values.forEach { $0.videosEdited() }
                pins.presentAgain()
            }
        }
    }
    let favoriteFeed: FavoriteFeed
    let playCounts: PlayCountFeed
    private let popularity: PopularityFeed
    /// La hora. Las pruebas la cambian.
    var now: () -> Date = Date.init
    /// Borra las imágenes guardadas. Lo pone la app: así ninguna prueba toca las del usuario.
    var forgetArtwork: @MainActor () async -> Void = {}
    /// Olvida lo último que se ha buscado.
    var forgetSearches: @MainActor () -> Void = {}
    /// La biblioteca ha quedado al día: el momento de bajar las carátulas que le falten.
    var keepArtwork: @MainActor () -> Void = {}
    /// A quién avisar de que lo que hay en pantalla ya no vale.
    private let resets = Broadcast<Void>()
    /// Lo que hay montado es de cuando no había sesión: errores, sobre todo.
    private var wasClosed = false
    private var orderRefresh: Task<Void, Never>?
    /// Where the order of each section is remembered.
    var defaults = UserDefaults.standard
    var orderPause = Duration.seconds(2)

    init(access: APIAccess, cache: ResponseCache, library: LibraryService, capacity: Int = 24, recipes: ((Route) -> any PageRecipe<PageContent>)? = nil) {
        let concerts = ConcertSearchBox()
        self.concerts = concerts
        self.access = access
        self.cache = cache
        self.library = library
        sidebar = SidebarFeed(access: access, cache: cache, library: library)
        favoriteFeed = FavoriteFeed(access: access, store: library.store)
        playCounts = PlayCountFeed(cache: cache, store: library.store)
        popularity = PopularityFeed(marks: favoriteFeed.marks, access: access, cache: cache)
        pins = SidebarDetail(name: "pins", recipe: Recipes.pins, empty: [], access: access, cache: cache)
        pinPresenter = PinPresenter(library: library.store)
        account = SidebarDetail(name: "account", recipe: Recipes.account, empty: .unnamed, access: access, cache: cache)
        self.capacity = capacity
        self.recipes = recipes ?? { Recipes.recipe(for: $0) { concerts.current } }
        motionVideos = MotionVideoRepository(access: access, cache: cache)
        pins.present = { [weak self, pinPresenter] in
            let pins = pinPresenter.pins($0)
            return self?.editor?.videos.withoutRemoved(pins) ?? pins
        }
        pins.onResponse = { [pinPresenter] in pinPresenter.received(requestedAt: $0) }
        access.onContextChange = { [weak self] in self?.reset() }
        library.onChange = { [weak self] in self?.libraryChanged($0) }
        library.onSettled = { [weak self] in
            self?.loaders.values.forEach { $0.librarySettled() }
            self?.keepArtwork()
        }
        library.willForgetAccount = { [weak self] in await self?.willForgetAccount($0) }
        library.didForgetAccount = { [weak self] in await self?.didForgetAccount($0) }
        library.onRound = { [weak self] in self?.roundStarted() }
    }

    // Las páginas de la barra lateral se leen al abrir la app (`warmSections`) y las demás al pasar el ratón por encima.
    // Solo lee aquí la que se abre sin eso: esperarla fuera enseñaría un instante la página vacía.
    public func cachedState(for route: Route) -> PageState? {
        MainThreadWait.allow("primer fotograma de una página sin adelantar") {
            if route == .librarySongs { playCounts.showSaved() }
            return loader(for: route).cachedState()
        }
    }

    public func firstRows(of route: Route, by sort: ListSort) -> PageContent? {
        guard let page = LibraryPage(route) else { return nil }
        return MainThreadWait.allow("primer fotograma de una lista en otro orden") {
            let interval = Metrics.begin("page.fromLibrary", route.name)
            let content = (try? page.firstRows(from: library.store, by: sort)) ?? (route == .librarySongs ? savedFirstSongs(by: sort) : nil)
            interval.end(content == nil ? "miss" : "first, sorted")
            return content
        }
    }

    /// The orders the library has no index for, from the one kept. If any of them is gone it is old, and the whole list is waited for.
    private func savedFirstSongs(by sort: ListSort) -> PageContent? {
        guard let body = try? cache.response(forKey: Self.songOrderKey)?.body, let saved = try? JSONDecoder().decode(SavedOrder.self, from: body), saved.isSorted(by: sort),
              (try? library.store.isComplete([.songs])) == true, let songs = try? library.store.librarySongs(ids: saved.head), songs.count == saved.head.count else { return nil }
        return .tracks(title: Strings.text("page.songs"), songs.map { LibraryMapper.track($0, showsArtwork: true, showsNumber: false) })
    }

    /// With what is the account's: it goes when the session is closed or the user changes.
    nonisolated static let songOrderKey = RawRequest.personalCatalogPrefix + "order.songs"

    public func savedOrder(of route: Route) -> SavedOrderStore? {
        guard route == .librarySongs else { return nil }
        return SavedOrderStore { [cache] in
            (try? await cache.loadResponse(forKey: Self.songOrderKey)).flatMap { $0 }.flatMap { try? JSONDecoder().decode(SavedOrder.self, from: $0.body) }
        } save: { [cache, ticket = cache.ticket()] in
            if let body = try? JSONEncoder().encode($0) { try? await cache.store(body, forKey: Self.songOrderKey, ticket: ticket) }
        }
    }

    /// The order of Songs is worked out when the app starts and when the songs or their favourites change, and not when they are opened.
    func refreshSongOrder() async {
        let store = library.store
        await savedOrder(of: .librarySongs)?.refreshSongs(in: defaults) { try? LibraryPage(.librarySongs)?.content(from: store) } facts: { kind in
            switch kind {
            // The ones known: Apple is asked about the rest when they are seen.
            case .favorites: return SongFacts(favorites: await FavoriteFeed.favoriteSongs(in: store))
            case .plays:
                var plays: [String: Int] = [:]
                for await counts in playCounts.counts() { plays = counts }
                return SongFacts(plays: plays)
            }
        }
    }

    private func refreshSongOrderSoon() {
        orderRefresh?.cancel()
        // A synchronization tells of many changes.
        orderRefresh = Task(priority: .utility) { [weak self, orderPause] in
            try? await Task.sleep(for: orderPause)
            if !Task.isCancelled { await self?.refreshSongOrder() }
        }
    }

    public func states(for route: Route) -> AsyncStream<PageState> {
        MainThreadWait.allow("primer fotograma de una página sin adelantar") { loader(for: route).subscribe() }
    }

    /// Lee del disco, fuera del hilo principal y sin pedir nada a la red, las páginas de la barra lateral. Abrirlas ya no
    /// espera a nada. De una en una: la app acaba de arrancar.
    func warmSections() async {
        for route in Self.sections where loaders[route] == nil {
            await loader(for: route).warm()
        }
        playCounts.warm()
        await refreshSongOrder()
    }

    private static let sections: [Route] = [
        .home, .recentlyAdded, .libraryArtists, .libraryAlbums, .librarySongs, .libraryPlaylists, .libraryMusicVideos, .madeForYou, .pins, .browse, .radio,
    ]

    public func reload(_ route: Route) {
        loader(for: route).reload()
    }

    /// Recorrer la barra lateral con el ratón pediría una página por fila. Pasado el tope se deja solo leído lo
    /// que haya en el Mac: si al final se abre, ya se pedirá.
    public func prefetch(_ route: Route) {
        let loader = loader(for: route)
        if loaders.values.count(where: \.isAskingApple) < Self.maximumPrefetches { loader.prefetch() } else { Task { await loader.warm() } }
    }

    nonisolated static let maximumPrefetches = 4

    /// La página con la que se abre la app. Mientras el sistema monta la ventana, Apple ya está contestando.
    /// Sin sesión conocida no se pide nada: preguntaría por la cuenta antes de la pantalla de bienvenida.
    func prefetchFirst(_ route: Route) {
        if hasSession { prefetch(route) }
    }

    // MARK: Conciertos

    /// Dónde buscar conciertos. Al cambiar, los de antes dejan de verse ya, aunque los nuevos tarden o no lleguen.
    func searchConcerts(_ search: ConcertSearch?) {
        let isChange = search != concerts.current
        // La primera vez, al abrir, puede no cambiar nada aquí y sí en lo guardado: se retiró el permiso con Presto
        // cerrado, y ya no se busca en ningún sitio.
        let isFirst = !hasCheckedConcerts
        guard isChange || isFirst else { return }
        hasCheckedConcerts = true
        concerts.current = search
        if isChange { for (route, loader) in loaders where route == .home || ShelfSource.isConcerts(route) { loader.recipeChanged() } }
        Task { await forgetOtherConcerts(isOpening: isFirst) }
    }

    /// Borra lo guardado de otros sitios, y las fichas, que también dicen dónde son. Al abrir, las fichas solo si había
    /// algo de otro sitio o ya no se busca en ninguno: las del mismo siguen valiendo.
    private func forgetOtherConcerts(isOpening: Bool) async {
        let current = concerts.current
        let removed = try? await cache.removeAll(withPrefix: RawRequest.concertsPrefix, except: current.map { [RawRequest.concertsPrefix($0)] } ?? [])
        if !isOpening || current == nil || removed != 0, let prefix = concertDetailsPrefix { _ = try? await cache.removeAll(withPrefix: prefix) }
    }

    private var concertDetailsPrefix: String? { access.context.map { "/v1/catalog/\($0.storefront)/concerts/" } }

    public func cachedSidebar() -> SidebarContents {
        MainThreadWait.allow("barra lateral del primer fotograma") {
            SidebarContents(playlists: sidebar.cached(), pins: pins.current() ?? [], account: account.current() ?? (hasSession ? .unnamed : nil))
        }
    }

    public func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> {
        sidebar.subscribe()
    }

    public func sidebarPins() -> AsyncStream<[SidebarPin]> {
        pins.subscribe()
    }

    public func sidebarAccount() -> AsyncStream<SidebarAccount?> {
        let accounts = account.subscribe()
        return AsyncStream { continuation in
            let task = Task { [weak self] in
                for await account in accounts { continuation.yield(account != .unnamed || self?.hasSession == true ? account : nil) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func pageResets() -> AsyncStream<Void> { resets.stream() }

    public private(set) var pageGeneration = 0

    private func resetPages() {
        pageGeneration += 1
        resets.send(())
    }

    /// Se sabe la tienda de la cuenta: Apple solo la da con la sesión abierta, y al cerrarse se olvida
    /// (`willForgetAccount`). Si se cerró con la app cerrada, se nota con la primera petición.
    var hasSession: Bool { access.context != nil }

    /// Empieza una vuelta de la sincronización: hay sesión y se sabe de quién es.
    private func roundStarted() {
        if wasClosed {
            wasClosed = false
            loaders.values.forEach { $0.invalidate() }
            resetPages()
        }
        refreshSidebar()
        // El país de la cuenta o el idioma del Mac pueden haber cambiado desde el último arranque.
        Task { [access] in await access.verifyStorefront() }
    }

    /// Pone al día lo de la barra lateral que no trae la sincronización.
    func refreshSidebar() {
        sidebar.refresh()
        pins.refresh()
        account.refresh()
    }

    public func motionVideo(for source: MotionSource) async -> URL? {
        await motionVideos.video(for: source)
    }

    // MARK: Reproducir

    public func play(_ track: TrackRow, in route: Route) {
        if track.isVideo {
            if track.isPlayable { videos?.open(VideoItem(id: track.id, title: track.title, artist: track.artist)) }
            return
        }
        // La página pulsada está montada: su contenido sale de memoria, sin leer el disco.
        let state = cachedState(for: route)
        if player?.play(track, in: state?.content, routeName: route.name) == true { addRest(of: route, after: state) }
    }

    public func prepare(_ track: TrackRow, in route: Route) { player?.prepare(track) }

    public func cancelPreparation(of track: TrackRow) { player?.cancelPreparation(of: track) }

    public func preparePlayAll(in route: Route, isInside: Bool) {
        // Solo si ya está en memoria: pasar el ratón no lee del disco.
        prepareFirst(of: loaders[route]?.cachedState()?.content, for: "page:\(route.name)", isInside: isInside)
    }

    public func preparePlay(_ card: MediaCard, isInside: Bool) {
        let content: PageContent? = switch card.playable {
        case .track(let row): .tracks(title: card.title, [row])
        case .tracks(let rows): .tracks(title: card.title, rows)
        default: card.route.flatMap { loaders[$0]?.cachedState()?.content }
        }
        prepareFirst(of: content, for: "card:\(card.id)", isInside: isInside)
    }

    private func prepareFirst(of content: PageContent?, for id: String, isInside: Bool) {
        if isInside { player?.prepareFirst(of: content, for: id) } else { player?.cancelPreparation(for: id) }
    }

    public func playAll(in route: Route, shuffled: Bool) {
        let state = cachedState(for: route)
        // Para barajar hacen falta todas: con las primeras, sonarían siempre antes que las demás.
        if shuffled, state?.isPartial == true { return playWhenWhole(route, shuffled: true) }
        if player?.playAll(in: state?.content, shuffled: shuffled, routeName: route.name) == true { addRest(of: route, after: state) }
    }

    public func shuffle(_ card: MediaCard) {
        guard let player, let route = card.route else { return }
        if let state = cachedState(for: route), !state.isPartial, player.playAll(in: state.content, shuffled: true, from: card, routeName: route.name) { return }
        playWhenWhole(route, shuffled: true, from: card)
    }

    /// Reproduce la página cuando haya llegado entera, y mientras tanto lo dice.
    /// - Parameter card: la tarjeta con la que se ha pedido, si no ha sido desde la página: su botón enseña que suena.
    private func playWhenWhole(_ route: Route, shuffled: Bool, as arrangement: ListArrangement? = nil, from card: MediaCard? = nil) {
        guard let player else { return }
        let page = PlayableMapper.rows(in: cachedState(for: route)?.content)
        player.showLoading(card ?? MediaCard(id: route.name, title: page.title ?? "", artwork: page.artwork))
        player.cardTask?.cancel()
        player.cardTask = Task { [weak self] in
            let last = await self?.settled(route)
            let content = await Self.arranged(last?.content, as: arrangement)
            guard !Task.isCancelled else { return }
            guard player.playAll(in: content, shuffled: shuffled, from: card, routeName: route.name) else {
                player.cardFailed()
                self?.notices.send(last?.errorMessage ?? Strings.text("error.playback"))
                return
            }
            if last?.isPartial == true { self?.notices.send(Strings.text("error.incomplete")) }
        }
    }

    private static func arranged(_ content: PageContent?, as arrangement: ListArrangement?) async -> PageContent? {
        guard let content, let arrangement else { return content }
        return await arrangement.applied(to: content)
    }

    /// La página entera, o lo que haya llegado si no se puede traer el resto.
    private func settled(_ route: Route) async -> PageState? {
        var last: PageState?
        for await state in states(for: route) {
            last = state
            if state.isSettled { break }
        }
        return last
    }

    /// Lo que se acaba de poner puede no haber llegado entero: suena ya, y lo que falta entra en
    /// la cola en cuanto llegue: al final o, con el aleatorio de la barra puesto, mezclado con lo pendiente.
    private func addRest(of route: Route, after shown: PageState?) {
        if let shown, shown.isPartial { addRest(of: route, after: shown.content) }
    }

    /// - Parameter arrangement: cómo está puesta la lista que suena, si no es como llega: lo que falta va en su sitio.
    private func addRest(of route: Route, after shown: PageContent?, as arrangement: ListArrangement? = nil) {
        guard let player else { return }
        player.restTask = Task { [weak self] in
            let whole = await self?.settled(route), content = await Self.arranged(whole?.content, as: arrangement)
            guard !Task.isCancelled else { return }
            if arrangement == nil { player.appendRest(of: content, after: shown) } else { player.fillIn(content, after: shown) }
            if whole?.isPartial == true { self?.notices.send(Strings.text("error.incomplete")) }
        }
    }

    public func playNext(_ track: TrackRow, in route: Route) {
        player?.enqueue(track, in: cachedState(for: route)?.content, next: true)
    }

    public func playLast(_ track: TrackRow, in route: Route) {
        player?.enqueue(track, in: cachedState(for: route)?.content, next: false)
    }

    /// Pone en la cola un álbum o una playlist. Sus canciones se esperan todas: a medias, faltarían. Si no se
    /// pueden traer no se añade ninguna y se dice por qué: al volver a pedirlo no saldrán repetidas.
    public func enqueue(_ card: MediaCard, next: Bool) { enqueue(card, at: QueuePlace(next: next)) }

    public func enqueue(_ card: MediaCard, at place: QueuePlace) {
        guard let player, let route = card.route else { return }
        if let state = cachedState(for: route), !state.isPartial, player.enqueueAll(in: state.content, at: place) { return }
        player.enqueueAll(at: place) { [weak self] in
            guard let self else { return nil }
            let last = await settled(route)
            if last?.isPartial != true, !PlayableMapper.tracks(in: last?.content).isEmpty { return last?.content }
            if !Task.isCancelled { notices.send(last?.errorMessage ?? Strings.text("error.playback")) }
            return nil
        }
    }

    public func play(_ tracks: [TrackRow], from track: TrackRow?, shuffled: Bool, in route: Route, as arrangement: ListArrangement) {
        // Con otro orden, la primera puede no haber llegado todavía.
        if !arrangement.isWhole, track == nil, shuffled || !arrangement.keepsOrder { return playWhenWhole(route, shuffled: shuffled, as: arrangement) }
        let list = chosen(tracks, from: route)
        let isPlaying = if let track { player?.play(track, in: list, routeName: route.name) } else { player?.playAll(in: list, shuffled: shuffled, routeName: route.name) }
        if isPlaying == true, !arrangement.isWhole { addRest(of: route, after: list, as: arrangement) }
    }

    public func play(_ tracks: [TrackRow], in route: Route) {
        player?.playAll(in: chosen(tracks, from: route), shuffled: false, routeName: route.name)
    }

    public func enqueue(_ tracks: [TrackRow], in route: Route, next: Bool) { enqueue(tracks, in: route, at: QueuePlace(next: next)) }

    public func enqueue(_ tracks: [TrackRow], in route: Route, at place: QueuePlace) {
        player?.enqueueAll(in: chosen(tracks, from: route), at: place)
    }

    /// La página con solo esas canciones: su nombre es el «De …» de la cola y su carátula, la de las filas
    /// de un álbum, que no llevan la suya.
    private func chosen(_ tracks: [TrackRow], from route: Route) -> PageContent {
        let content = cachedState(for: route)?.content
        if case .detail(let header, _, _) = content { return .detail(header, tracks: tracks, more: []) }
        return .tracks(title: PlayableMapper.rows(in: content).title ?? "", tracks)
    }

    // MARK: Adónde se puede ir

    /// Lo que Apple ha contestado en esta sesión de lo que no se sabía.
    private var found: [String: MusicLinks] = [:] {
        didSet { knownLinks = [:] }
    }

    /// Lo ya contestado, hasta que cambie algo de la biblioteca. Son varias lecturas por canción, y la barra y la fila que
    /// tiene el ratón encima lo preguntan cada vez que se pintan.
    private var knownLinks: [LibraryTarget: MusicLinks] = [:]

    public func links(of target: LibraryTarget) -> MusicLinks {
        let target = shown(target)
        if let known = knownLinks[target] { return known }
        let links = MainThreadWait.allow("adónde lleva una fila: lecturas de una sola fila, que se recuerdan") { readLinks(of: target) }
        if knownLinks.count >= 200 { knownLinks = [:] }
        // Sin saber la tienda no hay dirección: no es la última palabra.
        if access.context != nil { knownLinks[target] = links }
        return links
    }

    private func readLinks(of target: LibraryTarget) -> MusicLinks {
        let store = library.store
        switch target {
        case .track(let track, _):
            return links(of: track)
        case .card(let card):
            if case .track(let track) = card.playable, card.route == nil { return links(of: track) }
            if let station = PlayableMapper.station(card) { return MusicLinks(address: address("station", station.id)) }
            switch card.route {
            case .artist(let id, let isLibrary):
                let catalogID = isLibrary ? ((try? store.artist(id: id)) ?? nil)?.catalogID : id
                return MusicLinks(address: address("artist", catalogID), station: catalogID.map { .artist($0) }, catalogPage: isLibrary ? catalogID.map { .artist(id: $0, library: false) } : nil)
            case .album(let id, false):
                let saved = savedAlbum(LibraryItemKey(id: id, catalogID: id))
                return MusicLinks(artists: found[id]?.artists ?? [], address: address("album", id), canFindMore: found[id] == nil, libraryAlbum: saved.library, catalogPage: saved.catalog)
            case .album(let id, true):
                let album = try? store.album(id: id), catalogID = album?.catalogID
                let signers = (try? Set(store.tracks(ofAlbum: id).compactMap(\.artistID)).sorted().compactMap { try store.artist(id: $0) }) ?? []
                let artists = album.flatMap { try? LibraryMapper.artists(signing: $0.artist, among: signers, in: store) } ?? []
                let known = artists.isEmpty ? catalogID.flatMap { found[$0]?.artists } ?? [] : artists
                let saved = savedAlbum(LibraryItemKey(id: id, catalogID: catalogID))
                return MusicLinks(artists: known, address: address("album", catalogID), canFindMore: known.isEmpty && catalogID != nil, libraryAlbum: saved.library, catalogPage: saved.catalog)
            case .playlist(let id, let isLibrary):
                let member = try? store.membership(ofPlaylist: LibraryItemKey(id: id, catalogID: isLibrary ? nil : id)), saved = member.flatMap { try? store.playlist(id: $0.id) }
                // La del catálogo es la misma página, pero de una playlist propia no hay más que la suya.
                let catalogPage: Route? = saved?.canEdit == false ? saved?.catalogID.map { .playlist(id: $0, library: false) } : nil
                return MusicLinks(address: address("playlist", isLibrary ? saved?.catalogID : id), catalogPage: catalogPage)
            default:
                return MusicLinks()
            }
        }
    }

    /// Las dos páginas de un álbum que está en la biblioteca. Ninguna si no está: como en Música, sin él no se ofrece
    /// verlo en un sitio ni en el otro.
    private func savedAlbum(_ key: LibraryItemKey) -> (library: Route?, catalog: Route?) {
        guard let member = try? library.store.membership(ofAlbum: key) else { return (nil, nil) }
        return (.album(id: member.id, library: true), member.catalogID.map { .album(id: $0, library: false) })
    }

    private func links(of track: TrackRow) -> MusicLinks {
        let store = library.store
        let saved = (try? store.song(id: track.id)) ?? nil
        let catalogNumber = MusicID.catalogNumber(track.id) ?? saved?.catalogID
        let playlists = ((try? store.playlists(containing: LibraryItemKey(id: track.id, catalogID: catalogNumber))) ?? []).map { LibraryPlaylistChoice(id: $0.id, name: $0.name) }
        guard let catalogID = catalogNumber else {
            let member = saved?.isInLibrary == true ? saved : nil
            return MusicLinks(
                album: track.albumRoute ?? saved?.albumID.map { .album(id: $0, library: true) }, artists: track.artists + signers(of: track, saved: saved),
                libraryAlbum: member?.albumID.flatMap { savedAlbum(LibraryItemKey(id: $0)).library }, libraryArtist: member?.artistID.map { .artist(id: $0, library: true) }, playlists: playlists
            )
        }
        // La fila puede ser la del catálogo de una canción que está en la biblioteca con otro identificador.
        let member = (try? store.membership(ofSong: LibraryItemKey(id: track.id, catalogID: catalogID))).flatMap { try? store.song(id: $0.id) }
        let pages = member?.albumID.map { savedAlbum(LibraryItemKey(id: $0)) }
        let answer = found[catalogID]
        let album = track.albumRoute ?? saved?.albumID.map { .album(id: $0, library: true) } ?? answer?.album
        var artists = track.artists
        if artists.isEmpty { artists = signers(of: track, saved: saved) }
        if artists.isEmpty { artists = answer?.artists ?? [] }
        // Los vídeos no son de ningún álbum y se piden de otra forma.
        let isVideo = track.isVideo || saved?.playParameters?.kind == "musicVideo" || (!track.artists.isEmpty && track.albumRoute == nil)
        return MusicLinks(
            album: album, artists: artists, address: address(isVideo ? "music-video" : "song", catalogID),
            canFindMore: !isVideo && answer == nil && (album == nil || artists.isEmpty), station: isVideo ? nil : .song(catalogID),
            libraryAlbum: isVideo ? nil : pages?.library, catalogPage: isVideo ? nil : pages?.catalog,
            libraryArtist: member?.artistID.map { .artist(id: $0, library: true) }, playlists: playlists
        )
    }

    private func signers(of track: TrackRow, saved: LibrarySong?) -> [ArtistLink] {
        guard let saved, let artists = try? library.store.artists(ofSong: saved.id) else { return [] }
        return (try? LibraryMapper.artists(signing: saved.artist, among: artists, in: library.store)) ?? []
    }

    /// `music.apple.com/es/song/1848167528` lleva a la página de verdad, con el nombre incluido.
    private func address(_ kind: String, _ id: String?) -> URL? {
        guard let id, let storefront = access.context?.storefront else { return nil }
        return URL(string: "https://music.apple.com/\(storefront)/\(kind)/\(id)")
    }

    public func findLinks(of target: LibraryTarget) async -> MusicLinks? {
        let known = links(of: target)
        guard known.canFindMore, let id = known.address?.lastPathComponent else { return known }
        do {
            let client = try await access.ready().client
            if case .card(let card) = target, card.route != nil {
                found[id] = MusicLinks(artists: DisplayMapper.links(try await client.fetch(.catalogAlbumLinks(id: id)).data.first?.artists))
            } else {
                let song = try await client.fetch(.catalogSongLinks(id: id)).data.first
                found[id] = MusicLinks(album: song?.albums?.data.first.map { .album(id: $0.id, library: false) }, artists: DisplayMapper.links(song?.artists))
            }
            return links(of: target)
        } catch {
            notices.send(ErrorText.describe(error))
            return nil
        }
    }

    // MARK: Obtener información

    /// Lo que añaden la biblioteca local y, si está guardada, la página de su álbum o de su playlist en el
    /// catálogo. No pide nada: lo que no esté en el disco se queda sin saber.
    public func completeInfo(_ known: ItemInfo, of target: LibraryTarget) async -> ItemInfo {
        guard let subject = InfoMapper.subject(of: target) else { return known }
        let store = library.store
        var info = known
        // Lo del catálogo cuya página puede estar guardada, y la canción que se busca en ella.
        var album: String?, playlist: String?, trackID: String?
        switch subject {
        case .track(let track):
            let id = MusicID.catalogNumber(track.id)
            // Vista en el catálogo, puede estar también en la biblioteca, con otro identificador.
            let saved = (try? store.song(id: track.id) ?? store.membership(ofSong: .init(id: track.id, catalogID: id)).flatMap { try store.song(id: $0.id) }) ?? nil
            if let saved { info = InfoMapper.adding(saved, to: info) }
            trackID = id ?? saved?.catalogID
            switch links(of: track).album {
            case .album(let id, false): album = id
            case .album(let id, true): album = ((try? store.album(id: id)) ?? nil)?.catalogID
            default: break
            }
        case .album(let id, true):
            guard let saved = (try? store.album(id: id)) ?? nil else { break }
            info = InfoMapper.adding(saved, tracks: (try? store.tracks(ofAlbum: id)) ?? [], to: info)
            album = saved.catalogID
        case .album(let id, false):
            // De la copia de la biblioteca solo vale cuándo se añadió: puede no estar entero, y manda el catálogo.
            if let copy = (try? store.membership(ofAlbum: .init(id: id, catalogID: id)).flatMap { try store.album(id: $0.id) }) ?? nil {
                info.dateAdded = info.dateAdded ?? copy.dateAdded
                info.isInLibrary = info.isInLibrary ?? true
            }
            album = id
        case .playlist(let id, true):
            if let saved = (try? store.playlist(id: id)) ?? nil { info = InfoMapper.adding(saved, to: info) }
        case .playlist(let id, false):
            if let copy = (try? store.membership(ofPlaylist: .init(id: id, catalogID: id)).flatMap { try store.playlist(id: $0.id) }) ?? nil {
                info.dateAdded = info.dateAdded ?? copy.dateAdded
                info.isInLibrary = info.isInLibrary ?? true
            }
            playlist = id
        }
        guard let context = access.context else { return info }
        if let album {
            var page = await InfoMapper.saved(APIRequest<Page<Album>>.catalogAlbumPage(id: album), context: context, in: cache)
            // Saved by an earlier version, and not opened since.
            if page == nil { page = await InfoMapper.saved(APIRequest<Page<Album>>.catalogAlbumPage(id: album, popularity: false), context: context, in: cache) }
            if let page { info = InfoMapper.adding(page, to: info, trackID: trackID) }
        }
        // El compositor también viene en la página de la playlist en la que se ha visto.
        if info.composer == nil, trackID != nil, case .track(_, .playlist(let id, false)) = target { playlist = id }
        if let playlist, let page = await InfoMapper.saved(APIRequest<Page<Playlist>>.catalogPlaylistPage(id: playlist), context: context, in: cache) {
            info = InfoMapper.adding(page, to: info, trackID: trackID)
        }
        return info
    }

    /// Los de una canción del catálogo. Se guardan un día: no cambian, y sin red valen los de la última vez.
    public func credits(of target: LibraryTarget) -> CreditsRequest? {
        // Lo que puede dar una emisora es lo mismo: una canción que está en el catálogo.
        guard case .song(let id) = links(of: target).station else { return nil }
        return { [access, cache] in
            let recipe = ListRecipe(first: .songCredits(catalogID: id), freshness: .seconds(86_400), render: InfoMapper.credits)
            let saved = access.context.flatMap { RecipeRunner.cached(recipe, context: $0, cache: cache) }
            if let saved, saved.isComplete, .seconds(saved.age) < recipe.freshness { return .found(saved.output) }
            do {
                let ready = try await access.ready()
                return .found(try await RecipeRunner.load(recipe, client: ready.client, context: ready.context, cache: cache) ?? [])
            } catch MusicAPIError.http(status: 404, _) {
                return .found([])
            } catch {
                return saved.map { .found($0.output) } ?? .failed(ErrorText.describe(error))
            }
        }
    }

    // MARK: Reproducir tarjetas

    public func play(_ card: MediaCard) { play(card, orElse: []) }

    /// Reproduce un álbum, una playlist o una emisora desde su tarjeta, sin entrar en ella.
    public func play(_ card: MediaCard, orElse others: [MediaCard]) {
        // Ha acabado con la página a la vista.
        if card.isOffAir(at: now()) {
            notices.send(Strings.text("error.offAir"))
            return
        }
        if case .video(let item) = card.playable {
            videos?.open(item)
            return
        }
        guard let player else { return }
        start(card, with: player) { [weak self] isLast in
            guard let self, let next = others.first else { return false }
            Metrics.event("player.fallback", next.id)
            self.play(next, orElse: isLast ? [] : Array(others.dropFirst()))
            return true
        }
    }

    /// - Parameter fallback: qué hacer si no llega a sonar (`PlayerCoordinator.fallback`).
    private func start(_ card: MediaCard, with player: PlayerCoordinator, fallback: @escaping @MainActor (_ isLast: Bool) -> Bool) {
        defer { player.fallback = fallback }
        // Una canción suelta (resultados de búsqueda, listas de éxitos) suena ella sola.
        if case .track(let row) = card.playable {
            player.play(row, in: nil, routeName: "card")
            return
        }
        if case .tracks(let rows) = card.playable {
            player.playAll(in: .tracks(title: card.title, rows), shuffled: false, from: card, routeName: "card")
            return
        }
        if PlayableMapper.station(card) != nil { return player.playStation(card) }
        guard let route = card.route else { return }
        // Si la página ya está guardada, suena en el acto.
        let saved = cachedState(for: route)
        if player.playAll(in: saved?.content, shuffled: false, from: card, routeName: route.name) { return addRest(of: route, after: saved) }
        player.showLoading(card)
        player.cardTask?.cancel()
        player.cardTask = Task { [weak self] in
            guard let self else { return }
            var message: String?
            for await state in self.states(for: route) {
                if Task.isCancelled { return }
                if player.playAll(in: state.content, shuffled: false, from: card, routeName: route.name) {
                    player.fallback = fallback
                    self.addRest(of: route, after: state)
                    return
                }
                // Ha llegado la página y no tiene nada reproducible, o ha fallado sin nada guardado.
                message = state.errorMessage
                if state.isSettled { break }
            }
            guard !Task.isCancelled, !fallback(false) else { return }
            player.cardFailed()
            self.notices.send(message ?? Strings.text("error.playback"))
        }
    }

    // MARK: Emisoras

    public func createStation(from seed: MusicLinks.StationSeed, of target: LibraryTarget) {
        guard player != nil else { return }
        // Mientras llega se ve ya de quién es, como al pulsar una tarjeta.
        let shown = switch target {
        case .track(let track, let route):
            MediaCard(id: "station:\(track.id)", title: track.title, subtitle: track.artist, artwork: track.artwork ?? PlayableMapper.rows(in: loaders[route]?.cachedState()?.content).artwork)
        case .card(let card): MediaCard(id: "station:\(card.id)", title: card.title, subtitle: card.subtitle, artwork: card.artwork)
        }
        createStation(showing: shown) { [weak self] in try await self?.station(from: seed) }
    }

    /// - Parameter load: la pide a Apple. `nil`: no la tiene. Cancelar no siempre llega a tiempo de pararla: si ya
    ///   había contestado, lo que devuelve no se usa.
    func createStation(showing shown: MediaCard, load: @escaping @MainActor () async throws -> MediaCard?) {
        guard let player else { return }
        player.showLoading(shown)
        player.cardTask?.cancel()
        player.cardTask = Task { [weak self] in
            var problem = Strings.text("error.noStation")
            do {
                if let card = try await load() {
                    guard !Task.isCancelled, let self else { return }
                    player.playStation(card)
                    return notices.send(.stationPlaying(card.title))
                }
            } catch {
                problem = "\(Strings.text("error.station")) \(ErrorText.describe(error))"
            }
            guard !Task.isCancelled else { return }
            player.cardFailed()
            self?.notices.send(problem)
        }
    }

    /// `nil`: Apple no la tiene.
    private func station(from seed: MusicLinks.StationSeed) async throws -> MediaCard? {
        let client = try await access.ready().client
        let (request, id): (APIRequest<Page<Station>>, String) = switch seed {
        case .song(let id): (.songStation(catalogID: id), id)
        case .artist(let id): (.artistStation(catalogID: id), id)
        }
        func first(_ request: APIRequest<Page<Station>>) async throws -> MediaCard? {
            do {
                return try await client.fetch(request).data.lazy.compactMap { DisplayMapper.card(.station($0)) }.first { PlayableMapper.station($0) != nil }
            } catch MusicAPIError.http(status: 404, _) {
                return nil
            }
        }
        if let card = try await first(request) { return card }
        // La misma, por su nombre.
        return try await first(.seededStation(catalogID: id))
    }

    /// Busca en la biblioteca local mientras se escribe. No toca la red y cuesta menos de 1 ms, así
    /// que se puede llamar con cada letra desde el hilo principal.
    public func searchLibrary(_ text: String, limitPerKind: Int = 20) -> LibrarySearchContent {
        (try? library.store.search(text, limitPerKind: limitPerKind)).map(LibrarySearchContent.init) ?? LibrarySearchContent()
    }

    /// Número de páginas montadas en memoria.
    var loadedRouteCount: Int { loaders.count }

    /// Alguna página está pidiendo datos.
    var isLoading: Bool { loaders.values.contains(where: \.isLoading) }

    // MARK: Cargadores

    private func loader(for route: Route) -> any RouteLoading {
        recency.removeAll { $0 == route }
        recency.append(route)
        if let loader = loaders[route] { return loader }
        let loader: any RouteLoading
        if let page = LibraryPage(route) {
            loader = LibraryRouteLoader(name: route.name, page: page, library: library, popularity: popularity) { [unowned self] in apiLoader(for: $0 ?? route) }
        } else {
            loader = apiLoader(for: route)
        }
        loaders[route] = loader
        evict()
        return loader
    }

    private func apiLoader(for route: Route) -> any RouteLoading {
        let recipe = recipes(route)
        // Los videoclips no están en la biblioteca local.
        let videos = route == .libraryMusicVideos || route == .pins ? Videos(areAll: route == .libraryMusicVideos) { [weak self] in self?.editor?.videos } : nil
        return makeLoader(
            recipe, name: route.name, library: route == .pins || route == .madeForYou ? library.store : nil, videos: videos,
            present: route == .pins ? { [pinPresenter] in pinPresenter.content($0) } : { $0 }
        )
    }

    private func makeLoader<Recipe: PageRecipe<PageContent>>(
        _ recipe: Recipe, name: String, library: LibraryStore?, videos: Videos?, present: @escaping (PageContent) -> PageContent
    ) -> any RouteLoading {
        RouteLoader(name: name, recipe: recipe, access: access, cache: cache, library: library, videos: videos, now: { [weak self] in self?.now() ?? Date() }, present: present)
    }

    /// Suelta las páginas menos usadas que nadie está mirando.
    private func evict() {
        var excess = loaders.count - capacity
        guard excess > 0 else { return }
        for route in recency.dropLast() where excess > 0 {
            guard let loader = loaders[route], !loader.isBusy else { continue }
            loaders[route] = nil
            excess -= 1
        }
        recency.removeAll { loaders[$0] == nil }
    }

    /// Suelta todas las páginas montadas que nadie está mirando ni cargando. Volver a una de ellas
    /// la lee otra vez del disco. Devuelve cuántas ha soltado.
    @discardableResult
    func releaseIdlePages() -> Int {
        let idle = loaders.filter { !$0.value.isBusy }.map(\.key)
        for route in idle { loaders[route] = nil }
        recency.removeAll { loaders[$0] == nil }
        return idle.count
    }

    private func libraryChanged(_ changes: Set<LibraryChange>) {
        knownLinks = [:]
        let changes = withProvisionalIDs(changes)
        loaders.values.forEach { $0.libraryChanged(changes) }
        if changes.contains(.songs) {
            playCounts.songsChanged()
            refreshSongOrderSoon()
        }
        sidebar.libraryChanged(changes)
        // Lo fijado puede haber dejado de estar en la biblioteca.
        pins.presentAgain()
    }

    /// Apple ha contestado a una orden.
    private func answered(_ changes: Set<LibraryChange>) {
        libraryChanged(changes)
        guard changes.contains(.pins) else { return }
        pins.refresh(force: true)
        if let page = loaders[.pins], page.isBusy { page.reload() }
    }

    /// Los avisos llevan el identificador de Apple, y la página de una playlist recién creada sigue abierta con el
    /// provisional: sin esto no se repinta, y mover en ella da por cambiado lo que no se ve.
    private func withProvisionalIDs(_ changes: Set<LibraryChange>) -> Set<LibraryChange> {
        changes.reduce(into: changes) { all, change in
            guard case .playlist(let id) = change else { return }
            all.formUnion(library.store.provisionalPlaylistIDs(of: id).map { .playlist(id: $0) })
        }
    }

    private func libraryEdited(_ changes: Set<LibraryChange>) {
        knownLinks = [:]
        let changes = withProvisionalIDs(changes)
        loaders.values.forEach { $0.libraryEdited(changes) }
        if changes.contains(.songs) {
            playCounts.songsChanged()
            refreshSongOrderSoon()
        }
        sidebar.libraryChanged(changes)
        pins.presentAgain()
    }

    // MARK: Editar la biblioteca

    /// Un álbum que se ha quitado de la biblioteca con su página abierta se sigue viendo en ella, pero es el del
    /// catálogo: las órdenes son para ese, y así se puede volver a añadir.
    private func shown(_ target: LibraryTarget) -> LibraryTarget {
        guard case .card(var card) = target, let route = card.route, let other = loaders[route]?.shownInstead else { return target }
        card.route = other
        return .card(card)
    }

    public var canEditLibrary: Bool { editor?.isEnabled == true }

    public func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? {
        // Un menú se abre ya hecho: esperarlo fuera lo enseñaría a medias.
        MainThreadWait.allow("menú que se abre") { editor?.menu(for: shown(target)) }
    }

    public func librarySelection(of tracks: [TrackRow], in route: Route) -> LibrarySelection {
        MainThreadWait.allow("menú que se abre") { editor?.selection(of: tracks, in: route) } ?? LibrarySelection()
    }

    public func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) {
        if case .card(let card) = shown(target), let route = card.route, editor?.needsPage(of: card, for: command) == true { return addWhole(route, command) }
        // La página de la que sale, o la de la tarjeta, si está montada: de ella salen la carátula
        // del álbum y sus canciones.
        let route: Route? = switch target {
        case .track(_, let route): route
        case .card(let card): card.route
        }
        let shown = shown(target), content = route.flatMap { loaders[$0]?.cachedState()?.content }
        guard let editor, editor.isEnabled else { return }
        var settle: (@MainActor () async -> Void)?
        if case .setFavorite(let value) = command { settle = favoriteFeed.expect(shown, value) }
        editor.submit { [settle] in
            await $0.perform(command, on: shown, content: content)
            await settle?()
        }
    }

    /// Mete en una playlist todas las canciones de una página. Se esperan todas: a medias, faltarían sin que se notara.
    private func addWhole(_ route: Route, _ command: LibraryCommand) {
        let generation = pageGeneration
        // Una playlist larga puede tardar segundos en llegar: se dice que se está en ello.
        let work = cachedState(for: route)?.isSettled == true ? nil : LibraryNotice.working(Strings.text("edit.addingTracks"))
        if let work { notices.send(work) }
        Task { [weak self] in
            let last = await self?.settled(route), rows = PlayableMapper.rows(in: last?.content).rows
            if let work { self?.notices.send(work.ended) }
            // Con otra cuenta, la playlist ya no es la que se eligió.
            guard let self, pageGeneration == generation else { return }
            guard last?.isPartial == false, !rows.isEmpty else { return notices.send(last?.errorMessage ?? Strings.text("edit.addTracks")) }
            editor?.submit { await $0.perform(command, on: rows, route: route, content: last?.content) }
        }
    }

    public func editLibrary(_ command: LibraryCommand, on tracks: [TrackRow], in route: Route) {
        let content = loaders[route]?.cachedState()?.content
        editor?.submit { await $0.perform(command, on: tracks, route: route, content: content) }
    }

    public func organizeSidebar(_ command: SidebarCommand) { editor?.submit { await $0.organize(command) } }

    public func canReorderTracks(in route: Route) -> Bool {
        guard case .playlist(let id, true) = route else { return false }
        return editor?.reorderable(playlist: id) != nil
    }

    public func moveTracks(at places: IndexSet, to destination: Int, of shown: [TrackRow], in route: Route) -> Bool {
        guard case .playlist(let id, true) = route, let editor, editor.reorderable(playlist: id) != nil else { return false }
        (loaders[route] as? LibraryRouteLoader)?.moveTracks(at: places, to: destination, of: shown.map(\.id))
        editor.submit { await $0.moveTracks(at: places, to: destination, of: shown.map(\.id), inPlaylist: id) }
        return true
    }

    public func libraryNotices() -> AsyncStream<LibraryNotice> {
        notices.notices()
    }

    // MARK: Favoritos

    public var favorites: FavoriteMarks? { favoriteFeed.marks }

    public func loadFavorite(of track: TrackRow, at index: Int, in route: Route) {
        loaders[route]?.songAppeared()
        favoriteFeed.show(track, at: index) { PlayableMapper.rows(in: loaders[route]?.cachedState()?.content).rows }
    }

    public func loadFavorite(ofArtist id: String) { favoriteFeed.show(artist: id) }

    /// Primero el disco: si la app se cierra a mitad, al abrirla se vuelve a empezar por aquí. Lo que se
    /// pidió con la cuenta anterior ya no se puede guardar, aunque llegue después (`ResponseCache.Ticket`).
    private func willForgetAccount(_ change: LibraryService.AccountChange) async {
        // La letra es igual para todas las cuentas. En una sin emisora la duda se repite en cada arranque: borrarla
        // dejaría sin letra, al quedarse sin conexión, a quien la vio ayer. Si el token cambia o la cuenta es otra, se borra.
        let isUsualDoubt = change == .unknown(isNewToken: false)
        // The popular songs of an album are also the same for everyone, and say less than the library, which stays too.
        var kept = isUsualDoubt ? [PopularityFeed.keyPrefix] : [], oldKeys: [String] = []
        if let context = access.context {
            // Hasta el 30-12-2026 la emisora personal y la letra se guardaban con su clave de catálogo: también hay
            // que borrarlas. La letra cuelga de su canción, así que se van además las fichas sueltas de canciones, que
            // se vuelven a pedir.
            let songs = "/v1/catalog/\(context.storefront)/songs/"
            oldKeys = [APIRequest.personalStation.resolved(storefront: context.storefront, language: context.language).cacheKey]
            // Dónde son los conciertos que se han abierto dice dónde está el usuario.
            if let concertDetailsPrefix { oldKeys.append(concertDetailsPrefix) }
            if isUsualDoubt { kept.append(RawRequest.personalCatalogPrefix + songs) } else { oldKeys.append(songs) }
        }
        if change == .closed { access.forget() }
        // Si no se puede borrar, el almacén lo apunta y crea la base de nuevo en el próximo arranque.
        _ = try? await cache.removeAll(withPrefix: RawRequest.accountPrefix, except: kept)
        for prefix in oldKeys { _ = try? await cache.removeAll(withPrefix: prefix) }
        // Las imágenes no llevan nombre: se borran todas, salvo en esa misma duda, que obligaría a bajarlas en cada
        // arranque.
        if !isUsualDoubt { await forgetArtwork() }
        pins.reset()
        account.reset()
    }

    /// Lo montado en memoria se suelta antes de esperar a la red.
    private func didForgetAccount(_ change: LibraryService.AccountChange) async {
        wasClosed = change == .closed
        knownLinks = [:]
        switch change {
        case .closed, .another:
            player?.forgetAccount()
            mixer?.forget()
            forgetSearches()
            videos?.close()
        // Puede ser la de siempre con el token renovado, por ejemplo al caducar el del vídeo que se está viendo.
        case .unknown:
            player?.cancelAdditions()
            player?.cancelLoading()
        }
        sidebar.reset(change)
        editor?.videos.reset()
        // Después de vaciar la biblioteca: antes volvería a leer de ella las estrellas de la anterior.
        favoriteFeed.reset()
        popularity.reset()
        playCounts.reset()
        loaders.values.forEach { $0.invalidate() }
        // Al arrancar sin saber de quién es la cuenta, lo normal es que sea la de siempre: la página
        // abierta se vuelve a pedir, pero no se quita de la vista.
        if change != .unknown(isNewToken: false) { resetPages() }
        // An album opened while the library was being emptied has asked for its dots again, and its key names it.
        if change == .closed || change == .another { _ = try? await cache.removeAll(withPrefix: PopularityFeed.keyPrefix) }
        if change != .closed { await access.verifyStorefront(again: true) }
    }

    /// La cuenta ha cambiado de tienda: nada de lo montado vale.
    private func reset() {
        favoriteFeed.reset()
        popularity.reset()
        editor?.videos.reset()
        found = [:]
        loaders.values.forEach { $0.cancel() }
        loaders = [:]
        recency = []
        resetPages()
    }
}

private extension PageState {
    /// No hay que esperar más: está entera, o no se ha podido traer lo que falta.
    var isSettled: Bool { errorMessage != nil || (content != nil && !isPartial) }
}
