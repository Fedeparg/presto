import Foundation
import PrestoUI

/// Fuente de datos de mentira. La primera visita a una página tarda, como la red; las
/// siguientes salen de la caché y se revalidan.
///
/// Identificadores especiales para probar estados: `album:slow` tarda 60 s, `album:error`
/// falla, `album:error-settings` y `album:error-music` fallan y ofrecen ir a Ajustes o a la app Música, y `album:stale` tiene caché pero no se puede actualizar.
@MainActor
final class PreviewSource: PageSource {
    static let shared = PreviewSource()

    private(set) var prefetched: [Route] = []
    /// Páginas que se han vuelto a pedir con ⌘R.
    private(set) var reloaded: [Route] = []
    /// Páginas que se han pedido, con las veces que haya hecho falta.
    private(set) var requested: [Route] = []
    private(set) var played: [String] = []
    private let player = PreviewPlayer.shared
    /// Biblioteca de mentira para los menús de edición.
    let library = PreviewLibrary()
    private var cache: [Route: PageContent] = [:]
    /// Como la de quien aún no ha añadido nada: ni canciones ni nada en Inicio.
    var isLibraryEmpty = ProcessInfo.processInfo.environment["PRESTO_LIBRARY_EMPTY"] == "1" {
        didSet { cache = [:] }
    }
    /// Simula una red de unos 400 ms.
    var latency: Duration = .milliseconds(400)

    func cachedState(for route: Route) -> PageState? {
        // Lo encontrado en la biblioteca sale del disco, sin esperas.
        if case .shelf(let id, _) = route, id.hasPrefix("library-search") { return PageState(content: content(for: route)) }
        if case .album("stale", _) = route { return PageState(content: PreviewData.albumPage("3"), isRefreshing: true) }
        return cache[route].map { PageState(content: $0, isRefreshing: true) }
    }

    func states(for route: Route) -> AsyncStream<PageState> {
        requested.append(route)
        return AsyncStream { continuation in
            let task = Task {
                if let cached = cachedState(for: route) { continuation.yield(cached) }
                switch route {
                case .shelf(let id, _) where id.hasPrefix("search:") && id.contains("error"):
                    try await Task.sleep(for: latency)
                    continuation.yield(PageState(errorMessage: "The Internet connection appears to be offline."))
                    continuation.finish()
                    return
                case .album("slow", _): try await Task.sleep(for: .seconds(60))
                case .album("error", _), .album("stale", _):
                    try await Task.sleep(for: latency)
                    continuation.yield(PageState(errorMessage: "The Internet connection appears to be offline."))
                    continuation.finish()
                    return
                case .album("error-music", _):
                    try await Task.sleep(for: latency)
                    continuation.yield(PageState(errorMessage: "This Mac isn’t signed in to Apple Music. Sign in using the Music app.", errorFix: .musicApp))
                    continuation.finish()
                    return
                case .album("error-settings", _):
                    try await Task.sleep(for: latency)
                    continuation.yield(PageState(errorMessage: "You’re signed out of Presto. Sign in from Settings.", errorFix: .prestoSettings))
                    continuation.finish()
                    return
                default: try await Task.sleep(for: latency)
                }
                if route == .librarySongs, cache[route] == nil, !isLibraryEmpty {
                    // La biblioteca llega por partes.
                    for count in [100, 1000] {
                        continuation.yield(PageState(content: PreviewData.songs(count), isRefreshing: true, isPartial: true))
                        try await Task.sleep(for: .milliseconds(150))
                    }
                }
                // Una playlist propia se queda como la haya dejado quien la ha ordenado.
                let content = canReorderTracks(in: route) ? cache[route] ?? content(for: route) : content(for: route)
                cache[route] = content
                continuation.yield(PageState(content: content))
                if canReorderTracks(in: route) { openPlaylists[route] = continuation } else { continuation.finish() }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Quien recarga se acaba de suscribir, y con eso ya se pide otra vez: aquí solo se apunta.
    func reload(_ route: Route) { reloaded.append(route) }

    func prefetch(_ route: Route) {
        prefetched.append(route)
        guard cache[route] == nil else { return }
        Task {
            try? await Task.sleep(for: latency)
            cache[route] = content(for: route)
        }
    }

    /// Vídeos de carátulas que se han pedido.
    private(set) var motionRequests = 0

    func motionVideo(for source: MotionSource) async -> URL? {
        motionRequests += 1
        try? await Task.sleep(for: latency)
        return await PreviewMotion.video(for: source)
    }

    /// La cuenta de mentira cambia sin soltar las páginas.
    func pageResets() -> AsyncStream<Void> { AsyncStream { $0.finish() } }
    var pageGeneration: Int { 0 }

    // MARK: Barra lateral

    private let playlistUpdates = AsyncStream<[SidebarPlaylist]>.makeStream()
    private let pinUpdates = AsyncStream<[SidebarPin]>.makeStream()
    /// La escuchan la barra lateral y la ventana de Ajustes.
    private var accountListeners: [UUID: AsyncStream<SidebarAccount?>.Continuation] = [:]
    private var account: SidebarAccount? = AccountSession(defaults: .standard).isSignedOut ? nil : PreviewData.account

    func cachedSidebar() -> SidebarContents { Showcase.isOn ? Showcase.sidebar : SidebarContents(playlists: sidebar.playlists, pins: sidebar.pins, account: account) }
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { playlistUpdates.stream }
    func sidebarPins() -> AsyncStream<[SidebarPin]> { pinUpdates.stream }
    func sidebarAccount() -> AsyncStream<SidebarAccount?> {
        let id = UUID(), (stream, continuation) = AsyncStream<SidebarAccount?>.makeStream()
        accountListeners[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { @MainActor in self?.accountListeners[id] = nil } }
        return stream
    }
    func changeAccount(_ account: SidebarAccount?) {
        self.account = account
        accountListeners.values.forEach { $0.yield(account) }
    }

    /// La que se organiza desde la interfaz.
    let sidebar = PreviewSidebar()

    /// Como si la sincronización trajera cambios.
    func changeSidebar(playlists: [SidebarPlaylist], pins: [SidebarPin]) {
        (sidebar.playlists, sidebar.pins) = (playlists, pins)
        showSidebar()
    }

    func showSidebar() {
        playlistUpdates.continuation.yield(sidebar.playlists)
        pinUpdates.continuation.yield(sidebar.pins)
    }

    // MARK: Orden de las canciones

    /// Las páginas abiertas de playlists propias, para enseñarles los cambios.
    private var openPlaylists: [Route: AsyncStream<PageState>.Continuation] = [:]

    func canReorderTracks(in route: Route) -> Bool { sidebar.isEditable(route) }

    func moveTracks(at places: IndexSet, to destination: Int, of shown: [TrackRow], in route: Route) -> Bool {
        guard canReorderTracks(in: route), case .detail(let header, var tracks, let more) = cache[route] ?? content(for: route), tracks.map(\.id) == shown.map(\.id) else { return false }
        let moved = places.map { tracks[$0] }
        for place in places.reversed() { tracks.remove(at: place) }
        tracks.insert(contentsOf: moved, at: destination - places.count { $0 < destination })
        let content = PageContent.detail(header, tracks: tracks.countingRepeats(), more: more)
        cache[route] = content
        openPlaylists[route]?.yield(PageState(content: content))
        return true
    }

    /// El puesto de una fila en su playlist, si se puede ordenar, y las que hay.
    func place(of track: TrackRow, in route: Route) -> (index: Int, tracks: [TrackRow])? {
        guard canReorderTracks(in: route), case .detail(_, let tracks, _) = cache[route] ?? content(for: route) else { return nil }
        return tracks.firstIndex { $0.id == track.id && $0.occurrence == track.occurrence }.map { ($0, tracks) }
    }

    // MARK: Reproducción

    func play(_ track: TrackRow, in route: Route) {
        played.append(track.id)
        let (tracks, header) = playable(in: route)
        player.start(tracks, at: tracks.firstIndex { $0.id == track.id } ?? 0, from: header)
    }

    func playAll(in route: Route, shuffled: Bool) { playAll(in: route, shuffled: shuffled, from: nil) }

    private func playAll(in route: Route, shuffled: Bool, from card: MediaCard?) {
        let (tracks, header) = playable(in: route)
        player.start(shuffled ? tracks.shuffled() : tracks, at: 0, from: header, isShuffled: shuffled, card: card)
    }

    func play(_ card: MediaCard) {
        if case .video(let item) = card.playable { return PreviewVideo.shared.open(item) }
        // Una canción suelta (sugerencias, mejores resultados) suena ella sola.
        if case .track(let row) = card.playable {
            played.append(row.id)
            return player.start([row], at: 0, from: nil)
        }
        if case .tracks(let rows) = card.playable { return player.start(rows, at: 0, from: nil, card: card) }
        switch card.route {
        case .station: player.startLive(card)
        case let route?: playAll(in: route, shuffled: false, from: card)
        case nil: break
        }
    }

    func play(_ card: MediaCard, orElse others: [MediaCard]) { play(card) }
    func shuffle(_ card: MediaCard) { if let route = card.route { playAll(in: route, shuffled: true, from: card) } }
    /// Aquí todo empieza a sonar en el acto: no hay nada que adelantar.
    func prepare(_ track: TrackRow, in route: Route) {}
    func cancelPreparation(of track: TrackRow) {}

    func playNext(_ track: TrackRow, in route: Route) { enqueue([track], in: route, at: .next) }
    func playLast(_ track: TrackRow, in route: Route) { enqueue([track], in: route, at: .last) }

    /// La lista tal como se ve: la cola es ella.
    func play(_ tracks: [TrackRow], from track: TrackRow?, shuffled: Bool, in route: Route, as arrangement: ListArrangement) {
        let playable = tracks.filter(\.isPlayable), start = track.flatMap { track in playable.firstIndex { $0.id == track.id && $0.occurrence == track.occurrence } } ?? 0
        guard !playable.isEmpty else { return }
        let queue = shuffled ? playable.shuffled() : playable
        played.append(queue[start].id)
        player.start(queue, at: start, from: self.playable(in: route).header, isShuffled: shuffled)
    }

    /// Varias elegidas en una lista: la cola son ellas.
    func play(_ tracks: [TrackRow], in route: Route) {
        played.append(contentsOf: tracks.prefix(1).map(\.id))
        player.start(tracks, at: 0, from: playable(in: route).header)
    }

    func enqueue(_ tracks: [TrackRow], in route: Route, next: Bool) { enqueue(tracks, in: route, at: QueuePlace(next: next)) }

    func enqueue(_ tracks: [TrackRow], in route: Route, at place: QueuePlace) {
        player.enqueue(tracks, artwork: playable(in: route).header?.artwork, at: place)
    }

    func enqueue(_ card: MediaCard, next: Bool) { enqueue(card, at: QueuePlace(next: next)) }

    func enqueue(_ card: MediaCard, at place: QueuePlace) {
        guard let route = card.route else { return }
        let (tracks, header) = playable(in: route)
        player.enqueue(tracks, artwork: header?.artwork, at: place)
    }

    /// La de mentira es la misma para todo.
    func createStation(from seed: MusicLinks.StationSeed, of target: LibraryTarget) {
        let name = switch target {
        case .track(let track, _): track.title
        case .card(let card): card.title
        }
        player.startLive(MediaCard(id: "ra.\(seed)", title: "Emisora de \(name)", route: .station(id: "ra.\(seed)")))
        library.tell(.stationPlaying("Emisora de \(name)"))
    }

    func links(of target: LibraryTarget) -> MusicLinks {
        let address = URL(string: "https://music.apple.com/es/")
        switch target {
        case .track(let track, _): return MusicLinks(album: track.albumRoute, artists: track.artists, address: address, canFindMore: track.albumRoute == nil, station: track.isVideo ? nil : .song(track.id))
        case .card(let card):
            if case .track(let track) = card.playable { return links(of: .track(track, route: .home)) }
            if case .album(let id, let isLibrary) = card.route {
                let isSaved = isLibrary || libraryMenu(for: target)?.membership == .canRemove
                return MusicLinks(
                    address: address, canFindMore: true, libraryAlbum: isSaved ? .album(id: id, library: true) : nil, catalogPage: isSaved ? .album(id: id, library: false) : nil
                )
            }
            if case .artist(let id, _) = card.route { return MusicLinks(station: .artist(id)) }
            return MusicLinks(address: address)
        }
    }

    func findLinks(of target: LibraryTarget) async -> MusicLinks? {
        try? await Task.sleep(for: .milliseconds(200))
        // El álbum que de verdad la tiene (`PreviewData.albumPage` pone catorce en cada uno): así
        // «Ir a la canción actual» llega a ella.
        var album = "7"
        if case .track(let track, _) = target, let number = Int(track.id.dropFirst("track-".count)) { album = "\(number / 14)" }
        return MusicLinks(album: .album(id: album, library: false), artists: [ArtistLink(name: PreviewData.artist(7), route: .artist(id: "7", library: false))])
    }

    private func playable(in route: Route) -> (tracks: [TrackRow], header: DetailHeader?) {
        switch cache[route] ?? content(for: route) {
        case .tracks(_, let tracks): (tracks.filter(\.isPlayable), nil)
        case .detail(let header, let tracks, _): (tracks.filter(\.isPlayable), header)
        case .shelves(_, let shelves): (shelves.filter { $0.id == "songs" }.flatMap(\.items).compactMap { if case .track(let row) = $0.playable { row } else { nil } }, nil)
        case .artist(let header, _): (header.highlights?.songs.filter(\.isPlayable) ?? [], nil)
        case .libraryArtist(let artist): (artist.tracks.filter(\.isPlayable), nil)
        default: ([], nil)
        }
    }

    private func content(for route: Route) -> PageContent {
        if Showcase.isOn { return Showcase.content(for: route) }
        if FluidityData.isOn, let content = FluidityData.content(for: route) { return content }
        if isLibraryEmpty, route == .librarySongs { return .tracks(title: PreviewText.songs, []) }
        if isLibraryEmpty, route == .home { return .shelves(title: PreviewText.home, []) }
        return switch route {
        case .home: PreviewData.home
        case .browse: .shelves(title: PreviewText.browse, (20..<30).map { PreviewData.shelf($0, title: "Selección \($0 - 19)") })
        case .radio: .shelves(title: PreviewText.radio, [Shelf(id: "stations", title: "Emisoras", items: (0..<12).map(PreviewData.station))])
        case .search: PreviewData.searchLanding
        case .recentlyAdded: .grid(title: PreviewText.recentlyAdded, (0..<60).map { PreviewData.album($0, library: true) })
        case .libraryArtists: .grid(title: PreviewText.artists, (0..<300).map(PreviewData.artistCard))
        case .libraryAlbums: .grid(title: PreviewText.albums, (0..<800).map { PreviewData.album($0, library: true) })
        case .librarySongs: PreviewData.songs(3000)
        case .libraryPlaylists: .grid(title: PreviewText.allPlaylists, (0..<30).map { PreviewData.playlistCard(20 + $0) })
        case .pins: .grid(title: PreviewText.pins, PreviewData.pins)
        case .libraryMusicVideos: .grid(title: PreviewText.musicVideos, (0..<9).map(PreviewData.video))
        case .concert(let id): PreviewConcerts.page(id)
        case .shelf(PreviewConcerts.listID, let title): .grid(title: title, PreviewConcerts.cards)
        case .madeForYou: .grid(title: PreviewText.madeForYou, (40..<47).map(PreviewData.playlistCard))
        case .album(let id, _): PreviewData.albumPage(id)
        case .playlist(let id, _): PreviewData.playlistPage(id)
        case .artist(let id, library: false): PreviewData.artistPage(id)
        case .artist(let id, library: true): PreviewData.savedArtist(id)
        case .station: .placeholder(title: "Emisora", message: "Las emisoras llegan en la fase 6.")
        case .shelf(let id, let title) where id.hasPrefix(PreviewSearch.librarySearchPrefix):
            .tracks(title: title, PreviewSearch.shared.librarySongs(String(id.dropFirst(PreviewSearch.librarySearchPrefix.count))))
        case .shelf(let id, let title) where id.hasPrefix(PreviewSearch.libraryAlbumsPrefix):
            .grid(title: title, PreviewSearch.shared.searchLibrary(title, limitPerKind: 500).albums)
        case .shelf(let id, let title) where id.hasPrefix(PreviewSearch.libraryArtistsPrefix):
            .grid(title: title, PreviewSearch.shared.searchLibrary(title, limitPerKind: 500).artists)
        case .shelf(let id, _) where id.hasPrefix("search:"): PreviewData.searchResults(String(id.dropFirst("search:".count)))
        case .shelf("top-songs", let title): .tracks(title: title, (0..<100).map { PreviewData.track(700 + $0 * 9) })
        case .shelf(let id, let title): .grid(title: title, (0..<40).map { PreviewData.album((Int(id) ?? 0) * 31 + $0) })
        }
    }
}
