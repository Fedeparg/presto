import Foundation
import PrestoUI
import Store
import Testing
@testable import AppCore

/// Lo que cuesta, antes de pintar nada, abrir una página que sale de la biblioteca: leerla de SQLite y convertirla en lo
/// que enseña la interfaz. Todo eso va en el hilo principal, entre el clic y el primer fotograma. Las cifras valen con
///
///     PRESTO_MEASURE=1 swift test -c release -Xswiftc -enable-testing --filter LibraryPageCostTests
///
/// Son siete segundos y el reloj no decide nada, que lo que tarda depende de lo ocupado que esté el Mac: solo a petición.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PRESTO_MEASURE"] == "1")) struct LibraryPageCostTests {
    private static let albums = 800, songs = 6_000, playlist = 1_000, perAlbum = 15

    @Test func openingAPage() async throws {
        let store = try LocalStore.temporary().library
        try await store.write { transaction in
            let cover = LibraryArtwork(urlTemplate: "https://example.invalid/{w}x{h}bb.{f}", width: 3000, height: 3000, backgroundHex: "204060")
            try transaction.save((0..<Self.albums).map { LibraryArtistRecord(id: "r.\($0)", name: "Artista \($0)") })
            try transaction.save((0..<Self.albums).map { LibraryAlbumRecord(id: "l.\($0)", title: "Álbum \($0)", artist: "Artista \($0)", artwork: cover, trackCount: Self.perAlbum, dateAdded: Date(timeIntervalSince1970: Double($0))) })
            let records = (0..<Self.songs).map { index in
                let album = index / Self.perAlbum
                return LibrarySongRecord(id: "i.\(index)", title: "Canción \(index)", artist: "Artista \(album)", album: "Álbum \(album)", albumID: "l.\(album)", artistIDs: ["r.\(album)"], artwork: cover, trackNumber: index % Self.perAlbum + 1, durationInMillis: 200_000)
            }
            try transaction.save(records)
            try transaction.save([LibraryPlaylistRecord(id: "p.1", name: "Mil", canEdit: true)])
            try transaction.replaceTracks(ofPlaylist: "p.1", with: Array(records.prefix(Self.playlist)))
            for kind in [LibraryKind.albums, .artists, .songs, .playlists] { try transaction.updateSyncState(kind) { $0.isComplete = true } }
        }
        try cost("álbum de 15", .album(id: "l.7", library: true), in: store) { _ = (try store.album(id: "l.7"), try store.tracks(ofAlbum: "l.7"), try store.artist(id: "r.7"), try store.notes(ofAlbum: "l.7")) }
        try cost("playlist de 1.000, primer fotograma", .playlist(id: "p.1", library: true), limit: 100, in: store) { _ = (try store.playlist(id: "p.1"), try store.tracks(ofPlaylist: "p.1", limit: 100)) }
        try cost("playlist de 1.000, entera", .playlist(id: "p.1", library: true), in: store) { _ = (try store.playlist(id: "p.1"), try store.tracks(ofPlaylist: "p.1")) }
        try cost("rejilla de 800, primer fotograma", .libraryAlbums, limit: 100, in: store) { _ = try store.albums(limit: 100) }
        try cost("rejilla de 800, entera", .libraryAlbums, in: store) { _ = try store.albums() }
        try cost("6.000 canciones, enteras", .librarySongs, in: store) { _ = try store.songs() }
    }

    /// From the click to what the page shows, each album for the first time and without having hovered over it: everything is read then, on
    /// the main thread. With the popular songs of the last time kept, and without.
    @MainActor @Test(arguments: [true, false]) func openingAnAlbumForTheFirstTime(isKnown: Bool) async throws {
        let store = try LocalStore.temporary(), count = 400
        try store.state.set(testContext, for: .apiContext)
        try await store.library.write { transaction in
            try transaction.save((0..<count).map { LibraryAlbumRecord(id: "l.\($0)", title: "Álbum \($0)", artist: "Ana", trackCount: Self.perAlbum, catalogID: "9\($0)") })
            try transaction.save((0..<count * Self.perAlbum).map { LibrarySongRecord(id: "i.\($0)", title: "Canción \($0)", artist: "Ana", albumID: "l.\($0 / Self.perAlbum)", trackNumber: $0 % Self.perAlbum + 1, catalogID: "8\($0)") })
            for kind in LibraryKind.allCases { try transaction.updateSyncState(kind) { $0.isComplete = true } }
        }
        if isKnown {
            for album in 0..<count { try await store.responses.store(Data(#"["8\(album * Self.perAlbum)","8\(album * Self.perAlbum + 3)"]"#.utf8), forKey: PopularityFeed.cacheKey("9\(album)", storefront: testContext.storefront)) }
        }
        let access = makeAccess(StubServer { _, _ in .offline }, store: store)
        let pages = LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access)), clock = ContinuousClock()
        let times = (0..<count).map { album in clock.measure { _ = pages.cachedState(for: .album(id: "l.\(album)", library: true)) } }.sorted()
        func text(_ part: Double) -> String { String(format: "%.2f", times[Int(Double(count - 1) * part)] / .milliseconds(1)) }
        print("MEDIDA álbum sin adelantar, populares \(isKnown ? "guardadas" : "sin saber"): mediana \(text(0.5)) ms, p95 \(text(0.95))")
    }

    private func cost(_ name: String, _ route: Route, limit: Int? = nil, in store: LibraryStore, reading: () throws -> Void) throws {
        let page = try #require(LibraryPage(route)), clock = ContinuousClock()
        var whole: [Duration] = [], reads: [Duration] = [], content: PageContent?
        for _ in 0..<31 {
            whole.append(try clock.measure { content = try page.content(from: store, limit: limit) })
            reads.append(try clock.measure(reading))
        }
        #expect(content != nil, "\(name)")
        func middle(_ times: [Duration]) -> Double { times.sorted()[times.count / 2] / .milliseconds(1) }
        print("MEDIDA \(name): \(String(format: "%.2f ms, de ellos %.2f en SQLite; la primera vez %.2f", middle(whole), middle(reads), whole[0] / .milliseconds(1)))")
    }
}
