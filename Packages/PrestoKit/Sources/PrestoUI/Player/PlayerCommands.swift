import AppKit
import SwiftUI

/// Contenido del menú «Controles». Solo se rehace al empezar o dejar de sonar, no con cada canción.
struct PlayerMenu: View {
    let player: PlayerBarModel?
    /// Sin ventana principal activa no hay adónde ir.
    let root: RootModel?

    var body: some View {
        let _ = BodyCount.add("PlayerMenu")
        Button((player?.summary.isPlaying == true ? L10n.pause : .play).text) { player?.togglePlayPause() }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(player?.canTogglePlayPause != true)
        Button(L10n.next.text) { player?.next() }
            .keyboardShortcut(.rightArrow, modifiers: .command)
            .disabled(player?.canGoNext != true)
        Button(L10n.previous.text) { player?.previous() }
            .keyboardShortcut(.leftArrow, modifiers: .command)
            .disabled(player?.canGoPrevious != true)
        Button(L10n.libraryMix.text) { player?.actions.playLibraryMix?() }
            .keyboardShortcut(.space, modifiers: .option)
            .disabled(player?.actions.playLibraryMix == nil)
        Button(L10n.goToCurrentSong.text) { root?.goToCurrentSong() }
            .keyboardShortcut(MenuShortcut.goToCurrentSong, modifiers: .command)
            .disabled(root?.canGoToCurrentSong != true)
        Divider()
        Button(L10n.volumeUp.text) { player?.changeVolume(steps: 1) }
            .keyboardShortcut(.upArrow, modifiers: .command)
            .disabled(player?.canChangeVolume != true)
        Button(L10n.volumeDown.text) { player?.changeVolume(steps: -1) }
            .keyboardShortcut(.downArrow, modifiers: .command)
            .disabled(player?.canChangeVolume != true)
    }
}

/// Los atajos de un menú se miran antes que el texto que se está escribiendo: sin esto, la
/// barra espaciadora pausaría la música en vez de escribir un espacio en el buscador, y ⌘←
/// cambiaría de canción en vez de ir al principio. Mientras se edita texto, esas teclas van
/// directas al campo.
@MainActor
final class PlayerKeyGuard {
    private var monitor: Any?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let isHandled = MainActor.assumeIsolated {
                guard let text = NSApp.keyWindow?.firstResponder as? NSText, text.isEditable,
                      Self.isPlayerShortcut(keyCode: event.keyCode, modifiers: event.modifierFlags) else { return false }
                text.keyDown(with: event)
                return true
            }
            return isHandled ? nil : event
        }
    }

    func stop() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
    }

    /// Espacio solo o con ⌥, ⌘ con una flecha, o ⇧⌘ con las del volumen.
    static func isPlayerShortcut(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        let pressed = modifiers.intersection([.command, .option, .control, .shift])
        switch keyCode {
        case 49: return pressed.isEmpty || pressed == .option
        case 123, 124: return pressed == .command
        case 125, 126: return pressed == .command || pressed == [.command, .shift]
        default: return false
        }
    }
}
