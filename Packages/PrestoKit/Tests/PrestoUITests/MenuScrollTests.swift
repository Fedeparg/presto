import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

private let songs = (0..<60).map { TrackRow(id: "\($0)", title: "Canción \($0)", artist: "Ana") }
private let artist = Route.artist(id: "5", library: false)

@MainActor
private final class Source: PageSource, SearchSource {
    func cachedState(for route: Route) -> PageState? { PageState(content: .tracks(title: "Canciones", songs)) }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
    func searchLibrary(_ text: String, limitPerKind: Int) -> LibrarySearchContent {
        LibrarySearchContent(songs: songs, songsRoute: .shelf(id: "library-search", title: text))
    }
    func suggestions(for text: String) async throws -> [SearchSuggestion] { [] }
    func results(for text: String) -> Route? { nil }
}

/// ⌘L lleva la canción a la vista en cada clase de lista, mirado en la vista del sistema.
@MainActor
@Suite("«Ir a la canción actual» desplaza la página", .serialized)
struct MenuScrollTests {
    private let source = Source()

    private func root(_ route: Route, playing id: String) -> RootModel {
        let now = NowPlaying(id: "entry", trackIDs: [id], title: "Faro", artist: "Ana", isPlaying: true, duration: 200)
        return RootModel(source: source, initialRoute: route, player: PlayerBarModel(nowPlaying: now), search: source, isDebugPanelVisible: false, defaults: .temporary())
    }

    private func mount(_ view: some View, _ root: RootModel, height: CGFloat) async -> Mounted {
        let mounted = Mounted(view.environment(\.pageLayout, PageLayout(width: 900)).environment(root), size: CGSize(width: 900, height: height))
        await mounted.settle()
        return mounted
    }

    /// La vista de desplazamiento de la página: la más alta. Las filas horizontales no lo son.
    private func scroll(_ mounted: Mounted) throws -> NSScrollView {
        try #require(mounted.views(NSScrollView.self).max { $0.frame.height < $1.frame.height })
    }

    private func offset(_ scroll: NSScrollView) -> CGFloat { scroll.contentView.bounds.minY + scroll.contentInsets.top }

    @Test func enUnaLista() async throws {
        let root = root(.librarySongs, playing: "50")
        let page = root.page(for: root.navigation.current)
        let mounted = await mount(TracksPage(title: "Canciones", tracks: songs, page: page), root, height: 300)
        defer { mounted.close() }
        let scroll = try scroll(mounted)
        #expect(offset(scroll) < 1)
        root.goToCurrentSong()
        #expect(page.selectedTrack == 50)
        #expect(await mounted.until { offset(scroll) > 500 })
    }
}
