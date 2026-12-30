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
    /// En Música siguen Géneros, Compositores, Vídeos musicales y Películas y TV, de ⌃⌘5 a ⌃⌘8.
    static let library = [
        SectionCommand(route: .recentlyAdded, title: .recentlyAdded, number: 1),
        SectionCommand(route: .libraryArtists, title: .artists, number: 2),
        SectionCommand(route: .libraryAlbums, title: .albums, number: 3),
        SectionCommand(route: .librarySongs, title: .songs, number: 4),
    ]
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
