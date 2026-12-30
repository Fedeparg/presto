import SwiftUI

/// Barra lateral: secciones fijas y playlists del usuario.
struct SidebarView: View {
    let root: RootModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        List(selection: selection) {
            row(.search, .search, "magnifyingglass")
            row(.home, .home, "house")
            row(.browse, .browse, "square.grid.2x2")
            row(.radio, .radio, "dot.radiowaves.left.and.right")

            Section(L10n.library.text) {
                SidebarPins(root: root)
                row(.recentlyAdded, .recentlyAdded, "clock")
                row(.libraryArtists, .artists, "music.microphone")
                row(.libraryAlbums, .albums, "square.stack")
                row(.librarySongs, .songs, "music.note")
                row(.libraryMusicVideos, .musicVideos, "music.note.tv")
                row(.madeForYou, .madeForYou, "person.crop.square")
            }

            Section(L10n.playlists.text) {
                row(.libraryPlaylists, .allPlaylists, "square.grid.3x3")
                ForEach(root.sidebar.playlists) { SidebarPlaylistRow(playlist: $0, root: root) }
            }
        }
        .listStyle(.sidebar)
        // Las playlists y los fijados que llegan de Apple entran y salen con la animación de la lista. Al
        // abrir la app no hay nada que animar: lo guardado está desde el primer fotograma.
        .animation(reduceMotion ? nil : .smooth, value: root.sidebar)
        // Como en Música: fija abajo, con las filas pasando por detrás.
        .safeAreaBar(edge: .bottom) { SidebarAccountRow(root: root) }
        // Con el borde suave, que es el que sale solo, la fila de detrás se lee a través del nombre.
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        .task { await root.followSidebar() }
    }

    private var selection: Binding<SidebarItem?> {
        Binding {
            root.sidebarItem
        } set: { item in
            if let item { root.select(item) }
        }
    }

    private func row(_ route: Route, _ title: L10n, _ symbol: String) -> some View {
        SidebarRow(title: title.text, symbol: symbol, route: route, root: root)
    }
}

/// Icono y nombre. Lo que tiene carátula la enseña en miniatura en vez del símbolo.
private struct SidebarLabel: View {
    let title: String
    let symbol: String
    var artwork: ArtworkSpec?
    var isCircle = false

    /// Lado de la miniatura en Música, con el tamaño de barra lateral mediano.
    private static let thumbnailSide: CGFloat = 22

    var body: some View {
        Label {
            Text(verbatim: title).lineLimit(1)
        } icon: {
            if let artwork {
                ArtworkView(artwork, side: Self.thumbnailSide, cornerRadius: 4, isCircle: isCircle, placeholder: symbol)
            } else {
                Image(systemName: symbol).foregroundStyle(Color.accentColor)
            }
        }
    }
}

private struct SidebarRow: View {
    let title: String
    let symbol: String
    let route: Route
    let root: RootModel
    var artwork: ArtworkSpec?

    var body: some View {
        SidebarLabel(title: title, symbol: symbol, artwork: artwork).modifier(SidebarItemRow(item: .section(route), route: route, root: root))
    }
}

/// Lo que hace que una etiqueta sea una fila que se puede elegir.
private struct SidebarItemRow: ViewModifier {
    let item: SidebarItem
    let route: Route
    let root: RootModel

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // La lista no avisa al pulsar la sección ya elegida; Music.app vuelve a su primera página.
            .simultaneousGesture(TapGesture().onEnded {
                if root.sidebarItem == item { root.select(item) }
            })
            .onHover { root.prefetcher.hover(route, isInside: $0) }
            .tag(item)
    }
}

/// «Fijados»: abre su página y, desplegado, enseña lo fijado.
private struct SidebarPins: View {
    let root: RootModel

    @AppStorage(SidebarPins.expandedKey) private var isExpanded = false

    static let expandedKey = "sidebar.pins.expanded"

    var body: some View {
        // Siempre desplegable, aunque no haya nada: la fila no cambia de forma al llegar los fijados.
        DisclosureGroup(isExpanded: $isExpanded) {
            ForEach(root.sidebar.pins) { pin in
                SidebarLabel(title: pin.title, symbol: pin.shape.placeholder, artwork: pin.artwork, isCircle: pin.shape == .circle)
                    .modifier(SidebarItemRow(item: .pin(id: pin.id), route: pin.route, root: root))
            }
        } label: {
            SidebarRow(title: L10n.pins.text, symbol: "pin", route: .pins, root: root)
        }
        .tag(SidebarItem.section(.pins))
    }
}

/// La cuenta: foto o iniciales, y el nombre. Mientras no se sabe de quién es, no ocupa sitio.
private struct SidebarAccountRow: View {
    let root: RootModel

    private static let side: CGFloat = 28

    var body: some View {
        ZStack {
            if let account = root.sidebar.account {
                HStack(spacing: 6) {
                    avatar(account)
                    Text(verbatim: account.name).fontWeight(.semibold).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .accessibilityElement(children: .combine)
                .transition(.opacity)
            }
        }
        .animation(.smooth, value: root.sidebar.account)
    }

    @ViewBuilder private func avatar(_ account: SidebarAccount) -> some View {
        if let artwork = account.artwork {
            ArtworkView(artwork, side: Self.side, isCircle: true, placeholder: "person.crop.circle")
        } else if account.initials.isEmpty {
            Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary).frame(width: Self.side, height: Self.side)
        } else {
            Text(verbatim: account.initials)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: Self.side, height: Self.side)
                .background(Color.indigo.mix(with: .gray, by: 0.5).gradient, in: .circle)
                .accessibilityHidden(true)
        }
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
                SidebarLabel(title: playlist.name, symbol: "folder")
            }
            .selectionDisabled()
        } else if let route = playlist.route {
            SidebarRow(title: playlist.name, symbol: playlist.isFavorites ? "star.square" : "music.note.list", route: route, root: root, artwork: playlist.isFavorites ? nil : playlist.artwork)
                .modifier(LibrarySidebarMenu(card: MediaCard(id: playlist.id, title: playlist.name, route: route), root: root))
        } else {
            SidebarLabel(title: playlist.name, symbol: "folder")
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
