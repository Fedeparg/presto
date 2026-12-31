import SwiftUI

/// Una orden del menú de una canción, un álbum o una playlist.
///
/// Los nombres son los de Música: están en `MusicUI.framework`, dentro de macOS, y los de la cola
/// también en https://support.apple.com/guide/music/musb1e6d1c76/mac.
enum MenuCommand: Hashable {
    case play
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
    case share(URL)
    case removeFromPlaylist
    case removeFromLibrary(isOwnPlaylist: Bool)

    var title: L10n {
        switch self {
        case .play: .play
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
        case .share: .share
        case .removeFromPlaylist: .removeFromPlaylist
        case .removeFromLibrary(let isOwnPlaylist): isOwnPlaylist ? .deletePlaylist : .removeFromLibrary
        }
    }

    var symbol: String {
        switch self {
        case .play: "play"
        case .playNext: "text.line.first.and.arrowtriangle.forward"
        case .addToQueue: "text.line.last.and.arrowtriangle.forward"
        case .addToLibrary: "plus"
        case .addToPlaylist: "text.badge.plus"
        case .favorite(let value): value ? "star" : "star.slash"
        case .createStation: "dot.radiowaves.left.and.right"
        case .suggestLess(let value): value ? "hand.thumbsdown" : "hand.thumbsdown.slash"
        case .rename: "pencil"
        case .pin: "pin"
        case .unpin: "pin.slash"
        case .movePin(let direction), .moveTrack(let direction): direction == .up ? "arrow.up" : "arrow.down"
        case .moveToFolder: "folder"
        case .goToAlbum: "square.stack"
        case .goToArtist: "music.microphone"
        case .share: "square.and.arrow.up"
        case .removeFromPlaylist: "text.badge.minus"
        case .removeFromLibrary: "trash"
        }
    }

    /// No pregunta nada ni lleva a otra página. Sin `default`: de cada orden nueva hay que decidirlo.
    var isInPlace: Bool {
        switch self {
        case .createStation, .addToLibrary, .favorite, .suggestLess, .pin, .unpin: true
        // Sonar ya suena.
        case .play, .playNext, .addToQueue: false
        // Mueven una fila, que no se ve.
        case .movePin, .moveTrack, .moveToFolder: false
        case .addToPlaylist, .rename, .goToAlbum, .goToArtist, .share, .removeFromPlaylist, .removeFromLibrary: false
        }
    }

    /// Las órdenes de algo, por grupos. Lo que no se puede hacer no sale.
    ///
    /// - Parameters:
    ///   - page: la página en la que está: no se ofrece ir a ella.
    ///   - library: `nil` si la biblioteca no se puede editar.
    ///   - folder: adónde se puede llevar, si es una playlist de la barra lateral.
    ///   - isPinRow: es una fila de «Fijados», donde se ve en qué orden están. En las demás, moverlo no se notaría.
    static func groups(for target: LibraryTarget, on page: Route, links: MusicLinks, library: LibraryMenuState?, folder: FolderMove? = nil, isPinRow: Bool = false) -> [[MenuCommand]] {
        var play: [MenuCommand] = [], edit: [MenuCommand] = [], organize: [MenuCommand] = [], go: [MenuCommand] = [], share: [MenuCommand] = [], remove: [MenuCommand] = []
        if target.isPlayable { play = target.isQueueable ? [.play, .playNext, .addToQueue] : [.play] }
        // De una canción retirada, tampoco.
        if let seed = links.station, target.track == nil || target.isPlayable { play.append(.createStation(seed)) }
        if let library {
            if library.membership == .canAdd { edit.append(.addToLibrary) }
            if let playlists = library.playlists { edit.append(.addToPlaylist(playlists)) }
            if let isFavorite = library.isFavorite { edit.append(.favorite(!isFavorite)) }
            if let isLess = library.isSuggestedLess { edit.append(.suggestLess(!isLess)) }
            if library.canRename { edit.append(.rename) }
            switch library.pin {
            case .canPin: organize.append(.pin(PinKind(target)))
            case .pinned(let moves):
                organize.append(.unpin(PinKind(target)))
                if isPinRow || page == .pins { organize += moves.each.map(MenuCommand.movePin) }
            case nil: break
            }
            organize += library.moves.each.map(MenuCommand.moveTrack)
            if let folder { organize.append(.moveToFolder(folder)) }
            if library.canRemoveFromPlaylist { remove.append(.removeFromPlaylist) }
            if library.membership == .canRemove { remove.append(.removeFromLibrary(isOwnPlaylist: library.isOwnPlaylist)) }
        }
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
        if let address = links.address { share.append(.share(address)) }
        return [play, edit, organize, go, share, remove].filter { !$0.isEmpty }
    }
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

    /// Se puede poner en la cola, que aún no mezcla canciones y vídeos.
    var isQueueable: Bool { isPlayable && !isVideo }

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

/// El menú de una canción, un álbum o una playlist: el mismo con el clic derecho, con «…» y en la
/// barra de menús.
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
        Group {
            ForEach(groups.indices, id: \.self) { index in
                if index > 0 { Divider() }
                ForEach(groups[index], id: \.self) { item($0) }
            }
            // «Obtener información» va aparte, al final: ver `Info/InfoMenu.swift`.
            if !isInPlace { InfoMenuItem(target: target, root: root, hasShortcut: hasShortcuts, isSeparated: !groups.isEmpty) }
        }
        .labelStyle(.titleAndIcon)
    }

    @ViewBuilder private func item(_ command: MenuCommand) -> some View {
        let label = Label(command.title.text, systemImage: command.symbol)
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
                ForEach(artists, id: \.self) { artist in Button(artist.name, systemImage: command.symbol) { root.open(artist.route) } }
            } label: { label }
        case .share(let address):
            Menu {
                Button(L10n.copyLink.text, systemImage: "link") { root.info.copy(address) }
                ShareLink(item: address) { Label(L10n.shareWith.text, systemImage: command.symbol) }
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
            SelectionMenuItems(tracks: chosen.tracks, route: chosen.route, root: root)
            // La información es de una sola: apagada, para que se sepa que está.
            InfoMenuItem(target: root.infoTarget, root: root, hasShortcut: true).labelStyle(.titleAndIcon)
        } else if let root, let target = root.selectedTarget {
            // La marca puede cambiar desde la estrella: así se entera.
            let _ = root.source.favorites?.isFavorite(track: target.track?.id ?? "")
            LibraryMenuItems(target: target, root: root, hasShortcuts: true)
        } else {
            // Sin canción elegida, lo de siempre, apagado: así se sabe qué hay aquí.
            ForEach([MenuCommand.play, .playNext, .addToQueue], id: \.self) { command in
                Button(command.title.text, systemImage: command.symbol) {}
            }
            .labelStyle(.titleAndIcon)
            .disabled(true)
            // ⌘I informa entonces del álbum o la playlist que se ve; si no hay, sale apagada.
            InfoMenuItem(target: root?.pageTarget, root: root, hasShortcut: true).labelStyle(.titleAndIcon)
        }
    }
}
