import AppKit
import SwiftUI

/// Lo primero del menú «Controles». Solo se rehace al empezar o dejar de sonar, no con cada canción.
struct PlayerMenu: View {
    let player: PlayerBarModel?
    /// Sin ventana principal activa no hay adónde ir.
    let root: RootModel?

    var body: some View {
        let _ = BodyCount.add("PlayerMenu")
        Button((player?.summary.isPlaying == true ? L10n.pause : .play).text) { player?.togglePlayPause() }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(player?.canTogglePlayPause != true)
        Button(L10n.stop.text) { player?.stop() }
            .keyboardShortcut(MenuShortcut.stop, modifiers: .command)
            .disabled(player?.canStop != true)
        Button(L10n.nextTrack.text) { player?.next() }
            .keyboardShortcut(.rightArrow, modifiers: .command)
            .disabled(player?.canGoNext != true)
        Button(L10n.previousTrack.text) { player?.previous() }
            .keyboardShortcut(.leftArrow, modifiers: .command)
            .disabled(player?.canGoPrevious != true)
        Button(L10n.libraryMix.text) { player?.actions.playLibraryMix?() }
            .keyboardShortcut(.space, modifiers: .option)
            .disabled(player?.actions.playLibraryMix == nil)
        Button(L10n.goToCurrentSong.text) { root?.goToCurrentSong() }
            .keyboardShortcut(MenuShortcut.goToCurrentSong, modifiers: .command)
            .disabled(root?.canGoToCurrentSong != true)
    }
}

/// El volumen, aparte de la canción: no cambia con ella.
struct VolumeMenu: View {
    let player: PlayerBarModel?

    var body: some View {
        Button(L10n.volumeUp.text) { player?.changeVolume(steps: 1) }
            .keyboardShortcut(.upArrow, modifiers: .command)
            .disabled(player?.canChangeVolume != true)
        Button(L10n.volumeDown.text) { player?.changeVolume(steps: -1) }
            .keyboardShortcut(.downArrow, modifiers: .command)
            .disabled(player?.canChangeVolume != true)
        ForEach(VolumeExtreme.allCases, id: \.self) { extreme in
            Button(extreme.title.text) { player?.setVolume(extreme.volume) }
                .keyboardShortcut(extreme.key, modifiers: [.command, .shift])
                .disabled(player?.canChangeVolume != true)
        }
    }
}

/// Los atajos de un menú se miran antes que el texto que se está escribiendo: sin esto, la
/// barra espaciadora pausaría la música en vez de escribir un espacio en el buscador, y ⌘←
/// cambiaría de canción en vez de ir al principio. Mientras se edita texto, esas teclas van
/// directas al campo.
///
/// ⌘. es a la vez «Detener» y, en todo el sistema, cancelar: con un diálogo o una hoja encima, o escribiendo, es Escape.
@MainActor
final class PlayerKeyGuard {
    private var monitor: Any?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let isCancelled = MainActor.assumeIsolated {
                let window = NSApp.modalWindow ?? NSApp.keyWindow ?? UIAutomation.keyWindow
                guard let cancel = Self.cancelling(event, in: window), let target = cancel.window else { return false }
                // Como hace el sistema: primero los botones de cancelar y, si no hay, quien tenga el foco.
                if !target.performKeyEquivalent(with: cancel) { target.sendEvent(cancel) }
                return true
            }
            if isCancelled { return nil }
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

    /// El Escape que hace las veces de ⌘. si hay algo que cancelar. Por lo que escribe y no por la tecla, que el punto
    /// cambia de sitio con el teclado.
    static func cancelling(_ event: NSEvent, in window: NSWindow?) -> NSEvent? {
        guard event.charactersIgnoringModifiers == ".", event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
              let target = cancelTarget(from: window) else { return nil }
        return NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: event.timestamp, windowNumber: target.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: event.isARepeat, keyCode: 53
        )
    }

    /// El diálogo o la hoja que se ve encima, o la ventana en la que se está escribiendo.
    private static func cancelTarget(from window: NSWindow?) -> NSWindow? {
        guard var top = window else { return nil }
        while let sheet = top.attachedSheet { top = sheet }
        let isWriting = (top.firstResponder as? NSText)?.isEditable == true
        return top.isSheet || top === NSApp.modalWindow || isWriting ? top : nil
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
