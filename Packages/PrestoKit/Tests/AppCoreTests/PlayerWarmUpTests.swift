import Foundation
import Store
import Testing

@testable import AppCore
@testable import Engine
@testable import EngineTestSupport
@testable import PrestoUI

/// El reproductor del sistema, arrancado antes de la primera canción.
@MainActor
@Suite("Arrancar el reproductor por adelantado")
struct PlayerWarmUpTests {
    let clock = ManualClock()
    let backend: FakeBackend
    let box = PlayerCoordinatorTests.Box()
    let coordinator: PlayerCoordinator

    init() {
        backend = FakeBackend(clock: clock)
        coordinator = PlayerCoordinatorTests.makeCoordinator(backend: backend, store: .inMemory(), box: box, clock: clock)
    }

    private func start(isAllowed: @escaping @MainActor () -> Bool = { true }, idleTime: @escaping @MainActor () -> Double = { 10 }) -> Task<Void, Never> {
        Task { await PlayerWarmUp.run(coordinator, isAllowed: isAllowed, idleTime: idleTime) { try await clock.sleep(for: $0) } }
    }

    @Test("Con la app quieta se conecta solo, sin poner nada, y la primera canción ya lo encuentra hecho")
    func connects() async {
        let task = start()
        await clock.advance(milliseconds: 1400)
        #expect(box.created == 0)
        await clock.advance(milliseconds: 200)
        #expect(box.created == 1 && backend.volumes == [1] && backend.log.isEmpty)
        #expect(coordinator.bar.nowPlaying == nil && coordinator.engineStatus == .stopped)
        await task.value
        coordinator.warmUp()
        #expect(box.created == 1 && backend.volumes == [1])
    }

    @Test("Mientras se toca el teclado o el ratón, espera")
    func waitsForQuiet() async {
        var idle = 0.1
        let task = start(idleTime: { idle })
        await clock.advance(by: .seconds(20))
        #expect(box.created == 0)
        idle = 0.5
        await clock.advance(milliseconds: 300)
        #expect(box.created == 1)
        await task.value
    }

    @Test("Sin cuenta no arranca nada, y deja de mirar")
    func needsAnAccount() async {
        let task = start(isAllowed: { false })
        await clock.advance(by: .seconds(3))
        await task.value
        #expect(box.created == 0 && clock.pendingSleeps == 0)
    }

    @Test("Si ya ha arrancado por otra cosa, no hace nada")
    func alreadyStarted() async {
        let task = start(idleTime: { 0 })
        await clock.advance(by: .seconds(3))
        coordinator.prepare(TrackRow(id: "1", title: "1", artist: "Artista", album: "Álbum", durationMs: 200_000))
        await clock.advance(by: .seconds(3))
        await task.value
        #expect(box.created == 1)
    }

    @Test("Lo que hace cuando se tocó por última vez se sabe sin permisos")
    func systemIdleTime() {
        #expect(PlayerWarmUp.systemIdleTime() >= 0)
    }
}
