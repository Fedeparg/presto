import Foundation
import LibraryTestSupport
import MusicAPI
import Store
import Synchronization
import Testing
@testable import LibrarySync

/// Apple falla siempre en lo mismo: una playlist, una carpeta. Lo demás se sincroniza igual.
@Suite struct ItemFailureTests {
    private static let ownFailures: [MusicAPIError] = [
        .http(status: 500, detail: nil), .http(status: 400, detail: nil), .http(status: 404, detail: nil), .decoding("rota"), .unauthorized(.userToken, nil),
    ]

    /// Hace fallar las peticiones que contengan este texto.
    private func fail(_ fixture: SyncFixture, _ text: String, _ error: any Error) {
        fixture.server.intercept { request, _ in if request.contains(text) { throw error } else { nil } }
    }

    @Test(arguments: ownFailures)
    func unaPlaylistQueFallaNoDetieneLasDemas(_ error: MusicAPIError) async throws {
        let fixture = SyncFixture(.small())
        fail(fixture, "playlists/p.1", error)
        #expect(try await fixture.sync.sync().isInitial)
        #expect(try fixture.library.playlist(id: "p.1")?.trackCount == nil)
        #expect(try fixture.library.playlist(id: "p.2")?.trackCount == 230 && fixture.library.playlist(id: "p.3")?.trackCount == 0)
        #expect(try fixture.library.count(of: .songs(.title)) == 250)
        // La lectura inicial ha terminado, aunque esa no se pueda leer nunca.
        #expect(try await !fixture.sync.sync().isInitial)
    }

    /// Se vuelve a probar cada vez más tarde, y enseguida si la playlist cambia.
    @Test func laQueFallaSePruebaCadaVezMasTarde() async throws {
        let fixture = SyncFixture(.small())
        fail(fixture, "playlists/p.1", MusicAPIError.http(status: 500, detail: nil))
        /// Sincroniza y dice cuántas veces la ha pedido.
        func attempts(after seconds: TimeInterval) async throws -> Int {
            fixture.clock.advance(by: seconds)
            _ = fixture.server.takeRequests()
            try await fixture.sync.sync()
            return fixture.server.takeRequests().count { $0.contains("playlists/p.1") }
        }
        #expect(try await attempts(after: 0) == 1)
        #expect(try await attempts(after: 299) == 0)
        #expect(try await attempts(after: 1) == 1)
        #expect(try await attempts(after: 300) == 0)
        #expect(try await attempts(after: 300) == 1)
        fixture.server.change { $0.edit(playlist: "p.1", modified: "2") { $0.name = "Cambiada" } }
        #expect(try await attempts(after: 1) == 1)
        // Nunca espera más de un día.
        for _ in 0..<20 { _ = try await attempts(after: 86_400) }
        #expect(try await attempts(after: 86_400) == 1)
        // Ya se deja leer: queda al día y se olvida el fallo.
        fixture.server.intercept(nil)
        #expect(try await attempts(after: 86_400) == 1)
        try fixture.checkMatchesServer()
        #expect(try await attempts(after: 86_400) == 0)
    }

    /// Un fallo de red, de la cuenta o del límite de peticiones no es de esa playlist: insistir con las demás sobra.
    @Test(arguments: [MusicAPIError.transport(URLError(.timedOut)), .rateLimited(retryAfter: 60), .unauthorized(.subscription, nil), .unauthorized(.developerToken, nil)])
    func losFallosDeTodosSiguenDeteniendoLaSincronizacion(_ error: MusicAPIError) async throws {
        let fixture = SyncFixture(.small())
        fail(fixture, "playlists/p.1", error)
        await #expect(throws: MusicAPIError.self) { try await fixture.sync.sync() }
        fixture.server.intercept(nil)
        #expect(try await fixture.sync.sync().isInitial)
        try fixture.checkMatchesServer()
    }

    /// Apple contesta 403 tanto si no vale el token como si esa playlist no se puede ver.
    @Test func siElTokenNoValeNoSeDaLaCulpaALaPlaylist() async throws {
        let fixture = SyncFixture(.small())
        let isRejected = Mutex(false)
        fixture.server.intercept { request, _ in
            if request.contains("playlists/p.1") { isRejected.withLock { $0 = true } }
            if isRejected.withLock({ $0 }) { throw MusicAPIError.unauthorized(.userToken, nil) }
            return nil
        }
        await #expect { try await fixture.sync.sync() } throws: { if case MusicAPIError.unauthorized(.userToken, _) = $0 { true } else { false } }
    }

    // MARK: Carpetas

    private static var withFolders: FakeAppleMusic.Content {
        var content = FakeAppleMusic.Content.small()
        content.folders = ["p.playlistsroot": [.folder("f.1", "Viajes"), .playlist("p.2")], "f.1": [.folder("f.2", "Playa"), .playlist("p.1")], "f.2": [.playlist("p.3")]]
        return content
    }

    /// Van antes que las canciones: si una fallaba, la lectura inicial se quedaba sin ellas.
    @Test(arguments: ownFailures, ["f.1", "p.playlistsroot"])
    func unaCarpetaQueFallaNoDejaLaBibliotecaSinCanciones(_ error: MusicAPIError, folder: String) async throws {
        let fixture = SyncFixture(Self.withFolders)
        fail(fixture, "playlist-folders/\(folder)", error)
        try await fixture.sync.sync()
        #expect(try fixture.library.count(of: .songs(.title)) == 250)
        #expect(try fixture.library.playlist(id: "p.2")?.trackCount == 230)
        // No se pierde ninguna de vista: las que no se sabe dónde van salen al final.
        #expect(try outline(fixture.library.playlistTree()) == (folder == "f.1" ? "f.1() p.2 p.1 p.3" : "p.1 p.2 p.3"))
        #expect(try await !fixture.sync.sync().isInitial)
    }

    /// Si ya se había leído, se queda como estaba.
    @Test(arguments: ["f.1", "f.2", "p.playlistsroot"])
    func unaCarpetaQueFallaConservaLoQueTenia(folder: String) async throws {
        let fixture = SyncFixture(Self.withFolders)
        try await fixture.sync.sync()
        fail(fixture, "playlist-folders/\(folder)", MusicAPIError.http(status: 500, detail: nil))
        #expect(try await fixture.sync.sync().changes.isEmpty)
        #expect(try outline(fixture.library.playlistTree()) == "f.1(f.2(p.3) p.1) p.2")
    }

    @Test func sinRedEnUnaCarpetaNoSeSigue() async throws {
        let fixture = SyncFixture(Self.withFolders)
        fail(fixture, "playlist-folders/f.1", MusicAPIError.transport(URLError(.notConnectedToInternet)))
        await #expect(throws: MusicAPIError.self) { try await fixture.sync.sync() }
    }

    // MARK: La espera entre vueltas

    /// Lo que se ha esperado entre una vuelta y la siguiente, con todas las peticiones fallando igual.
    private func waits(_ error: MusicAPIError, count: Int, recoversAt: Int? = nil) async -> [Duration] {
        let server = FakeAppleMusic()
        let waits = Mutex<[Duration]>([])
        server.intercept { _, _ in
            if waits.withLock({ $0.count }) == recoversAt { return nil }
            throw error
        }
        let sync = LibrarySynchronizer(library: LocalStore.inMemory().library, transport: server, sleep: { duration in
            if waits.withLock({ $0.append(duration); return $0.count }) == count { withUnsafeCurrentTask { $0?.cancel() } }
        })
        await Task { await sync.keepUpdated() }.value
        return waits.withLock { $0 }
    }

    @Test func siAppleFallaCadaVezSeEsperaMas() async {
        #expect(await waits(.http(status: 500, detail: nil), count: 6) == [30, 60, 120, 240, 300, 300].map { .seconds($0) })
        // En cuanto una sale bien, se empieza otra vez por la corta.
        #expect(await waits(.http(status: 500, detail: nil), count: 5, recoversAt: 2) == [30, 60, 300, 30, 60].map { .seconds($0) })
    }

    @Test func sinRedSePruebaIgualDeAMenudo() async {
        #expect(await waits(.transport(URLError(.notConnectedToInternet)), count: 4) == [30, 30, 30, 30].map { .seconds($0) })
    }

    /// Al iniciar la sesión en Música, la biblioteca empieza a leerse enseguida por mucho que se haya tardado.
    @Test func sinSesionSePruebaIgualDeAMenudo() async {
        struct NoSession: Error {}
        #expect(await waits(.userTokenUnavailable(NoSession()), count: 6) == Array(repeating: .seconds(30), count: 6))
    }

    @Test func siAppleDiceCuantoEsperarSeLeHaceCaso() async {
        #expect(await waits(.rateLimited(retryAfter: 900), count: 1) == [.seconds(900)])
        #expect(await waits(.rateLimited(retryAfter: 5), count: 1) == [.seconds(300)])
    }
}
