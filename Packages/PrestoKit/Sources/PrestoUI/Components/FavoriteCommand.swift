import SwiftUI

/// Marcar o desmarcar la canción seleccionada desde el menú, y por tanto con el teclado.
struct FavoriteCommand {
    let isFavorite: Bool
    let toggle: @MainActor () -> Void

    /// «Quitar de favoritos» si ya lo es.
    var title: String { (isFavorite ? L10n.removeFromFavorites : .isFavorite).text }
}

extension RootModel {
    /// La canción seleccionada en la página que se ve, o en los resultados del buscador, y su lista.
    var selectedTrack: (track: TrackRow, route: Route)? {
        let entry = navigation.current
        if entry.route == .search {
            guard let selection = search.songSelection,
                  let route = (selection.isLibrary ? search.libraryPage : search.catalogPage)?.route else { return nil }
            let rows = selection.isLibrary ? search.librarySongRows : search.catalogSongRows
            return rows.indices.contains(selection.index) ? (rows[selection.index], route) : nil
        }
        let page = page(for: entry)
        guard let index = page.selectedTrack, let tracks = page.state.content?.tracks, tracks.indices.contains(index) else { return nil }
        return (tracks[index], page.route)
    }

    /// `nil` si no hay ninguna canción seleccionada o la biblioteca no se puede editar. Leerlo desde
    /// una vista la suscribe a la selección y a esa favorita.
    var favoriteCommand: FavoriteCommand? {
        guard source.canEditLibrary, let favorites = source.favorites, let (track, route) = selectedTrack else { return nil }
        let isFavorite = favorites.isFavorite(track: track.id)
        return FavoriteCommand(isFavorite: isFavorite) { [source] in
            source.editLibrary(.setFavorite(!isFavorite), on: .track(track, route: route))
            AccessibilityNotification.Announcement((isFavorite ? L10n.removedFromFavorites : .addedToFavorites).text).post()
        }
    }
}

/// Elemento del menú para `RootModel.favoriteCommand`. No lleva atajo porque Música no tiene ninguno
/// para esto: https://support.apple.com/guide/music/keyboard-shortcuts-mus1019/mac
struct FavoriteMenuItem: View {
    let root: RootModel?

    var body: some View {
        let command = root?.favoriteCommand
        Button(command?.title ?? L10n.isFavorite.text) { command?.toggle() }
            .disabled(command == nil)
    }
}
