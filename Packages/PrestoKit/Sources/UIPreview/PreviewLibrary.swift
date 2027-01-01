import Foundation
import PrestoUI

/// Edición de mentira: recuerda en memoria lo que se ha pedido y enseña todos los menús.
/// Con `PRESTO_LIBRARY_FAIL=1`, todas las órdenes fallan y sale el aviso.
@MainActor
final class PreviewLibrary {
    var members: Set<String> = []
    var favorites: Set<String> = []
    var suggestedLess: Set<String> = []
    let marks = FavoriteMarks()
    let plays = PlayCounts()
    let revision = LibraryRevision()
    /// El interruptor de Ajustes. `PRESTO_LIBRARY_READONLY=1` lo deja apagado y sin poder cambiarse.
    let editing = SwitchSetting(
        key: SwitchSetting.libraryEditingKey,
        lock: ProcessInfo.processInfo.environment["PRESTO_LIBRARY_READONLY"] == "1" ? .variable("PRESTO_LIBRARY_READONLY", isOn: false) : nil
    )
    var canEdit: Bool { editing.isOn }
    var playlists = [LibraryPlaylistChoice(id: "p.1", name: "Para correr"), LibraryPlaylistChoice(id: "p.2", name: "Domingo")]
    private(set) var commands: [LibraryCommand] = []
    let fails = ProcessInfo.processInfo.environment["PRESTO_LIBRARY_FAIL"] == "1"
    /// Las dos ventanas los siguen a la vez.
    var listeners: [AsyncStream<LibraryNotice>.Continuation] = []
    func tell(_ notice: LibraryNotice) { listeners.forEach { $0.yield(notice) } }

    private var loaded: Set<String> = []

    func load(_ id: String) {
        guard loaded.insert(id).inserted, id.hasPrefix("track-"), let number = Int(id.dropFirst(6)), number % 5 == 3 else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            favorites.insert(id)
            marks.set(track: id, true)
        }
    }

    /// Lo mismo desde su tarjeta que desde su página: cuenta adónde lleva.
    /// Uno de cada cinco álbumes y playlists, como las canciones.
    func load(_ card: MediaCard) {
        let target = LibraryTarget.card(card), id = identifier(target)
        if case .track(let row) = card.playable, card.route == nil { return load(row.id) }
        guard loaded.insert(id).inserted, let number = Int(id.drop { !$0.isNumber }), number % 5 == 3 else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            favorites.insert(id)
            mark(target, true)
        }
    }

    private func identifier(_ target: LibraryTarget) -> String {
        switch target {
        case .track(let row, _): return row.id
        case .card(let card):
            if case .track(let row) = card.playable, card.route == nil { return row.id }
            if case .video(let item) = card.playable { return item.id }
            return card.route.map(Self.name) ?? card.id
        }
    }

    private static func name(_ route: Route) -> String {
        switch route {
        case .album(let id, _): "album:" + id
        case .playlist(let id, _): id.hasPrefix("p.") ? id : "playlist:" + id
        case .artist(let id, _): "artist:" + id
        default: "\(route)"
        }
    }

    private func mark(_ target: LibraryTarget, _ isFavorite: Bool) {
        switch target {
        case .track(let row, _): marks.set(track: row.id, isFavorite)
        case .card(let card):
            switch card.route {
            case .album(let id, _): marks.set(album: id, isFavorite)
            case .playlist(let id, _): marks.set(playlist: id, isFavorite)
            case .artist(let id, _): marks.set(artist: id, isFavorite)
            default: if case .track(let row) = card.playable { marks.set(track: row.id, isFavorite) }
            }
        }
    }

    private func markLess(_ target: LibraryTarget, _ isLess: Bool) {
        switch target {
        case .track(let row, _): marks.setSuggestedLess(track: row.id, isLess)
        case .card(let card):
            switch card.route {
            case .album(let id, _): marks.setSuggestedLess(album: id, isLess)
            case .playlist(let id, _): marks.setSuggestedLess(playlist: id, isLess)
            default: if case .track(let row) = card.playable { marks.setSuggestedLess(track: row.id, isLess) }
            }
        }
    }

    /// Lo mismo que se puede hacer de verdad: con un artista, marcarlo; con un vídeo, añadirlo, quitarlo y playlists.
    func menu(for target: LibraryTarget) -> LibraryMenuState? {
        if case .card(let card) = target {
            if case .artist = card.route { return LibraryMenuState(isFavorite: favorites.contains(identifier(target))) }
            if case .video = card.playable { return videoMenu(identifier(target)) }
        }
        let id = identifier(target)
        var isPlaylist = false, inPlaylist = false, hasTracks = false
        switch target {
        case .track(let row, let route):
            if case .playlist = route { inPlaylist = true }
            if row.isVideo { return videoMenu(row.id, inPlaylist: inPlaylist) }
            hasTracks = true
        case .card(let card):
            if case .playlist = card.route { isPlaylist = true }
            hasTracks = true
        }
        let isOwn = isPlaylist && playlists.contains { $0.id == id }
        return LibraryMenuState(
            membership: members.contains(id) || isOwn ? .canRemove : .canAdd,
            isFavorite: favorites.contains(id), isSuggestedLess: isOwn ? nil : suggestedLess.contains(id), playlists: hasTracks ? playlists : nil,
            canRemoveFromPlaylist: inPlaylist, canRename: isOwn, isOwnPlaylist: isOwn
        )
    }

    private func videoMenu(_ id: String, inPlaylist: Bool = false) -> LibraryMenuState {
        LibraryMenuState(membership: members.contains(id) ? .canRemove : .canAdd, playlists: playlists, canRemoveFromPlaylist: inPlaylist)
    }

    private(set) var sidebarCommands: [SidebarCommand] = []

    /// Apunta una orden de la barra lateral. Devuelve si se puede hacer.
    func accepts(_ command: SidebarCommand) -> Bool {
        sidebarCommands.append(command)
        return succeeds()
    }

    private func succeeds() -> Bool {
        if fails { tell(LibraryNotice(message: "No se ha podido cambiar la biblioteca (fallo de mentira).")) }
        return !fails
    }

    func perform(_ command: LibraryCommand, on target: LibraryTarget) {
        commands.append(command)
        guard succeeds() else { return }
        let id = identifier(target)
        defer { revision.bump() }
        switch command {
        case .addToLibrary: members.insert(id)
        case .removeFromLibrary:
            members.remove(id)
            playlists.removeAll { $0.id == id }
        case .setFavorite(let value):
            if value { favorites.insert(id) } else { favorites.remove(id) }
            mark(target, value)
            if value, suggestedLess.remove(id) != nil { markLess(target, false) }
            tell(.favoriteChanged(value))
        case .suggestLess(let value):
            if value { suggestedLess.insert(id) } else { suggestedLess.remove(id) }
            markLess(target, value)
            if value, favorites.remove(id) != nil { mark(target, false) }
            tell(.suggestLessChanged(value))
        case .createPlaylist(let name): playlists.append(.init(id: "p.\(UUID().uuidString)", name: name))
        case .renamePlaylist(let name):
            if let index = playlists.firstIndex(where: { $0.id == id }) { playlists[index].name = name }
        // Lo de la barra lateral y el orden de las canciones lo hace `PreviewSource`.
        case .addToPlaylist, .removeFromPlaylist, .pin, .unpin, .movePin, .moveInPlaylist: break
        }
    }
}

extension PreviewSource {
    var plays: PlayCounts? { library.plays }

    /// Llegan algo después que las canciones, todas a la vez, como las de verdad.
    func loadPlays() {
        guard !library.plays.isKnown else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            library.plays.set(Dictionary(uniqueKeysWithValues: (0..<max(3_000, FluidityData.songCount)).map { ("track-\($0)", PreviewData.plays($0)) }))
        }
    }

    func songFacts(_ kind: SongFacts.Kind, of tracks: [TrackRow]) -> AsyncStream<SongFacts> {
        AsyncStream { continuation in
            switch kind {
            case .favorites:
                for track in tracks { library.load(track.id) }
                continuation.yield(SongFacts(favorites: library.favorites))
                let task = Task {
                    try? await Task.sleep(for: .milliseconds(250))
                    continuation.yield(SongFacts(favorites: library.favorites))
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
            case .plays:
                let task = Task {
                    loadPlays()
                    while !library.plays.isKnown, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
                    continuation.yield(SongFacts(plays: library.plays.counts))
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    }

    var canEditLibrary: Bool { library.canEdit }
    var favorites: FavoriteMarks? { library.marks }
    var libraryRevision: LibraryRevision? { library.revision }

    /// Una de cada cinco canciones es favorita. Llega algo después que la fila, como la de verdad.
    func loadFavorite(of track: TrackRow, at index: Int, in route: Route) {
        library.load(track.id)
    }

    func loadFavorite(of card: MediaCard, at index: Int, among cards: [MediaCard]) { library.load(card) }

    func loadFavorite(ofArtist id: String) {}

    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? {
        guard var menu = library.menu(for: target) else { return nil }
        menu.pin = sidebar.state(of: target)
        if menu.playlists != nil { menu.playlists! += sidebar.editable }
        // A sí misma, no.
        if case .card(let card) = target, case .playlist(let id, _) = card.route { menu.playlists?.removeAll { $0.id == id } }
        if case .track(let track, let route) = target, let place = place(of: track, in: route) { menu.moves = LibraryMoves(at: place.index, of: place.tracks.count) }
        return menu
    }
    func librarySelection(of tracks: [TrackRow], in route: Route) -> LibrarySelection {
        LibrarySelection(of: tracks) { library.menu(for: .track($0, route: route)) }
    }

    func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) {
        library.perform(command, on: target)
        guard !library.fails else { return }
        if sidebar.perform(command, on: target) { showSidebar() }
        if case .moveInPlaylist(let direction) = command, case .track(let track, let route) = target, let place = place(of: track, in: route) {
            _ = moveTracks(at: [place.index], to: direction == .up ? max(0, place.index - 1) : min(place.tracks.count, place.index + 2), of: place.tracks, in: route)
        }
    }

    func organizeSidebar(_ command: SidebarCommand) {
        guard library.accepts(command) else { return }
        sidebar.organize(command)
        showSidebar()
        library.revision.bump()
    }

    /// Una a una, menos crear una playlist, que es una sola.
    func editLibrary(_ command: LibraryCommand, on tracks: [TrackRow], in route: Route) {
        let isNewPlaylist = if case .createPlaylist = command { true } else { false }
        for track in isNewPlaylist ? tracks.prefix(1) : tracks[...] { library.perform(command, on: .track(track, route: route)) }
    }

    func libraryNotices() -> AsyncStream<LibraryNotice> {
        let (stream, continuation) = AsyncStream<LibraryNotice>.makeStream()
        library.listeners.append(continuation)
        return stream
    }
}
