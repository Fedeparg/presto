import Foundation
import Testing
@testable import PrestoUI

/// Quién manda en el panel lateral: el modelo. El sistema avisa de que ha cerrado la columna, pero
/// tarde, y el aviso puede ser de la vez anterior.
@MainActor
@Suite struct PanelTests {
    private final class Pages: PageSource {
        func cachedState(for route: Route) -> PageState? { nil }
        func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
        func prefetch(_ route: Route) {}
        func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
        func play(_ track: TrackRow, in route: Route) {}
    }

    @Test func aLateNoticeDoesNotCloseThePanelJustOpened() {
        let pages = Pages(), root = RootModel(source: pages, initialRoute: .home, isDebugPanelVisible: false)
        root.toggleQueue()
        root.toggleQueue()
        root.toggleQueue()
        root.systemClosedPanel()
        #expect(root.isQueueVisible)
        root.toggleLyrics()
        root.systemClosedPanel()
        #expect(root.isLyricsVisible && !root.isQueueVisible)
    }

    @Test func aPanelThatWasSettledDoesClose() {
        let pages = Pages(), root = RootModel(source: pages, initialRoute: .home, isDebugPanelVisible: false)
        root.toggleQueue()
        root.systemClosedPanel(at: .now + .seconds(2))
        #expect(!root.isQueueVisible)
    }
}
