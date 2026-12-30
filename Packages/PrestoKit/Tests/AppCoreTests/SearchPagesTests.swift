import Foundation
import MusicAPI
import PrestoUI
import Store
import Testing
@testable import AppCore

/// Lo que AppCore pone detrás del buscador.
@MainActor
@Suite struct SearchPagesTests {
    private func source(found: LibrarySearchContent, seen: @escaping (String, Int) -> Void = { _, _ in }) -> LiveSearchSource {
        let store = LocalStore.inMemory()
        return LiveSearchSource(access: makeAccess(StubServer { _, _ in .offline }, store: store)) { term, limit in
            seen(term, limit)
            return found
        }
    }

    @Test func theLibraryResultsCarryTheRouteOfTheFoundSongs() {
        var asked: [String] = []
        let row = TrackRow(id: "i.1", title: "La Perla", artist: "A")
        let search = source(found: LibrarySearchContent(songs: [row])) { term, limit in asked.append("\(term) \(limit)") }
        let found = search.searchLibrary("  la   perla ", limitPerKind: 7)
        #expect(asked == ["la perla 7"])
        #expect(found.songsRoute == .shelf(id: "library-search:la perla", title: "la perla"))
        #expect(search.searchLibrary("  ", limitPerKind: 7).isEmpty && asked.count == 1)
    }

    @Test func withoutSongsThereIsNoRoute() {
        let found = source(found: LibrarySearchContent(albums: [MediaCard(id: "a", title: "A")])).searchLibrary("a", limitPerKind: 5)
        #expect(found.songsRoute == nil && !found.isEmpty)
        #expect(found.albumsRoute == .shelf(id: "library-search-albums:a", title: "a"))
        #expect(found.artistsRoute == nil && found.playlistsRoute == nil)
    }

    @Test func theQueueOfACatalogResultIsTheRowOfSongs() {
        func card(_ id: String) -> MediaCard { MediaCard(id: id, title: id, playable: .track(TrackRow(id: id, title: id, artist: "A"))) }
        let content = PageContent.shelves(title: "la", [
            Shelf(id: "topResults", title: "Top", items: [card("2")]),
            Shelf(id: "songs", title: "Songs", items: [card("1"), card("2"), card("3")]),
        ])
        let queue = PlayableMapper.queue(startingAt: TrackRow(id: "2", title: "2", artist: "A"), in: content)
        #expect(queue.tracks.map(\.id) == ["1", "2", "3"] && queue.start == 1)
        #expect(PlayableMapper.rows(in: content).title == "la")
    }
}
