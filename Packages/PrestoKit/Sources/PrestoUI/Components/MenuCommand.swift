import SwiftUI

/// Una orden del menú de una canción, un álbum o una playlist.
///
/// Los nombres son los de Música: están en `MusicUI.framework`, dentro de macOS, y los de la cola
/// también en https://support.apple.com/guide/music/musb1e6d1c76/mac.
enum MenuCommand: Hashable {
    case play
    /// Un álbum o una playlist, barajado.
    case shuffle
    case playNext
    case addToQueue
    case addToLibrary
    case addToPlaylist([LibraryPlaylistChoice])
    /// Lo marca (`true`) o lo desmarca.
    case favorite(Bool)
    /// Una emisora de Apple Music que parte de ella.
    case createStation(MusicLinks.StationSeed)
    /// Lo pone (`true`) o lo deshace.
    case suggestLess(Bool)
    case rename
    case pin(PinKind)
    case unpin(PinKind)
    /// Un puesto arriba o abajo entre los fijados.
    case movePin(LibraryMoves)
    /// Un puesto arriba o abajo en su playlist.
    case moveTrack(LibraryMoves)
    case moveToFolder(FolderMove)
    /// `nil`: hay que preguntarle a Apple cuál es.
    case goToAlbum(Route?)
    /// Con varios, un submenú. Vacío: hay que preguntarle a Apple quiénes son.
    case goToArtist([ArtistLink])
    /// El álbum, como está en la biblioteca: puede tener menos canciones que el del catálogo.
    case showInLibrary(Route)
    /// La página del catálogo de algo que está en la biblioteca.
    case showInCatalog(Route)
    case getInfo
    /// El nombre dice qué se comparte.
    case share(URL, L10n)
    case removeFromPlaylist
    case removeFromLibrary(isOwnPlaylist: Bool)

    var title: L10n {
        switch self {
        case .play: .play
        case .shuffle: .shuffle
        case .playNext: .playNext
        case .addToQueue: .playLast
        case .addToLibrary: .addToLibrary
        case .addToPlaylist: .addToPlaylist
        case .favorite(let value): value ? .addToFavorites : .removeFromFavorites
        case .createStation: .createStation
        case .suggestLess(let value): value ? .suggestLess : .undoSuggestLess
        case .rename: .renamePlaylist
        case .pin(let kind): kind.pin
        case .unpin(let kind): kind.unpin
        case .movePin(let direction), .moveTrack(let direction): direction == .up ? .moveUp : .moveDown
        case .moveToFolder: .moveToFolder
        case .goToAlbum: .goToAlbum
        case .goToArtist: .goToItsArtist
        case .showInLibrary: .showAlbumInLibrary
        case .showInCatalog: .showInAppleMusic
        case .getInfo: .getInfo
        case .share(_, let title): title
        case .removeFromPlaylist: .removeFromPlaylist
        case .removeFromLibrary(let isOwnPlaylist): isOwnPlaylist ? .deletePlaylist : .removeFromLibrary
        }
    }

    var kind: MenuKind {
        switch self {
        case .play: .play
        case .shuffle: .shuffle
        case .playNext: .playNext
        case .addToQueue: .addToQueue
        case .addToLibrary: .addToLibrary
        case .addToPlaylist: .addToPlaylist
        case .favorite: .favorite
        case .createStation: .createStation
        case .suggestLess: .suggestLess
        case .rename: .rename
        case .pin: .pin
        case .unpin: .unpin
        case .movePin: .movePin
        case .moveTrack: .moveTrack
        case .moveToFolder: .moveToFolder
        case .goToAlbum: .goToAlbum
        case .goToArtist: .goToArtist
        case .showInLibrary: .showInLibrary
        case .showInCatalog: .showInCatalog
        case .getInfo: .getInfo
        case .share: .share
        case .removeFromPlaylist: .removeFromPlaylist
        case .removeFromLibrary: .removeFromLibrary
        }
    }

    /// No pregunta nada ni lleva a otra página. Sin `default`: de cada orden nueva hay que decidirlo.
    var isInPlace: Bool {
        switch self {
        case .createStation, .addToLibrary, .favorite, .suggestLess, .pin, .unpin: true
        // Sonar ya suena.
        case .play, .shuffle, .playNext, .addToQueue: false
        // Mueven una fila, que no se ve.
        case .movePin, .moveTrack, .moveToFolder: false
        case .addToPlaylist, .rename, .goToAlbum, .goToArtist, .showInLibrary, .showInCatalog, .getInfo, .share, .removeFromPlaylist, .removeFromLibrary: false
        }
    }

    /// Las órdenes de algo, en los grupos y el orden de `MenuKind.order`. Lo que no se puede hacer no sale.
    ///
    /// - Parameters:
    ///   - page: la página en la que está: no se ofrece ir a ella.
    ///   - library: `nil` si la biblioteca no se puede editar.
    ///   - folder: adónde se puede llevar, si es una playlist de la barra lateral.
    ///   - isPinRow: es una fila de «Fijados», donde se ve en qué orden están. En las demás, moverlo no se notaría.
    static func groups(for target: LibraryTarget, on page: Route, links: MusicLinks, library: LibraryMenuState?, folder: FolderMove? = nil, isPinRow: Bool = false) -> [[MenuCommand]] {
        var offered: [MenuCommand] = []
        if target.isPlayable { offered.append(.play) }
        if target.isList { offered.append(.shuffle) }
        if target.isQueueable { offered += [.playNext, .addToQueue] }
        // De una canción retirada, tampoco.
        if let seed = links.station, target.track == nil || target.isPlayable { offered.append(.createStation(seed)) }
        if let library {
            switch library.membership {
            case .canAdd: offered.append(.addToLibrary)
            case .canRemove: offered.append(.removeFromLibrary(isOwnPlaylist: library.isOwnPlaylist))
            case nil: break
            }
            if let playlists = library.playlists { offered.append(.addToPlaylist(playlists)) }
            if let isFavorite = library.isFavorite { offered.append(.favorite(!isFavorite)) }
            if let isLess = library.isSuggestedLess { offered.append(.suggestLess(!isLess)) }
            if library.canRename { offered.append(.rename) }
            switch library.pin {
            case .canPin: offered.append(.pin(PinKind(target)))
            case .pinned(let moves):
                offered.append(.unpin(PinKind(target)))
                if isPinRow || page == .pins { offered += moves.each.map(MenuCommand.movePin) }
            case nil: break
            }
            offered += library.moves.each.map(MenuCommand.moveTrack)
            if let folder { offered.append(.moveToFolder(folder)) }
            if library.canRemoveFromPlaylist { offered.append(.removeFromPlaylist) }
        }
        offered += places(for: target, on: page, links: links)
        if target.hasInfo { offered.append(.getInfo) }
        if let address = links.address { offered.append(.share(address, target.shareTitle)) }
        return arranged(offered)
    }

    /// Adónde se puede ir desde ahí.
    private static func places(for target: LibraryTarget, on page: Route, links: MusicLinks) -> [MenuCommand] {
        var go: [MenuCommand] = []
        if target.track != nil {
            if let album = links.album {
                if album != page { go.append(.goToAlbum(album)) }
            } else if links.canFindMore, !page.isAlbum {
                go.append(.goToAlbum(nil))
            }
        }
        if !target.isPlaylist {
            let others = links.artists.filter { $0.route != page }
            // Sin saber quién es no se puede saber si es el de esta página.
            if let artist = target.artist {
                if artist.route != page { go.append(.goToArtist([artist])) }
            } else if !others.isEmpty || (links.artists.isEmpty && links.canFindMore && !page.isArtist) { go.append(.goToArtist(others)) }
        }
        // Si «Ir al álbum» ya lleva ahí, no se dice dos veces.
        if let album = links.libraryAlbum, album != page, album != links.album { go.append(.showInLibrary(album)) }
        if let route = links.catalogPage, route != page, route != links.album { go.append(.showInCatalog(route)) }
        return go
    }

    static func arranged(_ offered: [MenuCommand]) -> [[MenuCommand]] { MenuKind.arranged(offered, by: \.kind) }
}

/// Qué se fija: Música lo dice en la orden.
enum PinKind: Hashable {
    case song, video, album, playlist, artist

    init(_ target: LibraryTarget) {
        if target.isVideo { self = .video } else if target.track != nil { self = .song } else if target.artist != nil { self = .artist } else { self = target.isPlaylist ? .playlist : .album }
    }

    var pin: L10n {
        switch self {
        case .song: .pinSong
        case .video: .pinVideo
        case .album: .pinAlbum
        case .playlist: .pinPlaylist
        case .artist: .pinArtist
        }
    }

    var unpin: L10n {
        switch self {
        case .song: .unpinSong
        case .video: .unpinVideo
        case .album: .unpinAlbum
        case .playlist: .unpinPlaylist
        case .artist: .unpinArtist
        }
    }
}

extension LibraryMoves {
    /// Una a una, en el orden del menú.
    var each: [LibraryMoves] { [.up, .down].filter(contains) }
}

extension LibraryTarget {
    /// La canción, si es una: también una tarjeta puede serlo.
    var track: TrackRow? {
        switch self {
        case .track(let track, _): return track
        case .card(let card):
            if case .track(let track) = card.playable, card.route == nil { return track }
            return nil
        }
    }

    var isPlayable: Bool {
        if let track { return track.isPlayable }
        if case .card(let card) = self { return card.isPlayable }
        return false
    }

    /// Un videoclip, en una lista o en su tarjeta.
    var isVideo: Bool {
        if let track { return track.isVideo }
        if case .card(let card) = self, case .video = card.playable { return true }
        return false
    }

    /// Se puede poner en la cola, que aún no mezcla canciones y vídeos. Una emisora no se acaba: no va en ninguna.
    var isQueueable: Bool { isPlayable && !isVideo && !isStation }

    var isStation: Bool { if case .card(let card) = self { card.isStation } else { false } }

    /// Un álbum o una playlist: tiene canciones que barajar.
    var isList: Bool {
        guard case .card(let card) = self else { return false }
        switch card.route {
        case .album, .playlist: return true
        default: return false
        }
    }

    /// «Compartir álbum…»: Música dice qué se comparte.
    var shareTitle: L10n {
        if isStation { return .shareStation }
        if isVideo { return .shareVideo }
        if track != nil { return .shareSong }
        if artist != nil { return .shareArtist }
        return isPlaylist ? .sharePlaylist : .shareAlbum
    }

    /// El artista, si es la tarjeta de uno.
    var artist: ArtistLink? {
        if case .card(let card) = self, let route = card.route, route.isArtist { return ArtistLink(name: card.title, route: route) }
        return nil
    }

    /// Por quién se pregunta para saber adónde lleva: la tarjeta de un vídeo es lo mismo que su fila en una
    /// lista, que ya se sabe de quién es y cuál es su dirección.
    var linked: LibraryTarget {
        guard case .card(let card) = self, case .video(let item) = card.playable else { return self }
        return .track(TrackRow(id: item.catalogID ?? item.id, title: item.title, artist: item.artist, isVideo: true), route: .libraryMusicVideos)
    }

    var isPlaylist: Bool {
        if case .card(let card) = self, case .playlist = card.route { return true }
        return false
    }
}

extension Route {
    var isAlbum: Bool { if case .album = self { true } else { false } }
    var isArtist: Bool { if case .artist = self { true } else { false } }
}

extension RootModel {
    func menuCommands(for target: LibraryTarget, isPinRow: Bool = false) -> [[MenuCommand]] {
        let page = if case .track(_, let route) = target { route } else { shownRoute }
        var library = source.canEditLibrary ? source.libraryMenu(for: target) : nil
        if !showsOwnOrder(of: page) { library?.moves = [] }
        return MenuCommand.groups(for: target, on: page, links: source.links(of: target.linked), library: library, folder: folderMove(of: target), isPinRow: isPinRow)
    }

    func perform(_ command: MenuCommand, on target: LibraryTarget) {
        switch command {
        case .play:
            switch target {
            case .track(let track, let route): play(track, in: route)
            case .card(let card): source.play(card)
            }
        case .shuffle: if case .card(let card) = target { source.shuffle(card) }
        case .playNext: enqueue(target, next: true)
        case .addToQueue: enqueue(target, next: false)
        case .createStation(let seed): source.createStation(from: seed, of: target)
        case .addToLibrary: source.editLibrary(.addToLibrary, on: target)
        // Se elige en su submenú.
        case .addToPlaylist: break
        case .favorite(let value): source.editLibrary(.setFavorite(value), on: target)
        case .suggestLess(let value): source.editLibrary(.suggestLess(value), on: target)
        case .rename: editing.ask(.rename(target, current: target.name))
        case .pin: source.editLibrary(.pin, on: target)
        case .unpin: source.editLibrary(.unpin, on: target)
        case .movePin(let direction): source.editLibrary(.movePin(direction), on: target)
        case .moveTrack(let direction): source.editLibrary(.moveInPlaylist(direction), on: target)
        // Se elige en su submenú.
        case .moveToFolder: break
        case .goToAlbum(let route):
            if let route { open(route) } else { openWhenFound(target, orSay: .songAlbumNotFound) { $0.album } }
        case .goToArtist(let artists):
            if let artist = artists.first { open(artist.route) } else { openWhenFound(target, orSay: .songArtistNotFound) { $0.artists.first?.route } }
        case .showInLibrary(let route), .showInCatalog(let route): open(route)
        case .getInfo: showInfo(of: target)
        // Se elige en su submenú.
        case .share: break
        case .removeFromPlaylist: source.editLibrary(.removeFromPlaylist, on: target)
        case .removeFromLibrary(let isOwnPlaylist): editing.ask(.remove(target, name: target.name, isOwnPlaylist: isOwnPlaylist))
        }
    }

    private func enqueue(_ target: LibraryTarget, next: Bool) {
        switch target {
        case .track(let track, let route):
            if next { source.playNext(track, in: route) } else { source.playLast(track, in: route) }
        case .card(let card):
            if let track = target.track { return enqueue(.track(track, route: navigation.current.route), next: next) }
            source.enqueue(card, next: next)
        }
    }

    /// Le pregunta a Apple adónde hay que ir, y si no lo sabe lo dice; de los fallos avisa `findLinks`.
    /// Si mientras tanto se ha cambiado de página o, en Artistas, de artista, ya no va. Vale el elegido y no la página
    /// que se ve (`shownRoute`): esa cambia también al abrir un panel, si ya no caben las dos columnas.
    private func openWhenFound(_ target: LibraryTarget, orSay message: L10n, _ route: @escaping (MusicLinks) -> Route?) {
        let origin = navigation.current.id, artist = artists.choice
        Task { [weak self, source] in
            guard let links = await source.findLinks(of: target.linked), let self, navigation.current.id == origin, artists.choice == artist else { return }
            if let found = route(links) { open(found) } else { editing.show(LibraryNotice(message: message.text)) }
        }
    }

    /// Todo lo que se puede hacer con la canción elegida, si es una sola.
    var selectedTarget: LibraryTarget? { selectedTrack.map { .track($0.track, route: $0.route) } }
}

/// El menú de una canción, un álbum, una playlist, un artista o una emisora: el mismo con el clic derecho, dentro del
/// `Menu` de un «…» y en la barra de menús. De una tarjeta: `LibraryMenuItems(target: .card(card), root: root)`.
struct LibraryMenuItems: View {
    let target: LibraryTarget
    let root: RootModel
    /// En la barra de menús, donde las órdenes llevan su atajo.
    var hasShortcuts = false
    /// Es una fila de «Fijados».
    var isPinRow = false
    /// Solo lo que se hace sin preguntar nada ni abrir ninguna página: en el minirreproductor no hay dónde.
    var isInPlace = false

    var body: some View {
        let _ = BodyCount.add("LibraryMenuItems")
        // Lo que se ofrece depende de lo que ya está en la biblioteca y de sus playlists: así se entera de que han
        // cambiado un menú que sigue montado, como los de la barra.
        let _ = root.source.libraryRevision?.value
        let commands = root.menuCommands(for: target, isPinRow: isPinRow)
        let groups = isInPlace ? commands.map { $0.filter(\.isInPlace) }.filter { !$0.isEmpty } : commands
        MenuSections(groups: groups) { item($0) }.labelStyle(.titleAndIcon)
    }

    @ViewBuilder private func item(_ command: MenuCommand) -> some View {
        let label = MenuLabel(title: command.title.text, kind: command.kind)
        switch command {
        case .addToPlaylist(let playlists):
            Menu {
                Button(L10n.newPlaylist.text, systemImage: "plus") { root.editing.ask(.newPlaylist(target)) }
                if !playlists.isEmpty { Divider() }
                ForEach(playlists) { playlist in
                    Button(playlist.name, systemImage: "music.note.list") { root.source.editLibrary(.addToPlaylist(id: playlist.id), on: target) }
                }
            } label: { label }
        case .moveToFolder(let move): MoveToFolderMenu(move: move, root: root)
        case .goToArtist(let artists) where artists.count > 1:
            Menu {
                ForEach(artists, id: \.self) { artist in Button(artist.name) { root.open(artist.route) } }
            } label: { label }
        case .getInfo: InfoMenuItem(target: target, root: root, hasShortcut: hasShortcuts)
        case .share(let address, _):
            Menu {
                Button(L10n.copyLink.text, systemImage: "link") { root.info.copy(address) }
                ShareLink(item: address) { Label(L10n.shareWith.text, systemImage: "square.and.arrow.up") }
            } label: { label }
        case .removeFromLibrary:
            Button(role: .destructive) { root.perform(command, on: target) } label: { label }
        default:
            Button { root.perform(command, on: target) } label: { label }
        }
    }
}

/// Menú «Canción» de la barra de menús: lo mismo que el clic derecho, para la canción elegida o para
/// todas las elegidas. Es también la forma de llegar a ello con el teclado.
struct SongMenu: View {
    let root: RootModel?

    var body: some View {
        if let root, let chosen = root.selectedTracks, chosen.tracks.count > 1 {
            // Varias elegidas: las órdenes son para todas (ver `SelectionMenu.swift`).
            SelectionMenuItems(tracks: chosen.tracks, route: chosen.route, root: root, hasShortcuts: true)
        } else if let root, let target = root.selectedTarget {
            // La marca puede cambiar desde la estrella: así se entera.
            let _ = root.source.favorites?.isFavorite(track: target.track?.id ?? "")
            LibraryMenuItems(target: target, root: root, hasShortcuts: true)
        } else {
            // Sin canción elegida, lo de siempre, apagado: así se sabe qué hay aquí.
            ForEach([MenuCommand.play, .playNext, .addToQueue], id: \.self) { command in
                Button {} label: { MenuLabel(title: command.title.text, kind: command.kind) }
            }
            .labelStyle(.titleAndIcon)
            .disabled(true)
            // ⌘I informa entonces del álbum o la playlist que se ve; si no hay, sale apagada.
            Divider()
            InfoMenuItem(target: root?.pageTarget, root: root, hasShortcut: true)
        }
    }
}
