import SwiftUI

/// Barra lateral: secciones fijas y playlists del usuario.
struct SidebarView: View {
    let root: RootModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = BodyCount.add("SidebarView")
        List(selection: selection) {
            SidebarRows(root: root)
        }
        .listStyle(.sidebar)
        // Las playlists y los fijados que llegan de Apple entran y salen con la animación de la lista. Al
        // abrir la app no hay nada que animar: lo guardado está desde el primer fotograma.
        .animation(reduceMotion ? nil : .smooth, value: root.sidebar)
        // Como en Música: fija abajo, con las filas pasando por detrás.
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 0) {
                if let updates = root.updates { SidebarUpdateRow(model: updates) }
                SidebarAccountRow(root: root)
            }
        }
        // Con el borde suave, que es el que sale solo, la fila de detrás se lee a través del nombre.
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        .task { await root.followSidebar() }
        .overCurrentPage(of: root)
    }

    private var selection: Binding<SidebarItem?> {
        Binding {
            root.sidebarItem
        } set: { item in
            if let item { root.select(item) }
        }
    }
}

/// The rows, apart from the list: moving the highlight evaluates the list again, and with the rows in it, all of them.
private struct SidebarRows: View {
    let root: RootModel

    var body: some View {
        let _ = BodyCount.add("SidebarRows")
        row(.search, .search, "magnifyingglass")
        row(.home, .home, "house")
        row(.browse, .browse, "square.grid.2x2")
        row(.radio, .radio, "dot.radiowaves.left.and.right")

        Section {
            SidebarPins(root: root)
            row(.recentlyAdded, .recentlyAdded, "clock")
            row(.libraryArtists, .artists, "music.microphone")
            row(.libraryAlbums, .albums, "square.stack")
            row(.librarySongs, .songs, "music.note")
            row(.libraryMusicVideos, .musicVideos, "music.note.tv")
            row(.madeForYou, .madeForYou, "person.crop.square")
        } header: {
            header(.library)
        }

        Section {
            row(.libraryPlaylists, .allPlaylists, "square.grid.3x3")
                .contextMenu { NewFolderItem(root: root) }
                .modifier(DropTarget(spot: .playlists, root: root))
            ForEach(root.sidebar.playlists) { SidebarPlaylistRow(playlist: $0, root: root) }
        } header: {
            header(.playlists).contextMenu { NewFolderItem(root: root) }
        }
    }

    private func header(_ title: L10n) -> some View {
        // Como en Música. El que pone la lista por su cuenta es el terciario, más flojo.
        Text(verbatim: title.text).foregroundStyle(.secondary).modifier(SidebarFont(isHeader: true)).accessibilityAddTraits(.isHeader)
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

    @Environment(\.sidebarRowSize) private var rowSize

    var body: some View {
        let _ = BodyCount.add("SidebarLabel")
        // El icono no crece con el texto: la lista le guarda una columna fija y taparía el nombre.
        Label {
            Text(verbatim: title).prestoLineLimit(1).modifier(SidebarFont())
        } icon: {
            if let artwork {
                ArtworkView(artwork, side: rowSize.thumbnailSide, cornerRadius: 4, isCircle: isCircle, placeholder: symbol)
            } else {
                // Decorativo: el nombre está al lado.
                SidebarSymbol(name: symbol).accessibilityHidden(true)
            }
        }
    }
}

/// Del color de énfasis, como en Música; el sistema los pone del color del texto. En la fila elegida, con la
/// ventana activa y el foco en la lista, el fondo es de ese mismo color y el símbolo va en blanco, como el nombre.
private struct SidebarSymbol: View {
    let name: String

    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        Image(systemName: name).foregroundStyle(prominence == .increased ? AnyShapeStyle(.white) : AnyShapeStyle(GlassInk()))
    }
}

/// Al 100 % la letra la pone la lista, según el tamaño de la barra lateral de Ajustes del Sistema.
/// Ampliado, el mismo tamaño por lo que se haya elegido en la app.
private struct SidebarFont: ViewModifier {
    var isHeader = false

    @Environment(\.sidebarRowSize) private var rowSize
    @Environment(\.textScale) private var textScale

    func body(content: Content) -> some View {
        content.transformEnvironment(\.font) { font in
            if textScale != 1 { font = (isHeader ? Font.subheadline.weight(.semibold) : rowSize.font).scaled(by: textScale) }
        }
    }
}

extension SidebarRowSize {
    fileprivate var font: Font {
        switch self {
        case .small: .subheadline
        case .large: .title3
        default: .body
        }
    }

    /// Lado de las miniaturas según «Tamaño de los iconos de la barra lateral», en Ajustes del Sistema.
    /// La lista ya cambia sola el texto, los símbolos y el alto de las filas. En el mediano, el de Música.
    var thumbnailSide: CGFloat {
        switch self {
        case .small: 18
        case .large: 26
        default: 22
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
        let _ = BodyCount.add("SidebarPins")
        // Siempre desplegable, aunque no haya nada: la fila no cambia de forma al llegar los fijados.
        DisclosureGroup(isExpanded: $isExpanded) {
            ForEach(root.sidebar.pins) { pin in
                SidebarLabel(title: pin.title, symbol: pin.shape.placeholder, artwork: pin.artwork, isCircle: pin.shape == .circle)
                    .modifier(SidebarItemRow(item: .pin(id: pin.id), route: pin.route, root: root))
                    .modifier(LibrarySidebarMenu(target: pin.target, root: root, isPinRow: true))
                    .modifier(PinActions(pin: pin, root: root))
                    .modifier(DragSource(root: root) { .pin(pin) })
                    .modifier(DropTarget(spot: .pin(id: pin.id), root: root))
            }
        } label: {
            // El sistema da por cabecera lo que se despliega; en VoiceOver solo lo son «Biblioteca» y «Playlists».
            SidebarRow(title: L10n.pins.text, symbol: "pin", route: .pins, root: root).modifier(DropTarget(spot: .pins, root: root, hasArrow: true))
        }
        .accessibilityRemoveTraits(.isHeader)
        .accessibilityAddTraits(.isStaticText)
        .tag(SidebarItem.section(.pins))
    }
}

/// Mover y desfijar sin arrastrar ni abrir el menú.
private struct PinActions: ViewModifier {
    let pin: SidebarPin
    let root: RootModel

    func body(content: Content) -> some View {
        content.modifier(DragActions {
            guard root.source.canEditLibrary, let index = root.sidebar.pins.firstIndex(where: { $0.id == pin.id }) else { return [] }
            return [action(.unpin(PinKind(pin.target)))] + LibraryMoves(at: index, of: root.sidebar.pins.count).each.map { action(.movePin($0)) }
        })
    }

    private func action(_ command: MenuCommand) -> NamedAction {
        NamedAction(command.title.text) { root.perform(command, on: pin.target) }
    }
}

/// La cuenta: foto o iniciales, y el nombre, o «Cuenta» si Apple no lo dice. Abre los Ajustes de la app.
/// Sin sesión no ocupa sitio.
private struct SidebarAccountRow: View {
    let root: RootModel

    @Environment(\.openSettings) private var openSettings
    @Environment(\.sidebarRowSize) private var rowSize

    private var side: CGFloat { rowSize.thumbnailSide + 6 }

    var body: some View {
        let _ = BodyCount.add("SidebarAccountRow")
        ZStack {
            if let account = root.sidebar.account {
                Button(action: open) {
                    HStack(spacing: 6) {
                        AccountAvatar(account: account, side: side)
                        Text(verbatim: account.name.isEmpty ? L10n.account.text : account.name).prestoFont(.body.weight(.semibold)).prestoLineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .contentShape(.rect(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .help(L10n.opensSettings.text)
                // La etiqueta es el nombre, que es lo que se ve y lo que se dice en Control por voz.
                .accessibilityHint(L10n.opensSettings.text)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .transition(.opacity)
            }
        }
        .animation(.smooth, value: root.sidebar.account)
    }

    private func open() {
        if let instead = UIAutomation.openSettings { instead() } else { openSettings() }
    }
}

/// Playlist o carpeta plegable, con las carpetas anidadas que haga falta.
private struct SidebarPlaylistRow: View {
    let playlist: SidebarPlaylist
    let root: RootModel

    @State private var isExpanded = false

    var body: some View {
        let _ = BodyCount.add("SidebarPlaylistRow")
        if !playlist.children.isEmpty {
            DisclosureGroup(isExpanded: $isExpanded) {
                ForEach(playlist.children) { SidebarPlaylistRow(playlist: $0, root: root) }
            } label: {
                folder
            }
            .accessibilityRemoveTraits(.isHeader)
            .accessibilityAddTraits(.isStaticText)
            .tag(SidebarItem.folder(id: playlist.id))
        } else if let route = playlist.route {
            SidebarRow(title: playlist.name, symbol: playlist.isFavorites ? "star.square" : "music.note.list", route: route, root: root, artwork: playlist.isFavorites ? nil : playlist.artwork)
                .modifier(LibrarySidebarMenu(target: .card(MediaCard(id: playlist.id, title: playlist.name, route: route)), root: root))
                .modifier(DragSource(root: root) { .playlist(playlist) })
                .modifier(DropTarget(spot: .playlist(id: playlist.id), root: root))
        } else {
            folder.tag(SidebarItem.folder(id: playlist.id))
        }
    }

    private var folder: some View {
        SidebarLabel(title: playlist.name, symbol: "folder")
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .contextMenu { FolderMenuItems(folder: playlist, root: root) }
            .modifier(DragSource(root: root) { .playlist(playlist) })
            .modifier(DropTarget(spot: .playlist(id: playlist.id), root: root, hasArrow: !playlist.children.isEmpty))
    }
}

/// El menú de lo que hay en la barra lateral: el de su tarjeta. Con la edición apagada queda lo demás:
/// reproducir, ir y compartir.
private struct LibrarySidebarMenu: ViewModifier {
    let target: LibraryTarget
    let root: RootModel
    var isPinRow = false

    /// De una canción fijada, la suya: la fila abre su álbum.
    private var card: MediaCard {
        switch target {
        case .card(let card): card
        case .track(let track, _): MediaCard(id: track.id, title: track.title, playable: .track(track))
        }
    }

    func body(content: Content) -> some View {
        if card.hasMenu {
            content
                .contextMenu { LibraryMenuItems(target: target, root: root, isPinRow: isPinRow) }
                .modifier(MenuAccessibility(target: target, root: root, isPinRow: isPinRow))
                .modifier(CardFavoriteLoad(card: card))
        } else {
            content
        }
    }
}
