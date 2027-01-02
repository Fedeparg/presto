import SwiftUI

// Lo que lleva cada menú de la barra, con el orden, los nombres, los iconos y los atajos de Música. Lo que solo tiene
// Presto va al final de cada uno. «Canción» está en `Components/SongBar.swift`. Qué falta de Música y por qué, en
// `docs/fases/fase-10-menus.md`.

/// «Visualización». «Pantalla completa» la pone el sistema.
struct ViewMenu: View {
    let root: RootModel?
    let mini: MiniPlayerModel?

    var body: some View {
        let isQueueVisible = root?.isQueueVisible ?? (mini?.panel == .queue), isLyricsVisible = root?.isLyricsVisible ?? (mini?.panel == .lyrics)
        PageMenu(root: root)
        Divider()
        FindInPageButton(root: root)
        Divider()
        Button((isQueueVisible ? L10n.hideQueue : .showQueue).text) { root?.toggleQueue() ?? mini?.toggle(.queue) }
            .keyboardShortcut("u", modifiers: [.command, .option])
            .disabled(!(root?.canToggleQueue ?? mini?.canToggle(.queue) ?? false))
        Button((isLyricsVisible ? L10n.hideLyrics : .showLyrics).text) { root?.toggleLyrics() ?? mini?.toggle(.lyrics) }
            .keyboardShortcut("u", modifiers: [.command, .control])
            .disabled(!(root?.canToggleLyrics ?? mini?.canToggle(.lyrics) ?? false))
    }
}

/// Lo de «Visualización» que solo tiene Presto.
struct ViewExtrasMenu: View {
    let player: PlayerBarModel?

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Divider()
        LyricsExtrasCommands(player: player)
        Divider()
        TextSizeMenu()
        Divider()
        Button(L10n.debugPanel.text) { openWindow(id: DebugPanelScene.id) }
            .keyboardShortcut("d", modifiers: [.command, .shift])
    }
}

/// «Controles». Cada parte es una vista para que al cambiar de canción solo se rehaga lo que depende de ella.
struct ControlsMenu: View {
    let player: PlayerBarModel?
    let root: RootModel?

    var body: some View {
        PlayerMenu(player: player, root: root)
        Divider()
        VolumeMenu(player: player)
        Divider()
        PlaybackOrderMenu(player: player, isInBar: true)
        Divider()
        BackButton(root: root)
        Divider()
        SeekMenu(player: player)
    }
}

/// «Atrás» está aquí, como en Música, y no en «Ir».
private struct BackButton: View {
    let root: RootModel?

    var body: some View {
        Button(L10n.back.text) { root?.goBack() }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(root?.navigation.canGoBack != true)
    }
}

/// «Cuenta». La cuenta es la del Mac: lo demás de este menú de Música es de su tienda.
struct AccountMenu: View {
    let root: RootModel?
    let settings: SettingsModel?

    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button(L10n.accountSettings.text) { open() }
        // Se pregunta en Ajustes, que es donde se explica lo que se borra.
        Button(L10n.signOut.text) {
            settings?.askToSignOut()
            open()
        }
        .disabled(settings == nil || root?.sidebar.account == nil)
    }

    private func open() {
        if let instead = UIAutomation.openSettings { instead() } else { openSettings() }
    }
}

/// «Ventana», entre lo que pone el sistema y «Traer todo al frente».
struct WindowMenu: View {
    let root: RootModel?

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        let isOpen = MiniPlayerPresence.shared.isOpen
        Group {
            Divider()
            // SwiftUI solo pone en el menú las ventanas únicas cuando hay más de una con órdenes, y las
            // otras las llevan quitadas: sin esto no habría manera de volver a la principal desde aquí.
            Button { openWindow(id: MiniPlayerScene.mainWindowID) } label: { Label { Text(verbatim: "Presto") } icon: { Image(systemName: "macwindow") } }
                .keyboardShortcut("0", modifiers: .command)
            Toggle(isOn: Binding { isOpen } set: { _ in perform(.toggle) }) { Label(MiniPlayerCommand.toggle.title(isOpen: isOpen).text, systemImage: "rectangle.on.rectangle") }
                .keyboardShortcut(MiniPlayerCommand.toggle.key, modifiers: MiniPlayerCommand.toggle.modifiers)
            Divider()
            Button(MiniPlayerCommand.swap.title(isOpen: isOpen).text) { perform(.swap) }
                .keyboardShortcut(MiniPlayerCommand.swap.key, modifiers: MiniPlayerCommand.swap.modifiers)
            // A ventana completa, con la letra o, si no tiene, con la cola.
            Toggle(L10n.nowPlaying.text, isOn: Binding { root?.isLyricsFullScreen == true } set: { _ in root?.toggleNowPlaying() })
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(root?.canToggleNowPlaying != true)
        }
        .labelStyle(.titleAndIcon)
    }

    private func perform(_ command: MiniPlayerCommand) {
        command.perform(isOpen: MiniPlayerPresence.shared.isOpen, open: openWindow, dismiss: dismissWindow)
    }
}

/// También está en Ajustes, como en Música. Aquí queda a mano mientras se usa.
struct MiniPlayerOnTopToggle: View {
    @AppStorage(MiniPlayerSettings.staysOnTopKey) private var staysOnTop = false

    var body: some View { Toggle(L10n.miniPlayerOnTop.text, isOn: $staysOnTop) }
}

/// «Ayuda». Las dos páginas están en el repositorio de Presto y se abren en el navegador.
struct HelpMenu: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(HelpPage.guide.address) } label: { Label(L10n.prestoHelp.text, systemImage: "lightbulb") }
            .keyboardShortcut("?", modifiers: .command)
            .labelStyle(.titleAndIcon)
        Divider()
        Button(L10n.keyboardShortcuts.text) { openURL(HelpPage.shortcuts.address) }
    }
}

enum HelpPage: CaseIterable {
    case guide, shortcuts

    /// En el idioma de los textos de la app.
    var address: URL { Self.repository.appending(path: path(isSpanish: L10n.locale.language.languageCode == .spanish)) }

    private static let repository = URL(string: "https://github.com/Fedeparg/presto/blob/main")!

    func path(isSpanish: Bool) -> String {
        switch self {
        case .guide: isSpanish ? "README.es.md" : "README.md"
        case .shortcuts: isSpanish ? "docs/ATAJOS.md" : "docs/SHORTCUTS.md"
        }
    }
}
