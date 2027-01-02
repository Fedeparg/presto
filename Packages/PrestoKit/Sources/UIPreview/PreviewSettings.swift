import AppKit
import PrestoUI

/// Los Ajustes con la cuenta y la biblioteca de mentira. Cerrar la sesión solo quita a «Laura Ejemplo».
@MainActor
final class PreviewSettings {
    static let shared = PreviewSettings()

    let session = AccountSession()
    /// Con la función puesta, para ver la sección. Aquí no hay motor: solo se guarda la preferencia.
    /// `PRESTO_CROSSFADE_MISSING=1` la enseña como en un sistema que no la tiene.
    let crossfade = CrossfadeSetting(isAvailable: ProcessInfo.processInfo.environment["PRESTO_CROSSFADE_MISSING"] != "1")
    let model: SettingsModel
    /// Con una ciudad puesta. Nada de aquí mira dónde está el Mac ni escribe en las preferencias.
    /// `PRESTO_CONCERTS=ubicacion|negada|sin-preguntar|buscando|vacia`: en qué está la ubicación. Sin ciudad escrita,
    /// `sitio|sitio-largo|sin-nombre|buscando-nombre`.
    let concerts = PreviewConcerts.location(ProcessInfo.processInfo.environment["PRESTO_CONCERTS"])

    private init() {
        model = SettingsModel(source: PreviewSource.shared, crossfade: crossfade, libraryEditing: PreviewSource.shared.library.editing, concerts: concerts, automaticUpdates: PreviewUpdates.automatic, session: session)
        session.onChange = { PreviewSource.shared.changeAccount($0 ? nil : PreviewData.account) }
    }

    /// La orden «Ajustes…» que el sistema pone en el menú de la app, con su ⌘,.
    static var menuItem: NSMenuItem? {
        guard let menu = NSApp.mainMenu?.items.first?.submenu else { return nil }
        menu.delegate?.menuNeedsUpdate?(menu)
        return menu.items.first { $0.keyEquivalent == "," && $0.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control]) == .command }
    }

    static var window: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) && $0.identifier?.rawValue.contains("Settings") == true }
    }

    static func open() {
        guard let item = menuItem, let menu = item.menu else { return }
        menu.performActionForItem(at: menu.index(of: item))
    }
}

/// Captura de la ventana de Ajustes.
///
///     PRESTO_SNAPSHOT=/tmp/ajustes.png PRESTO_SETTINGS=1 swift run UIPreview
///
/// - `PRESTO_SETTINGS_BOTTOM=1`: desplazada hasta el final.
/// - `PRESTO_SETTINGS_CONFIRM=1`: la pregunta de cerrar la sesión, sola.
/// - `PRESTO_CROSSFADE_MISSING=1`: sin la sección «Reproducción».
/// - `PRESTO_CONCERTS`: en qué está la ubicación (`PreviewSettings.concerts`).
/// - `PRESTO_LIBRARY_READONLY=1`: con la edición fijada por una variable.
/// - `PRESTO_APPEARANCE`, como siempre, y el argumento `-textSizePercent 200`.
@MainActor
enum SettingsSnapshot {
    private static let environment = ProcessInfo.processInfo.environment
    static let isRequested = environment["PRESTO_SETTINGS"] == "1"

    static func run(_ request: SnapshotRequest) async -> Never {
        if let isDark = request.isDark { NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua) }
        for _ in 0..<200 where PreviewSettings.menuItem == nil { try? await Task.sleep(for: .milliseconds(25)) }
        PreviewSettings.open()
        for _ in 0..<200 where PreviewSettings.window == nil { try? await Task.sleep(for: .milliseconds(25)) }
        try? await Task.sleep(for: .milliseconds(900))
        guard let window = PreviewSettings.window else {
            print("la ventana de Ajustes no se ha abierto: \(NSApp.windows.map { "\($0.identifier?.rawValue ?? "-") \($0.isVisible)" })")
            exit(1)
        }
        if environment["PRESTO_SETTINGS_BOTTOM"] == "1" {
            scrollToEnd(window)
            try? await Task.sleep(for: .milliseconds(500))
        }
        var shown = window
        if environment["PRESTO_SETTINGS_CONFIRM"] == "1" {
            UIAutomation.askToSignOut(in: PreviewSettings.shared.model)
            try? await Task.sleep(for: .milliseconds(1500))
            shown = window.attachedSheet ?? window
        }
        do { try WindowSnapshot.png(of: shown).write(to: request.file) } catch { exit(1) }
        print("\(request.file.lastPathComponent): \(Int(window.frame.width))×\(Int(window.frame.height))")
        exit(0)
    }

    static func scrollToEnd(_ window: NSWindow) {
        for scroll in window.contentView?.descendants(of: NSScrollView.self) ?? [] {
            guard let content = scroll.documentView else { continue }
            scroll.contentView.scroll(to: CGPoint(x: 0, y: content.frame.height - scroll.contentView.bounds.height + scroll.contentInsets.bottom))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }
}
