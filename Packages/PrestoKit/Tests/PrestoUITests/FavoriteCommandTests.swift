import Observation
import Synchronization
import Testing
@testable import PrestoUI

@MainActor
private final class Source: PageSource {
    let songs = ["1", "2", "3"].map { TrackRow(id: $0, title: "Canción \($0)", artist: "Ana") }
    let marks = FavoriteMarks()
    var canEditLibrary = true
    private(set) var orders: [(command: LibraryCommand, target: LibraryTarget)] = []

    var favorites: FavoriteMarks? { marks }
    func cachedState(for route: Route) -> PageState? { PageState(content: .tracks(title: "Canciones", songs)) }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
    func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) {
        orders.append((command, target))
        if case .setFavorite(let isFavorite) = command, case .track(let track, _) = target { marks.set(track: track.id, isFavorite) }
    }
}

/// Lo que se busca siempre encuentra las mismas dos canciones de la biblioteca.
@MainActor
private final class Search: SearchSource {
    func searchLibrary(_ text: String, limitPerKind: Int) -> LibrarySearchContent {
        LibrarySearchContent(songs: ["8", "9"].map { TrackRow(id: $0, title: $0, artist: "Ana") }, songsRoute: .shelf(id: "library-search", title: text))
    }
    func suggestions(for text: String) async throws -> [SearchSuggestion] { [] }
    func results(for text: String) -> Route? { .shelf(id: "search", title: text) }
}

@MainActor
@Suite("Marcar la canción seleccionada desde el menú")
struct FavoriteCommandTests {
    private let source = Source()

    private func root(_ route: Route = .librarySongs) -> RootModel {
        RootModel(source: source, initialRoute: route, search: Search(), isDebugPanelVisible: false)
    }

    @Test func marcaYDesmarcaLaSeleccionada() throws {
        let root = root()
        #expect(root.favoriteCommand == nil, "sin selección no hay nada que marcar")
        root.page(for: root.navigation.current).selectedTrack = 1
        let mark = try #require(root.favoriteCommand)
        #expect(!mark.isFavorite && mark.title == L10n.isFavorite.text)
        mark.toggle()
        #expect(source.marks.isFavorite(track: "2") && !source.marks.isFavorite(track: "1"))
        #expect(source.orders.last?.target == .track(source.songs[1], route: .librarySongs))
        let unmark = try #require(root.favoriteCommand)
        #expect(unmark.isFavorite && unmark.title == L10n.removeFromFavorites.text)
        unmark.toggle()
        #expect(!source.marks.isFavorite(track: "2"))
    }

    @Test func sinEdiciónNoSeOfrece() {
        let root = root()
        root.page(for: root.navigation.current).selectedTrack = 0
        source.canEditLibrary = false
        #expect(root.favoriteCommand == nil)
    }

    @Test func enElBuscadorEsLaDeLosResultados() throws {
        let root = root(.search)
        let scope = root.search.scope
        defer { root.search.setScope(scope) }
        root.search.setScope(.library)
        root.search.setText("ana")
        root.search.submit()
        root.search.move(1)
        root.search.move(1)
        try #require(root.favoriteCommand).toggle()
        #expect(source.marks.isFavorite(track: "9"))
    }

    /// El menú se entera sin que nadie lo rehaga: de la selección, de la marca y de cambiar de página.
    @Test func elMenúSeEnteraDeLosCambios() {
        let root = root()
        func isNoticed(_ change: () -> Void) -> Bool {
            let changes = Mutex(0)
            withObservationTracking { _ = root.favoriteCommand } onChange: { changes.withLock { $0 += 1 } }
            change()
            return changes.withLock { $0 } > 0
        }
        #expect(isNoticed { root.page(for: root.navigation.current).selectedTrack = 0 })
        #expect(isNoticed { source.marks.set(track: "1", true) })
        #expect(isNoticed { root.open(.libraryAlbums) })
    }
}
