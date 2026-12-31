import SwiftUI

/// El menú «Canción» de la barra, que en Música tiene otro orden y otros iconos que el del clic derecho.
enum SongBar {
    static let order: [[MenuKind]] = [
        [.addToLibrary, .addToPlaylist, .moveTrack],
        [.share],
        [.play, .playNext, .addToQueue, .createStation],
        [.getInfo],
        [.favorite, .suggestLess, .pin, .unpin, .movePin],
        [.goToAlbum, .goToArtist, .showArtistInLibrary, .showInLibrary, .showInCatalog, .showInPlaylist],
        [.removeFromPlaylist, .removeFromLibrary],
    ]

    /// Las que están siempre, apagadas si no se pueden dar: las de Música sin nada elegido. Las demás salen cuando
    /// sirven para lo elegido.
    static let permanent: [(kind: MenuKind, title: L10n)] = [
        (.addToPlaylist, .addToPlaylist), (.share, .share), (.playNext, .playNext), (.addToQueue, .playLast), (.createStation, .createStation), (.getInfo, .getInfo),
        (.showArtistInLibrary, .showArtistInLibrary), (.showInLibrary, .showAlbumInLibrary), (.showInCatalog, .showInAppleMusic), (.showInPlaylist, .showInPlaylist),
        (.removeFromPlaylist, .removeFromPlaylist), (.removeFromLibrary, .removeFromLibrary),
    ]

    static func symbol(_ kind: MenuKind) -> String? {
        switch kind {
        case .share: "square.and.arrow.up"
        case .showArtistInLibrary: "music.microphone"
        case .showInLibrary: "square.stack"
        case .showInCatalog: "music.note"
        case .showInPlaylist: "music.note.list"
        default: nil
        }
    }

    enum Row: Hashable {
        case command(MenuCommand)
        case unavailable(MenuKind, L10n)
        /// Con ⌘I, que sin nada elegido informa de la página que se ve.
        case info

        var kind: MenuKind {
            switch self {
            case .command(let command): command.kind
            case .unavailable(let kind, _): kind
            case .info: .getInfo
            }
        }
    }

    static func rows(_ offered: [MenuCommand]) -> [[Row]] {
        let commands = offered.filter { $0.kind != .getInfo }, known = Set(commands.map(\.kind))
        let missing = permanent.filter { $0.kind != .getInfo && !known.contains($0.kind) }.map { Row.unavailable($0.kind, $0.title) }
        return MenuKind.arranged(commands.map(Row.command) + missing + [.info], in: order, by: \.kind)
    }
}

/// Menú «Canción» de la barra de menús: todo lo que se puede hacer con la canción elegida o con todas las elegidas.
/// Es también la forma de llegar a ello con el teclado. Al final, la que suena.
struct SongMenu: View {
    let root: RootModel?

    var body: some View {
        // Los menús de la barra están siempre hechos: así se enteran de lo que cambia en la biblioteca.
        let _ = root?.source.libraryRevision?.value
        if let root, let chosen = root.selectedTracks, chosen.tracks.count > 1 {
            rows(MenuCommand.offered(forSeveral: SelectionMenuState(chosen.tracks, in: chosen.route, of: root))) {
                SelectionCommandItem(command: $0, tracks: chosen.tracks, route: chosen.route, root: root, isInBar: true)
            }
        } else if let root, let target = root.selectedTarget {
            // La marca puede cambiar desde la estrella.
            let _ = root.source.favorites?.isFavorite(track: target.track?.id ?? "")
            rows(root.offeredCommands(for: target, isInBar: true)) { MenuCommandItem(command: $0, target: target, root: root, isInBar: true) }
        } else {
            rows([]) { _ in EmptyView() }
        }
    }

    private func rows(_ offered: [MenuCommand], @ViewBuilder item: @escaping (MenuCommand) -> some View) -> some View {
        MenuSections(groups: SongBar.rows(offered)) { row in
            switch row {
            case .command(let command): item(command)
            case .unavailable(let kind, let title): Button {} label: { MenuLabel(title: title.text, kind: kind, isInBar: true) }.disabled(true)
            // De varias a la vez no hay.
            case .info: InfoMenuItem(target: root?.infoTarget, root: root, hasShortcut: true)
            }
        }
        .labelStyle(.titleAndIcon)
    }
}
