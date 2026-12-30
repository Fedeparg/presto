import SwiftUI

/// Las órdenes del minirreproductor en el menú Ventana, con los nombres y los atajos de Música.
enum MiniPlayerCommand: CaseIterable {
    /// Lo abre o lo cierra sin tocar la ventana principal.
    case toggle
    /// Cambia una ventana por la otra.
    case swap

    var key: KeyEquivalent { "m" }
    var modifiers: EventModifiers { self == .toggle ? [.command, .option] : [.command, .shift] }

    func title(isOpen: Bool) -> L10n {
        switch self {
        case .toggle: .miniPlayer
        case .swap: isOpen ? .switchFromMiniPlayer : .switchToMiniPlayer
        }
    }

    enum Step: Equatable { case openMini, closeMini, openMain, closeMain }

    /// Primero se abre y luego se cierra: así nunca hay un momento sin ventanas.
    func steps(isOpen: Bool) -> [Step] {
        switch (self, isOpen) {
        case (.toggle, false): [.openMini]
        case (.toggle, true): [.closeMini]
        case (.swap, false): [.openMini, .closeMain]
        case (.swap, true): [.openMain, .closeMini]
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
        // En Música está en Ajustes ▸ Avanzado. Presto aún no tiene ventana de Ajustes.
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
