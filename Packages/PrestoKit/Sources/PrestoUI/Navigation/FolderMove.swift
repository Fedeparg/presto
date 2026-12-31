/// Adónde se puede llevar una playlist o una carpeta de la barra lateral.
struct FolderMove: Hashable {
    struct Folder: Identifiable, Hashable {
        let id: String
        /// Con el de las carpetas en las que está: puede haber dos con el mismo nombre.
        let name: String
    }

    let id: String
    /// La carpeta en la que está. `nil`: suelta.
    let current: String?
    /// En el orden de la barra lateral. No están la suya, ella misma ni las que tiene dentro.
    let folders: [Folder]
}

extension [SidebarPlaylist] {
    /// `nil` si no está en la barra lateral, o si Apple la tiene siempre en el mismo sitio, como «Canciones favoritas».
    func folderMove(of id: String) -> FolderMove? {
        guard let (item, current) = find(id), !item.isFavorites else { return nil }
        return FolderMove(id: id, current: current, folders: folders(except: item).filter { $0.id != current })
    }

    /// Una playlist o una carpeta, y en qué carpeta está.
    func find(_ id: String, in folder: String? = nil) -> (item: SidebarPlaylist, folder: String?)? {
        for item in self {
            if item.id == id { return (item, folder) }
            if let found = item.children.find(id, in: item.id) { return found }
        }
        return nil
    }

    private func folders(except excluded: SidebarPlaylist, path: [String] = []) -> [FolderMove.Folder] {
        flatMap { item -> [FolderMove.Folder] in
            guard item.isFolder, item.id != excluded.id else { return [] }
            let path = path + [item.name]
            return [FolderMove.Folder(id: item.id, name: path.joined(separator: " › "))] + item.children.folders(except: excluded, path: path)
        }
    }
}

extension RootModel {
    /// Una carpeta nueva donde está, con ello dentro.
    func askNewFolder(for move: FolderMove) { editing.ask(.newFolder(parent: move.current, containing: move.id)) }

    /// - Parameter folder: `nil`: fuera de la suya.
    func move(_ move: FolderMove, to folder: FolderMove.Folder?) { source.organizeSidebar(.move(id: move.id, folder: folder?.id)) }

    /// Si es una playlist de la barra lateral, adónde se puede llevar.
    func folderMove(of target: LibraryTarget) -> FolderMove? {
        guard case .card(let card) = target, case .playlist(let id, true) = card.route else { return nil }
        return sidebar.playlists.folderMove(of: id)
    }
}
