import SwiftUI

/// Barra lateral: secciones fijas y playlists del usuario.
struct SidebarView: View {
    let root: RootModel

    var body: some View {
        List(selection: selection) {
            row(.search, .search, "magnifyingglass")
            row(.home, .home, "house")
            row(.browse, .browse, "square.grid.2x2")
            row(.radio, .radio, "dot.radiowaves.left.and.right")

            Section(L10n.library.text) {
                row(.recentlyAdded, .recentlyAdded, "clock")
                row(.libraryArtists, .artists, "music.microphone")
                row(.libraryAlbums, .albums, "square.stack")
                row(.librarySongs, .songs, "music.note")
            }

            if !root.playlists.isEmpty {
                Section(L10n.playlists.text) {
                    ForEach(root.playlists) { SidebarPlaylistRow(playlist: $0, root: root) }
                }
            }
        }
        .listStyle(.sidebar)
        .task { await root.followPlaylists() }
    }

    private var selection: Binding<Route?> {
        Binding {
            root.navigation.section
        } set: { route in
            if let route { root.select(section: route) }
        }
    }

    private func row(_ route: Route, _ title: L10n, _ symbol: String) -> some View {
        SidebarRow(title: title.text, symbol: symbol, route: route, root: root)
    }
}

private struct SidebarRow: View {
    let title: String
    let symbol: String
    let route: Route
    let root: RootModel

    var body: some View {
        Label { Text(verbatim: title).lineLimit(1) } icon: { Image(systemName: symbol).foregroundStyle(Color.accentColor) }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // La lista no avisa al pulsar la sección ya elegida; Music.app vuelve a su primera página.
            .simultaneousGesture(TapGesture().onEnded {
                if root.navigation.section == route { root.select(section: route) }
            })
            .onHover { root.prefetcher.hover(route, isInside: $0) }
            .tag(route)
    }
}

/// Playlist o carpeta plegable, con las carpetas anidadas que haga falta.
private struct SidebarPlaylistRow: View {
    let playlist: SidebarPlaylist
    let root: RootModel

    @State private var isExpanded = false

    var body: some View {
        if !playlist.children.isEmpty {
            DisclosureGroup(isExpanded: $isExpanded) {
                ForEach(playlist.children) { SidebarPlaylistRow(playlist: $0, root: root) }
            } label: {
                Label { Text(verbatim: playlist.name).lineLimit(1) } icon: { Image(systemName: "folder").foregroundStyle(Color.accentColor) }
            }
            .selectionDisabled()
        } else if let route = playlist.route {
            SidebarRow(title: playlist.name, symbol: "music.note.list", route: route, root: root)
                .modifier(LibrarySidebarMenu(card: MediaCard(id: playlist.id, title: playlist.name, route: route), root: root))
        } else {
            Label { Text(verbatim: playlist.name).lineLimit(1) } icon: { Image(systemName: "folder").foregroundStyle(Color.accentColor) }
                .selectionDisabled()
        }
    }
}

/// Cambiar el nombre, borrar y demás, desde la barra lateral.
private struct LibrarySidebarMenu: ViewModifier {
    let card: MediaCard
    let root: RootModel

    func body(content: Content) -> some View {
        if root.source.canEditLibrary {
            content.contextMenu { LibraryMenuItems(target: .card(card), root: root) }
        } else {
            content
        }
    }
}
