import Engine
import Foundation
import LibrarySync
import LibraryTestSupport
import PreferencesTestSupport
@testable import Store
import Testing
@testable import AppCore
@testable import PrestoUI

/// Lo que se ordena en la interfaz tiene que quedar como lo ordenaría la biblioteca: la página de Canciones
/// llega de una y se cambia de orden en la otra.
@Suite struct ListOrderTests {
    @Test func laInterfazOrdenaComoLaBiblioteca() async throws {
        let store = LocalStore.inMemory()
        try await LibrarySynchronizer(library: store.library, transport: LibraryTestSupport.FakeAppleMusic(.small(songs: 250, albums: 30, artists: 12))).sync()
        let rows = try store.library.songs(by: .title).map { LibraryMapper.track($0, showsArtwork: true, showsNumber: false) }
        #expect(rows.allSatisfy { $0.place != nil && $0.number == nil }, "el número se sabe, aunque ahí no se enseñe")
        var index = ListIndex(.tracks(title: "Canciones", rows), natural: ListSort(.title))
        for (field, order) in [(ListSort.Field.artist, LibrarySongOrder.artist), (.album, .album)] {
            for isReversed in [false, true] {
                let saved = try store.library.songs(by: order, reversed: isReversed)
                let shown = index.list(ListRequest(sort: ListSort(field, reversed: isReversed))).tracks
                #expect(shown.map(\.artist) == saved.map(\.artist) || field == .album)
                #expect(shown.map(\.album) == saved.map(\.album), "\(field) \(isReversed)")
                #expect(shown.map(\.place) == saved.map { AlbumPlace(disc: $0.discNumber, track: $0.trackNumber) }, "\(field) \(isReversed)")
            }
        }
        // Los títulos, con las mismas claves.
        #expect(rows.map(\.title).sorted { ListText.sortKey($0) < ListText.sortKey($1) } == rows.map(\.title))
    }

    /// Con el orden recordado de otro día, lo primero que se ve ya es lo definitivo: ni las cien primeras por el
    /// título, que es lo que la biblioteca da antes, ni el esqueleto. Its first hundred are there at once, and do not move when the rest arrives.
    @MainActor @Test func conUnOrdenRecordadoNoSeVenLasCienPrimeras() async throws {
        let store = LocalStore.inMemory(), music = LibraryTestSupport.FakeAppleMusic(.small(songs: 450, albums: 30, artists: 12))
        try await LibrarySynchronizer(library: store.library, transport: music).sync()
        let source = LivePageSource(access: makeAccess(StubServer { _, _ in .offline }, store: store), cache: store.responses, library: LibraryService(store: store.library, transport: music))
        let name = ScratchPreferences.name(), defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        ListSortMemory(defaults: defaults).remember(ListSort(.title, reversed: true), for: ListAbilities(.librarySongs))

        let root = RootModel(source: source, initialRoute: .librarySongs, isDebugPanelVisible: false, defaults: defaults), page = root.page(for: root.navigation.current)
        page.say = { _ in }
        let saved = try store.library.songs(by: .title, reversed: true).map(\.id)
        #expect(page.state.content?.tracks.count == 100 && page.shown?.tracks.map(\.id) == Array(saved.prefix(100)) && page.arrangement?.isWhole == false)
        page.activate(paint: nil)
        #expect(await eventually { @MainActor in page.arrangement?.isWhole == true })
        #expect(page.shown?.tracks.map(\.id) == saved && saved.count == 450)

        root.select(section: .home)
        root.select(section: .librarySongs)
        #expect(root.page(for: root.navigation.current).shown?.tracks.count == 450, "desde el primer fotograma")
    }

    /// Worked out at the start, and the next time only read: also in the orders the library has no index for.
    @MainActor @Test(arguments: [ListSort(.genre), ListSort(.album, reversed: true), ListSort(.time)]) func theOrderIsKept(_ sort: ListSort) async throws {
        let store = LocalStore.inMemory(), music = LibraryTestSupport.FakeAppleMusic(.small(songs: 450, albums: 30, artists: 12))
        try await LibrarySynchronizer(library: store.library, transport: music).sync()
        let source = LivePageSource(access: makeAccess(StubServer { _, _ in .offline }, store: store), cache: store.responses, library: LibraryService(store: store.library, transport: music))
        let name = ScratchPreferences.name(), defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        ListSortMemory(defaults: defaults).remember(sort, for: ListAbilities(.librarySongs))
        #expect(source.firstRows(of: .librarySongs, by: sort) == nil)
        source.defaults = defaults
        await source.refreshSongOrder()
        #expect(await eventually { @MainActor in source.firstRows(of: .librarySongs, by: sort) != nil })

        let content = try #require(try LibraryPage(.librarySongs)?.content(from: store.library))
        var index = ListIndex(content, natural: ListSort(.title))
        let sorted = index.list(ListRequest(sort: sort)).tracks
        #expect(source.firstRows(of: .librarySongs, by: sort)?.tracks == Array(sorted.prefix(100)))
        #expect(source.firstRows(of: .librarySongs, by: ListSort(.plays)) == nil, "the one kept is another")
        let page = PageModel(route: .librarySongs, source: source, defaults: defaults)
        page.say = { _ in }
        #expect(page.shown?.tracks.count == 100, "from the first frame")
        page.activate(paint: nil)
        #expect(await eventually { @MainActor in page.arrangement?.isWhole == true })
        #expect(page.shown?.tracks == sorted)
    }

    /// A song that gets to the library has its place the next time Songs is opened, without having opened it: nobody asks for the page here.
    @MainActor @Test(arguments: [ListSort(.album), ListSort(.plays, reversed: true), ListSort(.favorite, reversed: true)]) func aNewSongHasItsPlaceWithoutOpeningThePage(_ sort: ListSort) async throws {
        let store = LocalStore.inMemory(), music = LibraryTestSupport.FakeAppleMusic(.small(songs: 450, albums: 30, artists: 12))
        let service = LibraryService(store: store.library, transport: music)
        let source = LivePageSource(access: makeAccess(StubServer { _, _ in .offline }, store: store), cache: store.responses, library: service)
        let name = ScratchPreferences.name(), defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        ListSortMemory(defaults: defaults).remember(sort, for: ListAbilities(.librarySongs))
        (source.defaults, source.orderPause) = (defaults, .milliseconds(20))
        source.playCounts.read = { [PlayedSong(ids: ["i.new"], title: "", artist: "", album: nil, plays: 9)] }
        func first() -> String? { source.firstRows(of: .librarySongs, by: sort)?.tracks.first?.id }

        try await service.sync()
        #expect(await eventually { @MainActor in first() != nil })
        #expect(first() != "i.new")
        music.change {
            var song = $0.songs[0]
            (song.id, song.title, song.artist, song.album, song.albumID) = ("i.new", "Zz", "Zz", "Aaaa", "l.new")
            $0.songs.insert(song, at: 0)
        }
        if sort.field == .favorite { try await store.library.write { _ = try $0.saveFavorites(.song, checked: ["i.new"], favorites: ["i.new"]) } }
        try await service.sync()
        #expect(await eventually { @MainActor in first() == "i.new" }, "\(sort)")
    }

    /// One kept for other songs, or for other plays, is not believed.
    @Test func anOldOrderIsNotUsed() throws {
        let tracks = (0..<400).map { TrackRow(id: "\($0)", title: "T\(399 - $0)", artist: "A") }, sort = ListSort(.plays, reversed: true)
        let facts = SongFacts(plays: ["7": 3]), source = SavedOrder.source(of: tracks, by: sort, facts: facts)
        var index = ListIndex(.tracks(title: "", tracks), natural: ListSort(.title), facts: facts)
        let order = index.order(of: tracks, by: sort), saved = SavedOrder(order, of: tracks, by: sort, source: source)
        #expect(saved.applied(to: tracks, by: sort, source: source)?.first?.id == "7" && saved.head.first == "7")
        #expect(try JSONDecoder().decode(SavedOrder.self, from: JSONEncoder().encode(saved)) == saved)
        #expect(saved.applied(to: tracks, by: ListSort(.plays), source: source) == nil)
        #expect(saved.applied(to: tracks, by: sort, source: SavedOrder.source(of: tracks, by: sort, facts: SongFacts(plays: ["7": 4]))) == nil)
        var other = tracks
        other[3].title = "Other"
        #expect(SavedOrder.source(of: other, by: sort, facts: facts) != source)
    }

    @Test(arguments: ["The Beatles", "Ñandú", "Núñez", "Vol. 10", "AC/DC", "¿Dónde está?", "1999", "夜に駆ける", "", "MØ", "La La Land", "L’amour toujours", "Señor 007"])
    func lasClavesSonLasMismas(_ text: String) {
        #expect(ListText.folded(text) == text.lowercased() || !text.utf8.allSatisfy { $0 < 0x80 })
        // Los trozos de una palabra con signos van separados aquí y juntos allí: el orden solo cambia entre títulos
        // que empiezan igual.
        #expect(ListText.sortKey(text).replacing(" ", with: "") == TextKey.sort(text).replacing(" ", with: ""))
    }
}
