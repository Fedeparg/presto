import SwiftUI

/// «Trasladar a carpeta»: lo mismo que arrastrar hasta ella.
struct MoveToFolderMenu: View {
    let move: FolderMove
    let root: RootModel

    var body: some View {
        Menu(L10n.moveToFolder.text) {
            Button(L10n.newFolder.text, systemImage: "folder.badge.plus") { root.askNewFolder(for: move) }
            if move.current != nil {
                Button(L10n.outOfFolder.text, systemImage: "arrow.turn.left.up") { root.move(move, to: nil) }
            }
            if !move.folders.isEmpty { Divider() }
            ForEach(move.folders) { folder in
                Button(folder.name, systemImage: "folder") { root.move(move, to: folder) }
            }
        }
    }
}

/// El menú de una carpeta de la barra lateral. Con la edición apagada no tiene.
struct FolderMenuItems: View {
    let folder: SidebarPlaylist
    let root: RootModel

    var body: some View {
        if root.source.canEditLibrary {
            let move = root.sidebar.playlists.folderMove(of: folder.id)
            let offered: [MenuKind] = [.rename, .newFolderInside] + (move == nil ? [] : [.moveToFolder]) + [.deleteFolder]
            MenuSections(groups: MenuKind.arranged(offered) { $0 }) { item($0, move) }.labelStyle(.titleAndIcon)
        }
    }

    @ViewBuilder private func item(_ kind: MenuKind, _ move: FolderMove?) -> some View {
        switch kind {
        case .rename: Button(L10n.renamePlaylist.text) { root.editing.ask(.renameFolder(id: folder.id, current: folder.name)) }
        case .newFolderInside: Button(L10n.newFolderInside.text) { root.editing.ask(.newFolder(parent: folder.id, containing: nil)) }
        case .moveToFolder: if let move { MoveToFolderMenu(move: move, root: root) }
        case .deleteFolder:
            Button(role: .destructive) { root.editing.ask(.removeFolder(id: folder.id, name: folder.name)) } label: {
                Text(verbatim: L10n.deleteFolder.text)
                // Borrarla borraría también lo de dentro: hay que sacarlo antes.
                if !folder.children.isEmpty { Text(verbatim: L10n.folderNotEmpty.text) }
            }
            .disabled(!folder.children.isEmpty)
        // Lo demás no es de una carpeta.
        default: EmptyView()
        }
    }
}

/// «Nueva carpeta…», en «Playlists» y en «Todas las playlists».
struct NewFolderItem: View {
    let root: RootModel

    var body: some View {
        if root.source.canEditLibrary {
            Button(L10n.newFolder.text) { root.editing.ask(.newFolder(parent: nil, containing: nil)) }
        }
    }
}

/// «Archivo › Elemento de la barra lateral»: el menú de la fila marcada, para llegar a él con el teclado.
struct SidebarItemMenu: View {
    let root: RootModel?

    var body: some View {
        Menu(L10n.sidebarItem.text) {
            if let root {
                switch root.markedRow {
                case .pin(let pin): LibraryMenuItems(target: pin.target, root: root, isPinRow: true)
                case .playlist(let playlist):
                    if let target = playlist.target { LibraryMenuItems(target: target, root: root) } else { FolderMenuItems(folder: playlist, root: root) }
                case nil: EmptyView()
                }
            }
        }
        .disabled(root?.markedRow == nil)
    }
}

/// Una fila de la barra lateral que es del usuario.
enum SidebarOwnRow: Hashable {
    case pin(SidebarPin)
    /// Una playlist o una carpeta.
    case playlist(SidebarPlaylist)
}

extension RootModel {
    /// La fila marcada en la barra lateral, si es un fijado, una playlist o una carpeta que se puede cambiar.
    var markedRow: SidebarOwnRow? {
        switch sidebarItem {
        case .pin(let id): sidebar.pins.first { $0.id == id }.map(SidebarOwnRow.pin)
        case .folder(let id): source.canEditLibrary ? sidebar.playlists.find(id).map { .playlist($0.item) } : nil
        case .section(.playlist(let id, library: true)): sidebar.playlists.find(id).map { .playlist($0.item) }
        case .section: nil
        }
    }
}

extension SidebarPin {
    /// Lo fijado: una canción abre su álbum, pero las órdenes son para ella.
    var target: LibraryTarget {
        if let track { return .track(track, route: .pins) }
        return .card(MediaCard(id: id, title: title, artwork: artwork, shape: shape, route: route))
    }
}

extension SidebarPlaylist {
    /// `nil` si es una carpeta.
    var target: LibraryTarget? { route.map { .card(MediaCard(id: id, title: name, artwork: artwork, route: $0)) } }
}
