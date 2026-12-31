import AppKit

/// El menú del icono en el Dock: lo que suena y moverse por la cola. SwiftUI no tiene con qué
/// ponerlo, así que lo devuelve el delegado de la app. El sistema añade debajo lo suyo.
///
/// Se monta cada vez que se abre, con lo que haya entonces: no observa ni guarda nada.
@MainActor
public enum DockMenu {
    /// Un título más largo ensancharía el menú de lado a lado.
    static let maximumTitleLength = 60

    public static func make(for player: PlayerBarModel) -> NSMenu {
        let menu = NSMenu()
        // Lo que se puede y lo que no lo dice el reproductor, no el sistema.
        menu.autoenablesItems = false
        if let now = player.nowPlaying {
            for line in [L10n.nowPlaying.text, now.title, now.artist] where !line.isEmpty {
                let item = NSMenuItem(title: shortened(line), action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        let playing = player.nowPlaying?.isPlaying == true
        menu.addItem(DockMenuItem((playing ? L10n.pause : .play).text, isEnabled: player.canTogglePlayPause) { player.togglePlayPause() })
        menu.addItem(DockMenuItem(L10n.next.text, isEnabled: player.canGoNext) { player.next() })
        menu.addItem(DockMenuItem(L10n.previous.text, isEnabled: player.canGoPrevious) { player.previous() })
        return menu
    }

    static func shortened(_ title: String) -> String {
        title.count <= maximumTitleLength ? title : title.prefix(maximumTitleLength - 1) + "…"
    }
}

/// Una orden con su acción. Es su propio destino: así vive lo mismo que el menú.
private final class DockMenuItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(_ title: String, isEnabled: Bool, run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(choose), keyEquivalent: "")
        target = self
        self.isEnabled = isEnabled
    }

    required init(coder: NSCoder) { fatalError("No se crea desde un archivo") }

    @objc @MainActor private func choose() { run() }
}
