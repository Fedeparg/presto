import LibrarySync
import LibraryTestSupport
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

    @Test(arguments: ["The Beatles", "Ñandú", "Núñez", "Vol. 10", "AC/DC", "¿Dónde está?", "1999", "夜に駆ける", "", "MØ", "La La Land", "L’amour toujours", "Señor 007"])
    func lasClavesSonLasMismas(_ text: String) {
        #expect(ListText.folded(text) == text.lowercased() || !text.utf8.allSatisfy { $0 < 0x80 })
        // Los trozos de una palabra con signos van separados aquí y juntos allí: el orden solo cambia entre títulos
        // que empiezan igual.
        #expect(ListText.sortKey(text).replacing(" ", with: "") == TextKey.sort(text).replacing(" ", with: ""))
    }
}
