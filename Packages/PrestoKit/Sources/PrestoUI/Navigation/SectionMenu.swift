import SwiftUI

/// Las secciones de la barra lateral en el menú «Navegación», con los atajos de Música: ⌥⌘ y un
/// número para las de Apple Music y ⌃⌘ y un número para las de la biblioteca.
struct SectionCommand: Hashable {
    let route: Route
    let title: L10n
    let number: Int

    var key: KeyEquivalent { KeyEquivalent(Character(String(number))) }

    static let appleMusic = [
        SectionCommand(route: .home, title: .home, number: 1),
        SectionCommand(route: .browse, title: .browse, number: 2),
        SectionCommand(route: .radio, title: .radio, number: 3),
    ]
    /// Géneros y Compositores (⌃⌘5 y ⌃⌘6) y Películas y TV (⌃⌘8) no existen en Presto: cada número
    /// sigue siendo el que tiene en Música.
    static let library = [
        SectionCommand(route: .recentlyAdded, title: .recentlyAdded, number: 1),
        SectionCommand(route: .libraryArtists, title: .artists, number: 2),
        SectionCommand(route: .libraryAlbums, title: .albums, number: 3),
        SectionCommand(route: .librarySongs, title: .songs, number: 4),
        SectionCommand(route: .libraryMusicVideos, title: .musicVideos, number: 7),
    ]
}

/// Lo primero del menú «Ir»: historial, recargar y buscar. Es una vista aparte para poder montarla en
/// una prueba y ver qué se apaga.
struct HistoryMenu: View {
    let root: RootModel?

    var body: some View {
        Button(L10n.back.text) { root?.goBack() }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(root?.navigation.canGoBack != true)
        Button(L10n.forward.text) { root?.goForward() }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(root?.navigation.canGoForward != true)
        Button(L10n.reload.text) { root?.reloadPage() }
            .keyboardShortcut("r", modifiers: .command)
            // Con la letra a pantalla completa la página no se ve. Lo demás la cierra.
            .disabled(root?.isLyricsFullScreen != false)
        Divider()
        Button(L10n.search.text) { root?.showSearch() }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(root == nil)
    }
}

struct SectionMenu: View {
    let root: RootModel?

    var body: some View {
        items(SectionCommand.appleMusic, modifiers: [.command, .option])
        Divider()
        items(SectionCommand.library, modifiers: [.command, .control])
    }

    private func items(_ commands: [SectionCommand], modifiers: EventModifiers) -> some View {
        ForEach(commands, id: \.self) { command in
            Button(command.title.text) { root?.select(section: command.route) }
                .keyboardShortcut(command.key, modifiers: modifiers)
                .disabled(root == nil)
        }
    }
}
