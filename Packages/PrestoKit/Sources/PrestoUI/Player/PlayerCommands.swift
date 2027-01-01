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
/// ⌘. es a la vez «Detener» y, en todo el sistema, cancelar: con un diálogo, una hoja o una ventana emergente encima, o
/// escribiendo, es Escape.
///
/// Es de la app y no de una ventana: los menús siguen ahí con la principal cerrada.
@MainActor
public final class PlayerKeyGuard {
    public static let shared = PlayerKeyGuard()

    private var monitor: Any?
    private var popoverWatch: (any NSObjectProtocol)?
    /// Las ventanas emergentes que han salido: desde su ventana no se puede llegar a ellas.
    private let popovers = NSHashTable<NSPopover>.weakObjects()

    var isWatching: Bool { monitor != nil }

    /// Desde que se abre la app. Se puede llamar más de una vez.
    public func start() {
        guard monitor == nil else { return }
        popoverWatch = NotificationCenter.default.addObserver(forName: NSPopover.willShowNotification, object: nil, queue: nil) { [weak self] notice in
            // Sale en el hilo principal, que es donde se abren.
            nonisolated(unsafe) let popover = notice.object as? NSPopover
            MainActor.assumeIsolated { self?.popovers.add(popover) }
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isCancelled = MainActor.assumeIsolated {
                self?.cancel(event, in: NSApp.modalWindow ?? NSApp.keyWindow ?? UIAutomation.keyWindow) == true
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
        popoverWatch.map(NotificationCenter.default.removeObserver)
        popoverWatch = nil
    }

    /// Si es ⌘. y hay algo que cancelar, lo cancela. Si no, devuelve `false` y la tecla sigue su camino.
    func cancel(_ event: NSEvent, in window: NSWindow?) -> Bool {
        if Self.isCommandPeriod(event), let popover = popover(over: window) {
            popover.performClose(nil)
            return true
        }
        guard let cancel = Self.cancelling(event, in: window), let target = cancel.window else { return false }
        // Como hace el sistema: primero los botones de cancelar y, si no hay, quien tenga el foco.
        if !target.performKeyEquivalent(with: cancel) { target.sendEvent(cancel) }
        return true
    }

    /// La ventana emergente que se ve encima de lo que está activo, lo sea ella o la de debajo.
    private func popover(over window: NSWindow?) -> NSPopover? {
        guard let top = window.map(Self.top) else { return nil }
        return popovers.allObjects.first { popover in
            guard popover.isShown, let shown = popover.contentViewController?.view.window else { return false }
            return shown === top || shown.parent === top
        }
    }

    /// El Escape que hace las veces de ⌘. si hay algo que cancelar. Por lo que escribe y no por la tecla, que el punto
    /// cambia de sitio con el teclado.
    static func cancelling(_ event: NSEvent, in window: NSWindow?) -> NSEvent? {
        guard isCommandPeriod(event), let target = cancelTarget(from: window) else { return nil }
        return NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: event.timestamp, windowNumber: target.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: event.isARepeat, keyCode: 53
        )
    }

    /// Con Mayúsculas también: es como se escribe el punto en un teclado francés, y el menú lo da por bueno.
    private static func isCommandPeriod(_ event: NSEvent) -> Bool {
        event.charactersIgnoringModifiers == "." && event.modifierFlags.intersection([.command, .option, .control]) == .command
    }

    /// La última hoja de las que tenga encima, o ella misma.
    private static func top(_ window: NSWindow) -> NSWindow {
        var top = window
        while let sheet = top.attachedSheet { top = sheet }
        return top
    }

    /// El diálogo o la hoja que se ve encima, o la ventana en la que se está escribiendo.
    private static func cancelTarget(from window: NSWindow?) -> NSWindow? {
        guard let top = window.map(top) else { return nil }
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
