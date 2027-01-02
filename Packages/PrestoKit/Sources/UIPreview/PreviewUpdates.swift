import AppKit
import PrestoUI

/// A made-up new version, to see its window and its notice without publishing anything.
///
///     PRESTO_UPDATES=available PRESTO_SNAPSHOT=/tmp/update.png swift run UIPreview
///
/// `PRESTO_UPDATES` is `available`, `playing` (the same with something playing), `downloading`, `ready`, `current`, `failed` or `development`.
/// - With `PRESTO_UPDATES_NOTICE=1` the picture is of the main window, with the notice in the sidebar.
/// - `PRESTO_UPDATES_ERROR`: the reason that `failed` gives, to see a long one.
/// - With `PRESTO_UPDATES_READ=1` it also prints what VoiceOver receives, in order, and what the keyboard does. Without the keyboard going to this app.
/// - The arguments `-AppleLanguages '(es)'` and `-textSizePercent 200`, as always.
@MainActor
enum PreviewUpdates {
    private static let environment = ProcessInfo.processInfo.environment
    private static let state = environment["PRESTO_UPDATES"]
    static let isRequested = state != nil && environment["PRESTO_UPDATES_NOTICE"] != "1"

    private static let version = UpdateModel.Version(
        number: "0.2.0",
        notes: """
        ### Added

        - Presto **updates itself**: it tells you when there is a new version and installs it when you say so.
        - A longer line, made up like the rest, to see how a sentence that does not fit in the width of the window goes on below.

        ### Fixed

        - Something that did not work now does.
        """,
        bytes: 8_100_000
    )

    static let model: UpdateModel = {
        let model = UpdateModel(installed: "0.1.0", automatic: nil, phase: phase, isPlaying: { state == "playing" })
        model.actions.check = { print("-> check") }
        model.actions.install = { print("-> install, \($0)") }
        model.actions.cancel = { print("-> cancel") }
        model.actions.skip = { print("-> skip") }
        return model
    }()
    /// The section in Settings, only when the updater is what is being looked at.
    static let automatic = state == nil ? nil : SwitchSetting(key: "preview.updates")

    private static var phase: UpdateModel.Phase {
        switch state {
        case "available", "playing": .available(version)
        case "downloading": .preparing(version, progress: 0.4)
        case "ready": .ready(version)
        case "current": .upToDate
        case "failed": .failed(environment["PRESTO_UPDATES_ERROR"] ?? "The download is incomplete or damaged. Try again.")
        case "development": .unavailable(isDevelopment: true)
        default: .idle
        }
    }

    static func runSnapshot(_ request: SnapshotRequest) async -> Never {
        if let isDark = request.isDark { NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua) }
        try? await Task.sleep(for: .milliseconds(900))
        // Through the real command: that it is in the app menu is part of what is being looked at.
        guard let menu = NSApp.mainMenu?.items.first?.submenu else { exit(1) }
        menu.delegate?.menuNeedsUpdate?(menu)
        print(menu.items.map(\.title))
        guard let index = menu.items.firstIndex(where: { ["Check for Updates…", "Buscar actualizaciones…"].contains($0.title) }) else { exit(1) }
        menu.performActionForItem(at: index)
        var window: NSWindow? { NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.hasPrefix("updates") == true } }
        for _ in 0..<200 where window == nil { try? await Task.sleep(for: .milliseconds(25)) }
        try? await Task.sleep(for: .milliseconds(600))
        guard let window, let image = try? WindowSnapshot.png(of: window), (try? image.write(to: request.file)) != nil else { exit(1) }
        print("\(request.file.lastPathComponent): \(Int(window.frame.width))×\(Int(window.frame.height))")
        if environment["PRESTO_UPDATES_READ"] == "1" { await read(window) }
        exit(0)
    }

    private static func read(_ window: NSWindow) async {
        AccessibleElement.enable()
        _ = AccessibleElement.find(in: window) { _ in true }
        try? await Task.sleep(for: .milliseconds(500))
        print("VoiceOver, «\(window.title)»:")
        for element in AccessibleElement.find(in: window, { !$0.label.isEmpty || !$0.title.isEmpty || !$0.value.isEmpty }) {
            print("  \(element.role): \(element.label.isEmpty ? element.title : element.label)\(element.value.isEmpty ? "" : " = \(element.value)")")
        }
        func send(_ characters: String, _ code: UInt16) {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            ) else { return }
            if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
        }
        func focused() -> String {
            AccessibleElement.find(in: window) { $0.object.responds(to: NSSelectorFromString("isAccessibilityFocused")) && ($0.object.value(forKey: "accessibilityFocused") as? NSNumber)?.boolValue == true }
                .last.map { $0.label.isEmpty ? $0.role : $0.label } ?? "-"
        }
        // What Tab does. The key itself is only attended in the window that has the keyboard, and this one never does.
        var path = [focused()]
        for _ in 0..<4 {
            window.selectNextKeyView(nil)
            try? await Task.sleep(for: .milliseconds(200))
            path.append(focused())
        }
        print("Tab (all controls: \(NSApp.isFullKeyboardAccessEnabled)): \(path)")
        print("Return:")
        send("\r", 36)
        try? await Task.sleep(for: .milliseconds(400))
        print("  the window is \(window.isVisible ? "still open" : "closed")")
        guard window.isVisible else { return }
        send("\u{1B}", 53)
        try? await Task.sleep(for: .milliseconds(600))
        print("Escape: the window is \(window.isVisible ? "still open" : "closed")")
    }
}
