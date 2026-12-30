import Lyrics
import SwiftUI
import Testing
@testable import PrestoUI

/// Una vista de verdad montada en una ventana que no se enseña.
@MainActor
final class Mounted {
    let window: NSWindow

    init(_ view: some View, size: CGSize) {
        // SwiftUI no prepara lo que lee VoiceOver hasta que se pide, y una vista ya montada no se entera.
        NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber, with: "AXEnhancedUserInterface")
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
    }

    /// Deja que se actualice hasta que se cumpla. Devuelve si se ha cumplido.
    func until(_ condition: () -> Bool) async -> Bool {
        let limit = ContinuousClock.now + .seconds(5)
        while true {
            window.contentView?.layoutSubtreeIfNeeded()
            if condition() { return true }
            guard ContinuousClock.now < limit else { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func close() { window.contentView = nil }

    func views<View: NSView>(_ type: View.Type) -> [View] {
        func all(_ view: NSView) -> [View] { ((view as? View).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return window.contentView.map(all) ?? []
    }

    /// Lo mismo que recibe VoiceOver, leído desde dentro.
    func accessible(_ matches: (Accessible) -> Bool) -> [Accessible] {
        var found: [Accessible] = []
        func visit(_ object: NSObject, _ depth: Int) {
            guard depth < 60 else { return }
            let element = Accessible(object: object)
            if matches(element) { found.append(element) }
            for child in element.read("accessibilityChildren") as? [NSObject] ?? [] { visit(child, depth + 1) }
        }
        if let view = window.contentView { visit(view, 0) }
        return found
    }

    struct Accessible {
        let object: NSObject
        var role: String { read("accessibilityRole").map { "\($0)" } ?? "" }
        var label: String { read("accessibilityLabel") as? String ?? "" }
        /// Lo que se dice del valor, si no es el propio valor.
        var value: String { (read("accessibilityValueDescription") as? String).flatMap { $0.isEmpty ? nil : $0 } ?? read("accessibilityValue").map { "\($0)" } ?? "" }
        var isEnabled: Bool { (object.value(forKey: "accessibilityEnabled") as? NSNumber)?.boolValue == true }
        func perform(_ action: String) { _ = object.perform(NSSelectorFromString(action)) }

        fileprivate func read(_ name: String) -> Any? {
            let selector = NSSelectorFromString(name)
            return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
        }
    }
}

@MainActor
@Suite(.serialized) struct MiniPlayerPanelTests {
    private func player() -> PlayerBarModel {
        let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, position: 60, duration: 200))
        player.actions.showLyrics = {}
        player.queue = PlaybackQueue(upcoming: (1...30).map { QueueEntry(id: "e\($0)", title: "Canción \($0)", artist: "Alguien") })
        return player
    }

    @Test func escapeClosesThePanelAndNothingElse() async throws {
        let model = MiniPlayerModel(player: player(), isLyricsShownElsewhere: { false })
        let mounted = Mounted(MiniPlayerView(model: model).defaultAppStorage(.temporary()), size: CGSize(width: 300, height: 700))
        defer { mounted.close() }
        let escape = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: mounted.window.windowNumber, context: nil,
            characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
        ))
        for panel in [MiniPlayerPanel.queue, .lyrics] {
            model.toggle(panel)
            #expect(model.panel == panel)
            #expect(await mounted.until { mounted.window.performKeyEquivalent(with: escape) })
            #expect(await mounted.until { model.panel == nil })
        }
        #expect(mounted.window.performKeyEquivalent(with: escape), "sin nada abierto también se la queda: si no, el sistema pita")
        #expect(model.panel == nil)
    }

    /// Lo que se deja bajo la última fila para que la barra flotante no la tape. En el minirreproductor no hay barra.
    @Test(arguments: [true, false]) func theQueueOnlyLeavesRoomForABarThatExists(isMini: Bool) async throws {
        let player = player()
        let view = isMini ? AnyView(mini(player, showing: .queue)) : AnyView(QueuePanel(player: player, isVisible: true))
        let mounted = Mounted(view, size: CGSize(width: 300, height: 700))
        defer { mounted.close() }
        #expect(await mounted.until { mounted.views(NSTableView.self).first?.numberOfRows == 30 })
        let list = try #require(mounted.views(NSTableView.self).first?.enclosingScrollView)
        #expect(await mounted.until { list.contentInsets.bottom == (isMini ? 0 : PageLayout.playerClearance) }, "\(list.contentInsets.bottom)")
    }

    @Test(arguments: [true, false]) func neitherDoTheLyrics(isMini: Bool) async throws {
        let player = player()
        let root = RootModel(source: EmptySource(), initialRoute: .home, player: player, isDebugPanelVisible: false)
        let view = isMini ? AnyView(mini(player, showing: .lyrics)) : AnyView(LyricsContent(player: player, root: root, style: .mini))
        player.setLyricsPresented(true)
        let lyrics = try LyricsParser.parse(ttml: Data("<tt xmlns=\"http://www.w3.org/ns/ttml\"><body><div><p>una</p></div></body></tt>".utf8))
        #expect(lyrics.timing == .unsynced)
        player.lyrics.show(.ready(lyrics), for: "1")
        let mounted = Mounted(view, size: CGSize(width: 300, height: 700))
        defer { mounted.close() }
        /// La línea y sus márgenes.
        func height() -> CGFloat? { mounted.views(NSScrollView.self).first?.documentView?.frame.height }
        #expect(await mounted.until { (height() ?? 0) > 0 })
        #expect(isMini ? height()! < 100 : height()! > PageLayout.playerClearance + 24, "\(height()!)")
    }

    private func mini(_ player: PlayerBarModel, showing panel: MiniPlayerPanel) -> some View {
        let model = MiniPlayerModel(player: player, isLyricsShownElsewhere: { false })
        model.toggle(panel)
        return MiniPlayerView(model: model).defaultAppStorage(.temporary())
    }
}

/// Las tres posiciones que hay se tienen que oír y ajustar igual.
@MainActor
@Suite(.serialized) struct PlaybackPositionAccessibilityTests {
    enum Place: CaseIterable { case bar, mini, fullScreen }

    @Test(arguments: Place.allCases) func isSpokenAndAdjustedTheSameEverywhere(place: Place) async throws {
        let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, position: 60, duration: 200))
        player.actions.seek = { _ in }
        let root = RootModel(source: EmptySource(), initialRoute: .home, player: player, isDebugPanelVisible: false)
        let defaults = UserDefaults.temporary()
        defaults.set(true, forKey: MiniPlayerSettings.hidesArtworkKey)
        let view = switch place {
        case .bar: AnyView(PlayerBarView(player: player, root: root))
        case .mini: AnyView(MiniPlayerView(model: MiniPlayerModel(player: player, isLyricsShownElsewhere: { false })))
        case .fullScreen: AnyView(LyricsFullScreen(player: player, root: root))
        }
        let mounted = Mounted(view.environment(root).defaultAppStorage(defaults), size: CGSize(width: 1000, height: 700))
        defer { mounted.close() }
        func slider() -> Mounted.Accessible? { mounted.accessible { $0.label == L10n.playbackPosition.text }.first }
        #expect(await mounted.until { slider() != nil })
        #expect(slider()?.value == L10n.positionOf.text("1:00", "3:20"))
        try #require(slider()).perform("accessibilityPerformIncrement")
        #expect(player.nowPlaying?.position == 65, "de cinco en cinco segundos")
        try #require(slider()).perform("accessibilityPerformDecrement")
        #expect(player.nowPlaying?.position == 60)
    }
}

private final class EmptySource: PageSource {
    func cachedState(for route: Route) -> PageState? { nil }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
}
