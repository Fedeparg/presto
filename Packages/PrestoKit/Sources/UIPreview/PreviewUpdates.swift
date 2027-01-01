import AppKit
import PrestoUI

/// A made-up new version, to see its window and its notice without publishing anything.
///
///     PRESTO_UPDATES=available PRESTO_SNAPSHOT=/tmp/update.png swift run UIPreview
///
/// `PRESTO_UPDATES` is `available`, `playing` (the same with something playing), `downloading`, `ready`, `current`, `failed` or `development`.
/// With `PRESTO_UPDATES_NOTICE=1` the picture is of the main window, with the notice in the sidebar.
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

    static let model = UpdateModel(installed: "0.1.0", automatic: nil, phase: phase, isPlaying: { state == "playing" })

    private static var phase: UpdateModel.Phase {
        switch state {
        case "available", "playing": .available(version)
        case "downloading": .preparing(version, progress: 0.4)
        case "ready": .ready(version)
        case "current": .upToDate
        case "failed": .failed("The download is incomplete or damaged. Try again.")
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
        exit(0)
    }
}
