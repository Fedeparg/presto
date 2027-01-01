import SwiftUI

/// Las órdenes del minirreproductor en el menú Ventana, con los nombres y los atajos de Música.
enum MiniPlayerCommand: CaseIterable {
    /// Lo abre o lo cierra sin tocar la ventana principal.
    case toggle
    /// Cambia una ventana por la otra.
    case swap
    /// El botón verde: a la ventana principal, con el reproductor a pantalla completa. No está en el menú.
    case fullScreen

    var key: KeyEquivalent { "m" }
    var modifiers: EventModifiers { self == .toggle ? [.command, .option] : [.command, .shift] }

    func title(isOpen: Bool) -> L10n {
        switch self {
        case .toggle: .miniPlayer
        case .swap: isOpen ? .switchFromMiniPlayer : .switchToMiniPlayer
        case .fullScreen: .fullScreenLyrics
        }
    }

    enum Step: Equatable { case openMini, closeMini, openMain, closeMain, showFullScreen }

    /// Primero se abre y luego se cierra: así nunca hay un momento sin ventanas.
    func steps(isOpen: Bool) -> [Step] {
        switch (self, isOpen) {
        case (.toggle, false): [.openMini]
        case (.toggle, true): [.closeMini]
        case (.swap, false): [.openMini, .closeMain]
        case (.swap, true): [.openMain, .closeMini]
        case (.fullScreen, _): [.openMain, .showFullScreen, .closeMini]
        }
    }

    @MainActor
    func perform(isOpen: Bool, open: OpenWindowAction, dismiss: DismissWindowAction) {
        for step in steps(isOpen: isOpen) {
            switch step {
            case .openMini: open(id: MiniPlayerScene.id)
            case .closeMini: dismiss(id: MiniPlayerScene.id)
            case .openMain: open(id: MiniPlayerScene.mainWindowID)
            case .closeMain: dismiss(id: MiniPlayerScene.mainWindowID)
            case .showFullScreen: MiniPlayerPresence.shared.showFullScreenPlayer(in: UIAutomation.root)
            }
        }
    }
}

struct MiniPlayerCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .windowSize) { MiniPlayerMenu() }
        // SwiftUI solo pone en el menú las ventanas únicas cuando hay más de una con órdenes, y las
        // otras las llevan quitadas: sin esto no habría manera de volver a la principal desde aquí.
        CommandGroup(before: .windowList) { MainWindowButton() }
    }
}

private struct MiniPlayerMenu: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage(MiniPlayerSettings.staysOnTopKey) private var staysOnTop = false

    var body: some View {
        let isOpen = MiniPlayerPresence.shared.isOpen
        Toggle(MiniPlayerCommand.toggle.title(isOpen: isOpen).text, isOn: Binding { isOpen } set: { _ in perform(.toggle) })
            .keyboardShortcut(MiniPlayerCommand.toggle.key, modifiers: MiniPlayerCommand.toggle.modifiers)
        Button(MiniPlayerCommand.swap.title(isOpen: isOpen).text) { perform(.swap) }
            .keyboardShortcut(MiniPlayerCommand.swap.key, modifiers: MiniPlayerCommand.swap.modifiers)
        // También está en Ajustes, como en Música. Aquí queda a mano mientras se usa.
        Toggle(L10n.miniPlayerOnTop.text, isOn: $staysOnTop)
    }

    private func perform(_ command: MiniPlayerCommand) {
        command.perform(isOpen: MiniPlayerPresence.shared.isOpen, open: openWindow, dismiss: dismissWindow)
    }
}

private struct MainWindowButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button { openWindow(id: MiniPlayerScene.mainWindowID) } label: { Text(verbatim: "Presto") }
            .keyboardShortcut("0", modifiers: .command)
    }
}
