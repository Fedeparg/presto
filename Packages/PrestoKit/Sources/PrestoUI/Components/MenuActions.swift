import SwiftUI

extension EnvironmentValues {
    /// Como si VoiceOver estuviera encendido, que una prueba no lo puede encender.
    @Entry var offersEveryMenuAction = false
}

/// Todas las órdenes del menú de algo, como acciones de VoiceOver. Es una lista plana: lo que en el menú es un
/// submenú aquí es una acción por opción o, con las playlists, que pueden ser cientos, una hoja para elegir.
///
/// Hay que preguntar qué se puede hacer con cada fila que aparece, así que solo se usa con VoiceOver encendido.
///
/// Van escritas de la última a la primera, como en los demás menús: SwiftUI se las da al sistema al revés de como se
/// escriben (visto en macOS 27.3), y así quedan en el orden del menú. Lo vigila `MenuOrderTests`.
struct MenuActions: View {
    let target: LibraryTarget
    let root: RootModel
    /// Ya lo hace activar la fila.
    var skipsPlay = false
    /// Es una fila de «Fijados».
    var isPinRow = false

    var body: some View {
        let _ = BodyCount.add("MenuActions")
        // Lo que se ofrece cambia con la biblioteca y con las marcas.
        let _ = root.source.libraryRevision?.value
        let _ = isMarked
        ForEach(root.menuCommands(for: target, isPinRow: isPinRow).joined().filter { !(skipsPlay && $0 == .play) }.reversed(), id: \.self) { action($0) }
    }

    private var isMarked: Bool {
        guard let favorites = root.source.favorites else { return false }
        if let track = target.track { return favorites.isFavorite(track: track.id) || favorites.isSuggestedLess(track: track.id) }
        if case .card(let card) = target { return favorites.isFavorite(card) || favorites.isSuggestedLess(card) }
        return false
    }

    @ViewBuilder private func action(_ command: MenuCommand) -> some View {
        switch command {
        case .addToPlaylist(let playlists):
            Button(command.title.text) { root.editing.choice = PlaylistChoice(target: target, playlists: playlists) }
        case .goToArtist(let artists) where !artists.isEmpty:
            ForEach(artists.reversed(), id: \.self) { artist in Button(L10n.goToArtist.text(artist.name)) { root.open(artist.route) } }
        case .moveToFolder(let move):
            ForEach(move.folders.reversed()) { folder in Button(L10n.moveToNamedFolder.text(folder.name)) { root.move(move, to: folder) } }
            if move.current != nil { Button(L10n.outOfFolder.text) { root.move(move, to: nil) } }
            Button(L10n.newFolder.text) { root.askNewFolder(for: move) }
        case .showInPlaylist(let playlists):
            ForEach(playlists.reversed()) { playlist in Button(L10n.showInNamedPlaylist.text(playlist.name)) { root.open(.playlist(id: playlist.id, library: true)) } }
        case .share(let address, _):
            Button(L10n.copyLink.text) { root.info.copy(address) }
        default:
            Button(command.title.text) { root.perform(command, on: target) }
        }
    }
}

/// Lo que con el ratón se hace arrastrando, como acciones a mano también sin VoiceOver: Control por voz las usa. Con
/// VoiceOver ya las pone `MenuActions`, y saldrían dos veces.
struct DragActions<Actions: View>: ViewModifier {
    @ViewBuilder let actions: () -> Actions

    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver
    @Environment(\.offersEveryMenuAction) private var offersAll

    func body(content: Content) -> some View {
        content.accessibilityActions { if !usesVoiceOver, !offersAll { actions() } }
    }
}

/// A qué playlist se añade algo.
struct PlaylistChoice: Identifiable {
    let id = UUID()
    let target: LibraryTarget
    let playlists: [LibraryPlaylistChoice]
}

/// La hoja que hace de submenú «Añadir a una playlist» para quien llega por las acciones de VoiceOver.
struct PlaylistChooser: ViewModifier {
    let root: RootModel

    @Environment(\.textScale) private var textScale

    func body(content: Content) -> some View {
        @Bindable var editing = root.editing
        // El nombre de una nueva se pregunta en otro diálogo, que no puede salir hasta que esta se ha ido.
        content.sheet(item: $editing.choice, onDismiss: { editing.askPending() }) { choice in
            PlaylistChooserList(choice: choice, root: root).environment(\.textScale, textScale)
        }
    }
}

struct PlaylistChooserList: View {
    let choice: PlaylistChoice
    let root: RootModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: L10n.addToPlaylist.text).prestoFont(.headline).accessibilityAddTraits(.isHeader)
                Text(verbatim: choice.target.name).prestoFont(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            .padding(16)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    row(L10n.newPlaylist.text, "plus") { root.editing.pending = .newPlaylist(choice.target) }
                    ForEach(choice.playlists) { playlist in
                        row(playlist.name, "music.note.list") { root.source.editLibrary(.addToPlaylist(id: playlist.id), on: choice.target) }
                    }
                }
                .padding(.vertical, 6)
            }
            Divider()
            HStack {
                Spacer()
                Button(L10n.cancel.text, role: .cancel) { root.editing.choice = nil }.keyboardShortcut(.cancelAction)
            }
            .prestoFont(.body)
            .padding(16)
        }
        .frame(width: 360, height: 420)
    }

    private func row(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button {
            action()
            root.editing.choice = nil
        } label: {
            Label(title, systemImage: symbol).prestoFont(.body).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 6).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
