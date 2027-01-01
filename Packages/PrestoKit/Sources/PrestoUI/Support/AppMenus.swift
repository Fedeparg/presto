import SwiftUI

// Órdenes de los menús que no son de una sola pieza: ir a la canción que suena, la canción que
// suena en el menú «Canción» y la playlist nueva del menú «Archivo». Los nombres, los atajos y el
// sitio son los de Música: están en su `MainMenu.nib`, dentro de macOS.

/// Los atajos con letra de las órdenes de este archivo y de «Controles».
enum MenuShortcut {
    static let goToCurrentSong: KeyEquivalent = "l"
    static let stop: KeyEquivalent = "."
    static let newPlaylist: KeyEquivalent = "n"
    /// Con ⇧⌘.
    static let playlistFromSelection: KeyEquivalent = "n"
}

/// La fila que hay que dejar a la vista en una página.
struct RevealRequest: Equatable {
    let page: ObjectIdentifier
    let index: Int
}

extension RootModel {
    /// Solo mira si suena una canción, no cuál: el menú «Controles» no se rehace con cada una.
    var canGoToCurrentSong: Bool { player?.summary.hasSong == true }

    /// ⌘L. Si la canción está en la lista que se ve, la selecciona y la enseña; si no, abre su álbum
    /// y hace lo mismo allí. Presto no sabe desde qué lista se puso. Con la letra a pantalla completa, la
    /// cierra, como todo lo que lleva a una página.
    ///
    /// Devuelve la tarea que espera al álbum, si hay que esperarlo.
    @discardableResult
    func goToCurrentSong() -> Task<Void, Never>? {
        guard canGoToCurrentSong, let now = player?.nowPlaying, let row = SongMenuItems.row(now, isExplicit: false) else { return nil }
        if reveal(now.trackIDs) {
            closeFullScreenLyrics()
            return nil
        }
        let origin = navigation.current.id
        let target = LibraryTarget.track(row, route: .home)
        perform(.goToAlbum(source.links(of: target).album), on: target)
        // Si ya se sabía cuál es, está abierto: es el único en el que se puede seleccionar.
        let opened = navigation.current.id == origin ? nil : navigation.current.id
        return Task { await revealInAlbum(now.trackIDs, from: origin, opened: opened) }
    }

    @discardableResult
    private func reveal(_ ids: [String]) -> Bool {
        guard let (page, tracks) = shownList, let index = tracks.firstIndex(where: { ids.contains($0.id) }) else { return false }
        page.click(index)
        revealRequest = RevealRequest(page: ObjectIdentifier(page), index: index)
        return true
    }

    /// El álbum puede tardar en saberse cuál es y en llegar. Si mientras tanto se va a otra página,
    /// se deja estar.
    private func revealInAlbum(_ ids: [String], from origin: NavigationModel.Entry.ID, opened: NavigationModel.Entry.ID?) async {
        var album = opened
        for _ in 0..<100 {
            let current = navigation.current
            if current.id != origin {
                guard current.route.isAlbum, album == nil || album == current.id else { return }
                album = current.id
            } else if album != nil {
                return
            }
            if current.route.isAlbum, reveal(ids) { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Hay una hoja o una pregunta encima de la ventana.
    var hasDialog: Bool { info.isPresented || editing.prompt != nil || editing.choice != nil }

    /// La pregunta para hacer una playlist con lo elegido, sea una canción o varias. `nil` si no se puede:
    /// con la letra a pantalla completa, lo elegido no se ve, y con un diálogo delante no saldría otro.
    var newPlaylistPrompt: LibraryPrompt? {
        guard !isLyricsFullScreen, !hasDialog, source.canEditLibrary, let (tracks, route) = selectedTracks else { return nil }
        // Como en el menú de varias: casi siempre basta con preguntar por la primera.
        guard tracks.prefix(SelectionMenuState.inspected).contains(where: { source.libraryMenu(for: .track($0, route: route))?.playlists != nil }) else { return nil }
        return tracks.count == 1 ? .newPlaylist(.track(tracks[0], route: route)) : .newPlaylistWith(tracks, route: route)
    }

    func newPlaylistFromSelection() {
        if let prompt = newPlaylistPrompt { editing.ask(prompt) }
    }

    /// La que suena, si hay algo que hacer con ella: en directo o sin nada, no.
    var playingSong: (player: PlayerBarModel, now: NowPlaying)? {
        guard let player, let now = player.nowPlaying, SongMenuItems.row(now, isExplicit: false) != nil else { return nil }
        return (player, now)
    }
}

/// «Canción actual», al final del menú «Canción»: lo mismo que el «…» de la barra. Es la manera de
/// marcarla como favorita o añadirla a la biblioteca sin buscarla en una lista, y con el teclado.
struct NowPlayingSongMenu: View {
    let root: RootModel?

    var body: some View {
        if let root, let (player, now) = root.playingSong {
            // La marca puede cambiar desde la estrella: así se entera.
            let _ = root.source.favorites?.isFavorite(track: now.trackIDs.first ?? "")
            Menu(L10n.nowPlayingMenu.text) { SongMenuItems(player: player, now: now, root: root) }
        } else {
            Button(L10n.nowPlayingMenu.text) {}.disabled(true)
        }
    }
}

/// «Archivo › Nueva», como en Música: una playlist vacía o con las canciones elegidas, o una carpeta.
struct NewPlaylistMenu: View {
    let root: RootModel?

    var body: some View {
        let canCreate = root?.source.canEditLibrary == true && root?.isLyricsFullScreen == false && root?.hasDialog == false
        Menu(L10n.newMenu.text) {
            Button(L10n.newPlaylistItem.text) { root?.editing.ask(.newEmptyPlaylist) }
                .keyboardShortcut(MenuShortcut.newPlaylist, modifiers: .command)
                .disabled(!canCreate)
            Button(L10n.playlistFromSelection.text) { root?.newPlaylistFromSelection() }
                .keyboardShortcut(MenuShortcut.playlistFromSelection, modifiers: [.command, .shift])
                .disabled(root?.newPlaylistPrompt == nil)
            Button(L10n.newPlaylistFolder.text) { root?.editing.ask(.newFolder(parent: nil, containing: nil)) }
                .disabled(!canCreate)
        }
    }
}
