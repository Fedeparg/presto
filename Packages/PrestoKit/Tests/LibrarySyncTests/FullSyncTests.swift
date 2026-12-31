import Foundation
import LibraryTestSupport
import MusicAPI
import Store
import Synchronization
import Testing
@testable import LibrarySync

/// La comprobación de cada vuelta no ve un título corregido: de vez en cuando se lee todo otra vez.
@Suite struct FullSyncTests {
    private static let week: TimeInterval = 7 * 86_400

    /// Las vueltas del bucle, sin esperar entre ellas: el reloj avanza lo que diga `advance`.
    private func run(_ fixture: SyncFixture, advancing steps: [TimeInterval], before: @escaping @Sendable (Int) -> Void = { _ in }) async -> [Int] {
        let counts = Mutex<[Int]>([])
        let (server, clock) = (fixture.server, fixture.clock)
        before(0)
        _ = server.takeRequests()
        let sync = LibrarySynchronizer(library: fixture.library, transport: server, now: clock.now, sleep: { _ in
            let round = counts.withLock { $0.append(server.takeRequests().count); return $0.count }
            guard round <= steps.count else { return withUnsafeCurrentTask { $0?.cancel() } ?? () }
            clock.advance(by: steps[round - 1])
            before(round)
        })
        await Task { await sync.keepUpdated() }.value
        return counts.withLock { $0 }
    }

    @Test func unaVezALaSemanaSeLeeTodo() async throws {
        let fixture = SyncFixture(.small())
        let rounds = await run(fixture, advancing: [300, Self.week - 301, 1, 300]) { [server = fixture.server] round in
            // Ni el total ni la más reciente: con las comprobaciones de siempre no se entera.
            if round == 1 { server.change { $0.songs[100].title = "Título corregido"; $0.albums[5].title = "Otro nombre" } }
        }
        #expect(rounds.count == 5)
        // La primera es la lectura inicial, que ya lo lee todo.
        #expect(rounds[1] == 4 && rounds[2] == 4 && rounds[4] == 4)
        #expect(rounds[3] > 4)
        try fixture.checkMatchesServer()
        #expect(try fixture.library.album(id: "l.a5")?.title == "Otro nombre")
    }

    /// Una biblioteca de una versión anterior no sabe cuándo se leyó. Y así se arreglan las filas que dejó a medias.
    @Test func siNoConstaCuandoSeLeyoTocaLeerlaEntera() async throws {
        let fixture = SyncFixture(.small())
        try await fixture.sync.sync()
        #expect(try fixture.library.fullSyncDate() == fixture.clock.now())
        // La canción añadida desde una versión que la dejaba sin su álbum.
        let id = fixture.server.content.songs[100].id
        try await fixture.library.write { [id] in
            try $0.remove(.songs, ids: [id])
            try $0.save([LibrarySongRecord(id: id, title: "Canción inventada s100", artist: "Artista 10", addedOrder: 999)])
            try $0.setFullSyncDate(.distantPast)
        }
        #expect(try fixture.library.song(id: id)?.albumID == nil)
        let rounds = await run(fixture, advancing: [300])
        #expect(rounds[0] > 8 && rounds[1] == 4)
        try fixture.checkMatchesServer()
    }

    /// Si se corta a medias, no cuenta como leída.
    @Test func siFallaSeVuelveAIntentar() async throws {
        let fixture = SyncFixture(.small())
        try await fixture.sync.sync()
        let read = try fixture.library.fullSyncDate()
        fixture.clock.advance(by: Self.week)
        fixture.server.change { $0.songs[100].title = "Título corregido" }
        let fails = Mutex(true)
        fixture.server.intercept { request, _ in
            if request.contains("songs?"), request.contains("offset=100"), fails.withLock({ $0 }) { throw MusicAPIError.http(status: 500, detail: nil) } else { nil }
        }
        _ = await run(fixture, advancing: [30]) { round in if round == 1 { fails.withLock { $0 = false } } }
        try fixture.checkMatchesServer()
        #expect(try #require(try fixture.library.fullSyncDate()) > #require(read))
    }

    @Test func alCambiarDeCuentaSeOlvidaCuandoSeLeyo() async throws {
        let fixture = SyncFixture(.small())
        try await fixture.sync.sync()
        try await fixture.library.removeAll()
        #expect(try fixture.library.fullSyncDate() == nil)
    }
}
