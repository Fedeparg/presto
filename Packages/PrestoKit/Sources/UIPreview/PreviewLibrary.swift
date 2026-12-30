import Foundation
import PrestoUI

/// Edición de mentira: recuerda en memoria lo que se ha pedido y enseña todos los menús.
/// Con `PRESTO_LIBRARY_FAIL=1`, todas las órdenes fallan y sale el aviso.
@MainActor
final class PreviewLibrary {
    var members: Set<String> = []
    var favorites: Set<String> = []
    var playlists = [LibraryPlaylistChoice(id: "p.1", name: "Para correr"), LibraryPlaylistChoice(id: "p.2", name: "Domingo")]
    private(set) var commands: [LibraryCommand] = []
    let fails = ProcessInfo.processInfo.environment["PRESTO_LIBRARY_FAIL"] == "1"
    var listener: AsyncStream<LibraryNotice>.Continuation?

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
        case .setFavorite(let value): if value { favorites.insert(id) } else { favorites.remove(id) }
        case .createPlaylist(let name): playlists.append(.init(id: "p.\(UUID().uuidString)", name: name))
        case .renamePlaylist(let name):
            if let index = playlists.firstIndex(where: { $0.id == id }) { playlists[index].name = name }
        case .addToPlaylist, .removeFromPlaylist: break
        }
    }
}

extension PreviewSource {
    var canEditLibrary: Bool { true }
    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? { library.menu(for: target) }
    func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) { library.perform(command, on: target) }

    func libraryNotices() -> AsyncStream<LibraryNotice> {
        let (stream, continuation) = AsyncStream<LibraryNotice>.makeStream()
        library.listener = continuation
        return stream
    }
}
