import Foundation
import PrestoUI

/// Barra lateral de mentira que se puede organizar: hace en memoria lo que haría la de verdad, sin esperas y sin que
/// nada falle. Con `PRESTO_LIBRARY_FAIL=1` no cambia nada y sale el aviso.
@MainActor
final class PreviewSidebar {
    var playlists = PreviewData.playlists
    var pins = PreviewData.sidebarPins
    private static let maximumPins = 6

    /// Las del usuario, a las que se les pueden meter canciones.
    var editable: [LibraryPlaylistChoice] { Self.flat(playlists).filter(\.canEdit).map { LibraryPlaylistChoice(id: $0.id, name: $0.name) } }

    private static func flat(_ items: [SidebarPlaylist]) -> [SidebarPlaylist] { items.flatMap { [$0] + flat($0.children) } }

    func isEditable(_ route: Route) -> Bool { editable.contains { route == .playlist(id: $0.id, library: true) } }

    // MARK: Carpetas

    func organize(_ command: SidebarCommand) {
        switch command {
        case .createPlaylist(let name):
            let id = "p." + UUID().uuidString
            insert(SidebarPlaylist(id: id, name: name, route: .playlist(id: id, library: true), canEdit: true), in: nil)
        case .createFolder(let name, let parent, let content):
            let folder = SidebarPlaylist(id: "f." + UUID().uuidString, name: name)
            insert(folder, in: parent)
            if let content { move(content, to: folder.id) }
        case .renameFolder(let id, let name): change(id) { $0.name = name }
        case .removeFolder(let id):
            if Self.flat(playlists).first(where: { $0.id == id })?.children.isEmpty == true { _ = take(id) }
        case .move(let id, let folder): move(id, to: folder)
        case .movePin(let id, let previous):
            guard let index = pins.firstIndex(where: { $0.id == id }) else { return }
            let pin = pins.remove(at: index)
            pins.insert(pin, at: pins.firstIndex { $0.id == previous }.map { $0 + 1 } ?? 0)
        }
    }

    private func move(_ id: String, to folder: String?) {
        if let item = take(id) { insert(item, in: folder) }
    }

    private func change(_ id: String, _ edit: (inout SidebarPlaylist) -> Void) {
        func changed(_ items: [SidebarPlaylist]) -> [SidebarPlaylist] {
            items.map { item in
                var item = item
                if item.id == id { edit(&item) } else { item.children = changed(item.children) }
                return item
            }
        }
        playlists = changed(playlists)
    }

    private func insert(_ item: SidebarPlaylist, in folder: String?) {
        if let folder { change(folder) { $0.children.append(item) } } else { playlists.append(item) }
    }

    private func take(_ id: String) -> SidebarPlaylist? {
        guard let item = Self.flat(playlists).first(where: { $0.id == id }) else { return nil }
        func without(_ items: [SidebarPlaylist]) -> [SidebarPlaylist] {
            items.filter { $0.id != id }.map { item in
                var item = item
                item.children = without(item.children)
                return item
            }
        }
        playlists = without(playlists)
        return item
    }

    // MARK: Fijados

    private func index(of target: LibraryTarget) -> Int? {
        switch target {
        case .track(let track, _): pins.firstIndex { $0.track?.id == track.id }
        case .card(let card): pins.firstIndex { $0.track == nil && $0.route == card.route }
        }
    }

    func state(of target: LibraryTarget) -> LibraryPinState? {
        if let index = index(of: target) { return .pinned(moves: LibraryMoves(at: index, of: pins.count)) }
        return pins.count < Self.maximumPins && pin(for: target) != nil ? .canPin : nil
    }

    private func pin(for target: LibraryTarget) -> SidebarPin? {
        switch target {
        case .track(let track, _):
            track.isVideo ? nil : SidebarPin(id: track.id, title: track.title, artwork: track.artwork, route: track.albumRoute ?? .album(id: "7", library: true), track: track)
        case .card(let card): card.route.map { SidebarPin(id: card.id, title: card.title, artwork: card.artwork, shape: card.shape, route: $0) }
        }
    }

    /// Devuelve si era una orden de los fijados.
    func perform(_ command: LibraryCommand, on target: LibraryTarget) -> Bool {
        let index = index(of: target)
        switch command {
        case .pin: if index == nil, pins.count < Self.maximumPins, let pin = pin(for: target) { pins.append(pin) }
        case .unpin: if let index { pins.remove(at: index) }
        case .movePin(let direction):
            if let index, case let other = direction == .up ? index - 1 : index + 1, pins.indices.contains(other) { pins.swapAt(index, other) }
        default: return false
        }
        return true
    }
}
