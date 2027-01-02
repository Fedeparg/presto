import Engine
import LibrarySync
import LibraryTestSupport
import Store
import Synchronization
import Testing
@testable import AppCore

/// Las reproducciones de la biblioteca del Mac, casadas con nuestras canciones. Ninguna lee la del usuario.
@MainActor
struct PlayCountFeedTests {
    private func songs() async throws -> (LocalStore, [LibrarySong]) {
        let store = LocalStore.inMemory()
        try await LibrarySynchronizer(library: store.library, transport: LibraryTestSupport.FakeAppleMusic(.small(songs: 4, albums: 2, artists: 2))).sync()
        return (store, try store.library.songs())
    }

    @Test func seCasanPorIdentificadorYSiNoPorNombre() async throws {
        let (_, songs) = try await songs()
        func played(_ ids: [String], _ song: LibrarySong, _ plays: Int) -> PlayedSong { PlayedSong(ids: ids, title: song.title, artist: song.artist, album: song.album, plays: plays) }
        let other = PlayedSong(ids: ["otra"], title: "Otra", artist: "Nadie", album: nil, plays: 9)
        let counts = PlayCountFeed.match([played([songs[0].id], songs[0], 3), played(["solo-en-el-mac"], songs[1], 5), other], with: songs)
        #expect(counts == [songs[0].id: 3, songs[1].id: 5])
    }

    @Test func seSabenDeUnaVezYSeGuardan() async throws {
        let (store, songs) = try await songs()
        let id = songs[0].id, reads = Mutex(0)
        let feed = PlayCountFeed(cache: store.responses, store: store.library)
        feed.read = {
            reads.withLock { $0 += 1 }
            return [PlayedSong(ids: [id], title: "", artist: "", album: nil, plays: 3)]
        }
        #expect(!feed.marks.isKnown)
        for await _ in feed.counts() {}
        for await _ in feed.counts() {}
        #expect(feed.marks.counts == [id: 3] && feed.marks.isKnown && reads.withLock { $0 } == 1)

        // Otro arranque, sin permiso para leer el Mac: las de la última vez.
        let next = PlayCountFeed(cache: store.responses, store: store.library)
        for await _ in next.counts() {}
        #expect(next.marks.counts == [id: 3])
        next.reset()
        #expect(!next.marks.isKnown)

        // For the first frame of Songs they are there at once: the column does not come in later.
        let first = PlayCountFeed(cache: store.responses, store: store.library)
        first.showSaved()
        #expect(first.marks.counts == [id: 3])
        // And those of this Mac still replace them.
        first.read = { [PlayedSong(ids: [id], title: "", artist: "", album: nil, plays: 4)] }
        for await _ in first.counts() {}
        #expect(first.marks.counts == [id: 4])
    }
}
