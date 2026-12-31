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

    private func mount(_ view: some View, _ root: RootModel, width: CGFloat = 900, height: CGFloat) async -> Mounted {
        let mounted = Mounted(view.environment(\.pageLayout, PageLayout(width: width)).environment(root), size: CGSize(width: width, height: height))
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

    private struct ArtistCase: CustomTestStringConvertible {
        let width: CGFloat, height: CGFloat, hasRelease: Bool
        var testDescription: String { "\(Int(width))×\(Int(height))\(hasRelease ? ", con lanzamiento" : "")" }
    }

    /// Por debajo de 740 puntos el lanzamiento va encima de las canciones.
    @Test(arguments: [
        ArtistCase(width: 900, height: 420, hasRelease: false), ArtistCase(width: 900, height: 420, hasRelease: true),
        ArtistCase(width: 560, height: 480, hasRelease: false), ArtistCase(width: 560, height: 480, hasRelease: true), ArtistCase(width: 560, height: 380, hasRelease: true),
    ])
    private func enLaPáginaDeUnArtistaBajaYSube(_ size: ArtistCase) async throws {
        let release = ArtistHighlights.Release(heading: "Último lanzamiento", card: MediaCard(id: "r", title: "Disco", route: .album(id: "1", library: false)), date: "2026", detail: "10 canciones")
        let header = ArtistHeader(name: "Ana", highlights: ArtistHighlights(release: size.hasRelease ? release : nil, title: "Populares", songs: Array(songs.prefix(9)), details: []))
        let shelves = (0..<12).map { shelf in
            Shelf(id: "\(shelf)", title: "Fila \(shelf)", items: (0..<4).map { MediaCard(id: "\(shelf)-\($0)", title: "Disco", route: .album(id: "\($0)", library: false)) })
        }
        let now = NowPlaying(id: "entry", trackIDs: ["1"], title: "Faro", artist: "Ana", isPlaying: true, duration: 200)
        let root = RootModel(source: ArtistSource(content: .artist(header, shelves)), initialRoute: artist, player: PlayerBarModel(nowPlaying: now), isDebugPanelVisible: false, defaults: .temporary())
        let page = root.page(for: root.navigation.current)
        let mounted = await mount(ArtistPage(header: header, shelves: shelves, page: page), root, width: size.width, height: size.height)
        defer { mounted.close() }
        let scroll = try scroll(mounted)
        // Bajada del todo: las canciones quedan por encima.
        let bottom = try #require(scroll.documentView).frame.height - scroll.contentView.bounds.height
        scroll.contentView.scroll(to: CGPoint(x: 0, y: bottom))
        scroll.reflectScrolledClipView(scroll.contentView)
        await mounted.settle()
        let before = offset(scroll)
        #expect(before > 500)
        root.goToCurrentSong()
        #expect(root.navigation.current.route == artist && page.selectedTrack == 1)
        #expect(root.revealRequest != nil)
        // La fila de las canciones es la única de ese alto: tres filas y su título.
        let songsHeight = ArtistHighlightsLayout(width: size.width).height
        func shown() -> ClosedRange<CGFloat>? {
            let row = mounted.views(NSScrollView.self).first { $0 !== scroll && abs($0.frame.height - songsHeight) < 1 }
            return row.map { $0.convert($0.bounds, to: scroll.contentView) }.map { $0.minY - scroll.contentView.bounds.minY...$0.maxY - scroll.contentView.bounds.minY }
        }
        // Enteras, sin que las tape la barra del reproductor.
        let limit = size.height - scroll.contentInsets.bottom
        #expect(await mounted.until { shown().map { $0.lowerBound > -1 && $0.upperBound < limit + 1 } == true }, "\(before) → \(offset(scroll)), canciones en \(shown().map { "\($0)" } ?? "ningún sitio") de \(limit)")
        #expect(root.revealRequest == nil, "atendida: no salta después, al subir a mano")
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
