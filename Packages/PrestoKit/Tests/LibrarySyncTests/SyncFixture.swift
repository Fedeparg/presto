import Foundation
import LibraryTestSupport
import Store
import Synchronization
import Testing
@testable import LibrarySync

/// Almacén en una carpeta temporal, que se puede cerrar y volver a abrir.
final class SyncFixture {
    let server: FakeAppleMusic
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LibrarySyncTests-\(UUID().uuidString)")
    private(set) var store: LocalStore
    private(set) var sync: LibrarySynchronizer
    let clock = TestClock()

    var library: LibraryStore { store.library }
    var databaseURL: URL { folder.appendingPathComponent("presto.sqlite") }

    init(_ content: FakeAppleMusic.Content, delay: Duration? = nil) {
        server = FakeAppleMusic(content, delay: delay)
        store = LocalStore.open(at: folder.appendingPathComponent("presto.sqlite"))
        sync = LibrarySynchronizer(library: store.library, transport: server, now: clock.now)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Como cerrar la app y volver a abrirla.
    func relaunch() {
        store = LocalStore.open(at: databaseURL)
        sync = LibrarySynchronizer(library: store.library, transport: server, now: clock.now)
        #expect(store.opening == .existing)
    }

    /// Lo guardado es exactamente lo que hay en el servidor.
    func checkMatchesServer(tracks: Bool = true, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let content = server.content
        let songs = try library.songs(by: .dateAdded)
        #expect(songs.map(\.id) == content.songs.map(\.id), sourceLocation: sourceLocation)
        #expect(songs.map(\.title) == content.songs.map(\.title), sourceLocation: sourceLocation)
        #expect(songs.map(\.albumID) == content.songs.map(\.albumID), sourceLocation: sourceLocation)
        #expect(Set(try library.albums().map(\.id)) == Set(content.albums.map(\.id)), sourceLocation: sourceLocation)
        #expect(try library.count(of: .albums(.title)) == content.albums.count, sourceLocation: sourceLocation)
        #expect(Set(try library.artists().map(\.id)) == Set(content.artists.map(\.id)), sourceLocation: sourceLocation)
        #expect(try library.playlistSyncStates().count == content.playlists.count, sourceLocation: sourceLocation)
        for playlist in content.playlists {
            let saved = try #require(try library.playlist(id: playlist.id), sourceLocation: sourceLocation)
            #expect(saved.name == playlist.name, sourceLocation: sourceLocation)
            guard tracks else { continue }
            #expect(saved.trackCount == playlist.tracks.count, sourceLocation: sourceLocation)
            #expect(try library.tracks(ofPlaylist: playlist.id).map(\.song.id) == playlist.tracks.map(\.id), sourceLocation: sourceLocation)
        }
    }
}

/// Recoge los avisos de una sincronización.
final class EventLog: Sendable {
    private let events = Mutex<[LibrarySyncEvent]>([])
    private let task: Mutex<Task<Void, Never>?> = Mutex(nil)

    init(_ sync: LibrarySynchronizer) {
        let stream = sync.events()
        task.withLock { $0 = Task { [weak self] in for await event in stream { self?.events.withLock { $0.append(event) } } } }
    }

    deinit { task.withLock { $0?.cancel() } }

    /// Espera a que llegue el aviso final, que se manda antes de que `sync()` vuelva.
    func all() async throws -> [LibrarySyncEvent] {
        for _ in 0..<500 {
            let events = events.withLock { $0 }
            switch events.last {
            case .finished, .failed, .cancelled: return events
            default: try await Task.sleep(for: .milliseconds(2))
            }
        }
        return events.withLock { $0 }
    }

    func changes() async throws -> Set<LibraryChange> {
        try await all().reduce(into: []) { if case .changed(let changes) = $1 { $0.formUnion(changes) } }
    }
}

final class SharedCounts: Sendable {
    private let storage = Mutex<[Int]>([])
    var values: [Int] { storage.withLock { $0 } }
    func add(_ value: Int) { storage.withLock { $0.append(value) } }
}

/// Un reloj que solo avanza cuando se le dice.
final class TestClock: Sendable {
    private let date = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
    var now: @Sendable () -> Date { { [self] in date.withLock { $0 } } }
    func advance(by seconds: TimeInterval) { date.withLock { $0 += seconds } }
}
