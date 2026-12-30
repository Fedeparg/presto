import SwiftUI

// Órdenes de los menús que no son de una sola pieza: ir a la canción que suena, la canción que
// suena en el menú «Canción» y la playlist nueva del menú «Archivo». Los nombres, los atajos y el
// sitio son los de Música: están en su `MainMenu.nib`, dentro de macOS.

/// Los atajos con letra de las órdenes de este archivo y de «Controles».
enum MenuShortcut {
    static let goToCurrentSong: KeyEquivalent = "l"
    /// Con ⇧⌘.
    static let playlistFromSelection: KeyEquivalent = "n"
}

/// La fila que hay que dejar a la vista en una página.
struct RevealRequest: Equatable {
    let page: ObjectIdentifier
    let index: Int
}

extension MenuCommand {
    /// Las órdenes que se van a otra página.
    var leavesThePage: Bool {
        switch self {
        case .goToAlbum, .goToArtist: true
        default: false
        }
    }
}

extension RootModel {
    /// Con la letra a pantalla completa la página no se ve: lo que la cambia no se ofrece.
    var canNavigate: Bool { !isLyricsFullScreen }
    var canGoBackFromMenu: Bool { canNavigate && navigation.canGoBack }
    var canGoForwardFromMenu: Bool { canNavigate && navigation.canGoForward }

    /// Solo mira si suena algo, no qué: el menú «Controles» no se rehace con cada canción.
    var canGoToCurrentSong: Bool { canNavigate && player?.summary.hasContent == true && player?.summary.isLive == false }

    /// ⌘L. Si la canción está en la lista que se ve, la selecciona y la enseña; si no, abre su álbum
    /// y hace lo mismo allí. Presto no sabe desde qué lista se puso.
    ///
    /// Devuelve la tarea que espera al álbum, si hay que esperarlo.
    @discardableResult
    func goToCurrentSong() -> Task<Void, Never>? {
        guard canGoToCurrentSong, let now = player?.nowPlaying, let row = SongMenuItems.row(now, isExplicit: false) else { return nil }
        if reveal(now.trackIDs) { return nil }
        let origin = navigation.current.id
        let target = LibraryTarget.track(row, route: .home)
        perform(.goToAlbum(source.links(of: target).album), on: target)
        // Si ya se sabía cuál es, está abierto: es el único en el que se puede seleccionar.
        let opened = navigation.current.id == origin ? nil : navigation.current.id
        return Task { await revealInAlbum(now.trackIDs, from: origin, opened: opened) }
    }

    /// La lista de canciones que se ve y la página que guarda su selección. En Buscar con resultados no
    /// es la página de categorías, que está debajo.
    private var visibleList: (page: PageModel, tracks: [TrackRow])? {
        let entry = navigation.current
        if entry.route == .search, case .results = search.mode, let results = search.resultsPage { return (results, search.songRows) }
        let page = page(for: entry)
        return page.state.content.map { (page, $0.tracks) }
    }

    @discardableResult
    private func reveal(_ ids: [String]) -> Bool {
        guard let (page, tracks) = visibleList, let index = tracks.firstIndex(where: { ids.contains($0.id) }) else { return false }
        page.selectedTrack = index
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

    /// La canción elegida, si con ella se puede hacer una playlist nueva.
    var targetForNewPlaylist: LibraryTarget? {
        guard canNavigate, let target = selectedTarget else { return nil }
        let canAdd = menuCommands(for: target).joined().contains { if case .addToPlaylist = $0 { true } else { false } }
        return canAdd ? target : nil
    }

    func newPlaylistFromSelection() {
        if let target = targetForNewPlaylist { editing.ask(.newPlaylist(target)) }
    }

    /// La que suena, si hay algo que hacer con ella: en directo o sin nada, no.
    var playingSong: (player: PlayerBarModel, now: NowPlaying)? {
        guard let player, let now = player.nowPlaying, SongMenuItems.row(now, isExplicit: false) != nil else { return nil }
        return (player, now)
    }
}

/// «Canción que suena», al final del menú «Canción»: lo mismo que el «…» de la barra. Es la manera de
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

/// «Archivo › Nueva», como en Música. De lo que allí hay, Presto solo puede hacer una playlist a
/// partir de una canción.
struct NewPlaylistMenu: View {
    let root: RootModel?

    var body: some View {
        Menu(L10n.newMenu.text) {
            Button(L10n.playlistFromSelection.text) { root?.newPlaylistFromSelection() }
                .keyboardShortcut(MenuShortcut.playlistFromSelection, modifiers: [.command, .shift])
                .disabled(root?.targetForNewPlaylist == nil)
        }
    }
}
