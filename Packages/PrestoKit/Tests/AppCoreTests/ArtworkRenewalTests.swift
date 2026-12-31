import Foundation
import LibraryTestSupport
import LibrarySync
import PrestoUI
import Store
import Testing
@testable import AppCore

private typealias FakeLibrary = LibraryTestSupport.FakeAppleMusic

private func address(_ signature: String) -> String {
    "https://store-1.blobstore.example.com/u/abc/image?X-Amz-Date=\(signature)&X-Amz-Signature=\(signature)"
}

@MainActor
@Suite struct ArtworkRenewalTests {
    @Test("La dirección caducada de una playlist se cambia por la que da Apple ahora, y queda guardada")
    func renewsTheAddressOfAPlaylist() async throws {
        let store = LocalStore.inMemory()
        try await store.library.write { transaction in
            try transaction.save([
                LibraryPlaylistRecord(id: "p.1", name: "Lista", artwork: LibraryArtwork(urlTemplate: address("vieja"))),
                LibraryPlaylistRecord(id: "p.2", name: "Sin carátula"),
            ])
        }
        let music = FakeLibrary()
        music.intercept { request, _ in
            guard request.contains("playlists/p.1?") else { return nil }
            return try JSONSerialization.data(withJSONObject: ["data": [[
                "id": "p.1", "type": "library-playlists",
                "attributes": ["name": "Lista", "canEdit": true, "artwork": ["url": address("nueva")]] as [String: Any],
                "relationships": ["tracks": ["data": [Any](), "meta": ["total": 0]] as [String: Any]],
            ] as [String: Any]]])
        }
        let service = LibraryService(store: store.library, transport: music)

        let fresh = try await service.freshArtworkAddress(replacing: URL(string: address("vieja"))!)
        #expect(fresh == address("nueva"))
        #expect(try store.library.playlist(id: "p.1")?.artwork?.urlTemplate == address("nueva"))

        _ = music.takeRequests()
        // Una imagen que no es de ninguna playlist no cuesta ninguna petición.
        let other = URL(string: "https://store-1.blobstore.example.com/u/otra/image?X-Amz-Signature=x")!
        #expect(try await service.freshArtworkAddress(replacing: other) == nil)
        #expect(music.requestCount == 0)
    }

    @Test("Si dos playlists comparten la imagen, se renueva la que tiene esa dirección", arguments: ["1", "2"])
    func prefersTheOwnerOfTheExactAddress(owner: String) async throws {
        let store = LocalStore.inMemory()
        try await store.library.write { transaction in
            try transaction.save(["1", "2"].map {
                LibraryPlaylistRecord(id: "p.\($0)", name: "Lista \($0)", artwork: LibraryArtwork(urlTemplate: address("firma-\($0)")))
            })
        }
        let found = try await LibraryService.playlist(showing: URL(string: address("firma-\(owner)"))!, in: store.library)
        #expect(found == "p.\(owner)")
    }

    /// Con el hilo principal parado a propósito: si la búsqueda lo necesitara, no acabaría.
    @Test("Buscar de qué playlist es una carátula no pasa por el hilo principal")
    func looksUpTheOwnerOffTheMainThread() async throws {
        let store = LocalStore.inMemory()
        try await store.library.write { transaction in
            try transaction.save([LibraryPlaylistRecord(id: "p.1", name: "Lista", artwork: LibraryArtwork(urlTemplate: address("vieja")))])
        }
        let library = store.library
        let finished = finishesWhileTheMainThreadWaits {
            _ = try? await LibraryService.playlist(showing: URL(string: address("nueva"))!, in: library)
        }
        #expect(finished)
        #expect(try await LibraryService.playlist(showing: URL(string: address("nueva"))!, in: store.library) == "p.1")
    }

    private func finishesWhileTheMainThreadWaits(_ work: @escaping @Sendable () async -> Void) -> Bool {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            await work()
            done.signal()
        }
        // El plazo solo se agota si falla.
        return done.wait(timeout: .now() + 30) == .success
    }

    /// Con una playlist local, que no se pide a Apple: ni red ni cuenta.
    @Test("La app engancha la renovación a su biblioteca")
    func theAppWiresTheRenewal() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "AppCoreTests-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        var configured: ArtworkPipeline.Configuration?
        let app = AppEnvironment(environment: ["PRESTO_DATA_DIR": directory.path, "PRESTO_ALLOW_LIBRARY_WRITES": "0"], configureArtwork: { configured = $0 })
        try await app.store.library.write { transaction in
            try transaction.save([
                LibraryPlaylistRecord(id: LibraryEditor.localPrefix + "1", name: "Lista", artwork: LibraryArtwork(urlTemplate: address("nueva"))),
            ])
        }
        let renew = try #require(configured?.renew)
        #expect(try await renew(URL(string: address("vieja"))!) == address("nueva"))
        #expect(configured?.directory?.path.hasPrefix(directory.path) == true)
    }
}
