import Foundation
import PrestoUI

/// Edición de mentira: recuerda en memoria lo que se ha pedido y enseña todos los menús.
/// Con `PRESTO_LIBRARY_FAIL=1`, todas las órdenes fallan y sale el aviso.
@MainActor
final class PreviewLibrary {
    var members: Set<String> = []
    var favorites: Set<String> = []
    let marks = FavoriteMarks()
    /// El interruptor de Ajustes. `PRESTO_LIBRARY_READONLY=1` lo deja apagado y sin poder cambiarse.
    let editing = SwitchSetting(
        key: SwitchSetting.libraryEditingKey,
        lock: ProcessInfo.processInfo.environment["PRESTO_LIBRARY_READONLY"] == "1" ? .variable("PRESTO_LIBRARY_READONLY", isOn: false) : nil
    )
    var canEdit: Bool { editing.isOn }
    var playlists = [LibraryPlaylistChoice(id: "p.1", name: "Para correr"), LibraryPlaylistChoice(id: "p.2", name: "Domingo")]
    private(set) var commands: [LibraryCommand] = []
    let fails = ProcessInfo.processInfo.environment["PRESTO_LIBRARY_FAIL"] == "1"
    var listener: AsyncStream<LibraryNotice>.Continuation?

    private var loaded: Set<String> = []

    func load(_ id: String) {
        guard loaded.insert(id).inserted, id.hasPrefix("track-"), let number = Int(id.dropFirst(6)), number % 5 == 3 else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            favorites.insert(id)
            marks.set(track: id, true)
        }
    }

    private func identifier(_ target: LibraryTarget) -> String {
        switch target {
        case .track(let row, _): row.id
        case .card(let card): card.id
        }
    }

    func menu(for target: LibraryTarget) -> LibraryMenuState {
        let id = identifier(target)
        var isPlaylist = false, inPlaylist = false, hasTracks = false
        switch target {
        case .track(_, let route):
            if case .playlist = route { inPlaylist = true }
            hasTracks = true
        case .card(let card):
            if case .playlist = card.route { isPlaylist = true } else { hasTracks = true }
        }
        let isOwn = isPlaylist && playlists.contains { $0.id == id }
        return LibraryMenuState(
            membership: members.contains(id) || isOwn ? .canRemove : .canAdd,
            isFavorite: favorites.contains(id), playlists: hasTracks ? playlists : nil,
            canRemoveFromPlaylist: inPlaylist, canRename: isOwn, isOwnPlaylist: isOwn
        )
    }

    func perform(_ command: LibraryCommand, on target: LibraryTarget) {
        commands.append(command)
        guard !fails else {
            listener?.yield(LibraryNotice(message: "No se ha podido cambiar la biblioteca (fallo de mentira)."))
            return
        }
        let id = identifier(target)
        switch command {
        case .addToLibrary: members.insert(id)
        case .removeFromLibrary:
            members.remove(id)
            playlists.removeAll { $0.id == id }
        case .setFavorite(let value):
            if value { favorites.insert(id) } else { favorites.remove(id) }
            if case .card(let card) = target, case .artist(let artist, _) = card.route { marks.set(artist: artist, value) } else { marks.set(track: id, value) }
        case .createPlaylist(let name): playlists.append(.init(id: "p.\(UUID().uuidString)", name: name))
        case .renamePlaylist(let name):
            if let index = playlists.firstIndex(where: { $0.id == id }) { playlists[index].name = name }
        case .addToPlaylist, .removeFromPlaylist: break
        }
    }
}

extension PreviewSource {
    var canEditLibrary: Bool { library.canEdit }
    var favorites: FavoriteMarks? { library.marks }

    /// Una de cada cinco canciones es favorita. Llega algo después que la fila, como la de verdad.
    func loadFavorite(of track: TrackRow, at index: Int, in route: Route) {
        library.load(track.id)
    }

    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? { library.menu(for: target) }
    func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) { library.perform(command, on: target) }

    func libraryNotices() -> AsyncStream<LibraryNotice> {
        let (stream, continuation) = AsyncStream<LibraryNotice>.makeStream()
        library.listener = continuation
        return stream
    }
}
