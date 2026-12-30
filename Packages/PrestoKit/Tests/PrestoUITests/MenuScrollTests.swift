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

    @Test func enLosResultadosDeBuscarSinSalirDeEllos() async throws {
        let root = root(.search, playing: "5")
        let scope = root.search.scope
        defer { root.search.setScope(scope) }
        root.search.setScope(.library)
        root.search.setText("ana")
        root.search.submit()
        let results = try #require(root.search.resultsPage)
        let mounted = await mount(SearchResultsView(search: root.search, page: results), root, height: 120)
        defer { mounted.close() }
        let scroll = try scroll(mounted)
        #expect(offset(scroll) < 1)
        #expect(root.goToCurrentSong() == nil, "no hay álbum que esperar")
        #expect(root.navigation.current.route == .search && root.selectedTrack?.track.id == "5")
        #expect(await mounted.until { offset(scroll) > 50 })
    }

    @Test func enLaPáginaDeUnArtistaBajaYSube() async throws {
        let root = root(artist, playing: "1")
        let header = ArtistHeader(name: "Ana", highlights: ArtistHighlights(title: "Populares", songs: Array(songs.prefix(9)), details: []))
        let shelves = (0..<12).map { shelf in
            Shelf(id: "\(shelf)", title: "Fila \(shelf)", items: (0..<4).map { MediaCard(id: "\(shelf)-\($0)", title: "Disco", route: .album(id: "\($0)", library: false)) })
        }
        let source = ArtistSource(content: .artist(header, shelves))
        let rootOfArtist = RootModel(source: source, initialRoute: artist, player: root.player, isDebugPanelVisible: false, defaults: .temporary())
        let page = rootOfArtist.page(for: rootOfArtist.navigation.current)
        let mounted = await mount(ArtistPage(header: header, shelves: shelves, page: page), rootOfArtist, height: 420)
        defer { mounted.close() }
        let scroll = try scroll(mounted)
        // Bajada del todo: las canciones quedan por encima.
        let bottom = try #require(scroll.documentView).frame.height - scroll.contentView.bounds.height
        scroll.contentView.scroll(to: CGPoint(x: 0, y: bottom))
        scroll.reflectScrolledClipView(scroll.contentView)
        await mounted.settle()
        let before = offset(scroll)
        #expect(before > 500)
        rootOfArtist.goToCurrentSong()
        #expect(rootOfArtist.navigation.current.route == artist && page.selectedTrack == 1)
        #expect(await mounted.until { offset(scroll) < 300 }, "\(before) → \(offset(scroll))")
    }
}

@MainActor
private final class ArtistSource: PageSource {
    let content: PageContent
    init(content: PageContent) { self.content = content }
    func cachedState(for route: Route) -> PageState? { PageState(content: content) }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
}
