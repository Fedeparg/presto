import Foundation
import Store
import Synchronization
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

    /// El servicio del sistema que lleva los permisos, sin contestar hasta que la prueba lo deja.
    private final class StuckPermission: Sendable {
        private let answer = DispatchSemaphore(value: 0)
        private let asked = Mutex((onMain: 0, offMain: 0))

        var checks: (onMain: Int, offMain: Int) { asked.withLock { $0 } }
        func reply() { answer.signal() }

        /// En el hilo principal no espera: la prueba tiene que fallar, no quedarse colgada.
        func isAuthorized() -> Bool {
            let isMain = Thread.isMainThread
            asked.withLock { if isMain { $0.onMain += 1 } else { $0.offMain += 1 } }
            if !isMain { answer.wait() }
            return true
        }
    }

    private func start(
        isAllowed: @escaping @Sendable () -> Bool = { true }, isSignedOut: @escaping @MainActor () -> Bool = { false },
        idleTime: @escaping @MainActor () -> Double = { 10 }
    ) -> Task<Void, Never> {
        Task { await PlayerWarmUp.run(coordinator, isAllowed: isAllowed, isSignedOut: isSignedOut, idleTime: idleTime) { try await clock.sleep(for: $0) } }
    }

    private let song = TrackRow(id: "1", title: "1", artist: "Artista", album: "Álbum", durationMs: 200_000)

    @Test("Con la app quieta se conecta solo, sin poner nada, y la primera canción ya lo encuentra hecho")
    func connects() async {
        let task = start()
        await clock.advance(milliseconds: 1400)
        #expect(box.created == 0)
        await clock.advance(milliseconds: 200)
        await task.value
        #expect(box.created == 1 && backend.volumes == [1] && backend.log.isEmpty)
        #expect(coordinator.bar.nowPlaying == nil && coordinator.engineStatus == .stopped)
        coordinator.warmUp()
        #expect(box.created == 1 && backend.volumes == [1])
    }

    @Test("Mientras se toca el teclado o el ratón, espera")
    func waitsForQuiet() async {
        var idle = 0.1
        let task = start(idleTime: { idle })
        await clock.advance(by: .seconds(2))
        // Ya ha contestado el permiso, y está mirando cada poco.
        #expect(await eventuallyOnMain { clock.pendingSleeps == 1 })
        await clock.advance(by: .seconds(20))
        #expect(box.created == 0)
        idle = 0.5
        await clock.advance(milliseconds: 300)
        await task.value
        #expect(box.created == 1)
    }

    @Test("Sin cuenta no arranca nada, y deja de mirar")
    func needsAnAccount() async {
        let task = start(isAllowed: { false })
        await clock.advance(by: .seconds(3))
        await task.value
        #expect(box.created == 0 && clock.pendingSleeps == 0)
    }

    @Test("Con la sesión cerrada en Presto ni se pregunta por el permiso")
    func needsASession() async {
        let permission = StuckPermission()
        let task = start(isAllowed: { permission.isAuthorized() }, isSignedOut: { true })
        await clock.advance(by: .seconds(3))
        await task.value
        #expect(box.created == 0 && permission.checks == (0, 0))
    }

    /// Si se preguntara en el hilo principal, ni el clic de aquí llegaría a atenderse.
    @Test("Mientras el sistema no dice si hay permiso no se arranca, y el primer clic funciona igual")
    func thePermissionDoesNotAnswer() async {
        let permission = StuckPermission()
        let task = start(isAllowed: { permission.isAuthorized() })
        await clock.advance(by: .seconds(3))
        #expect(await eventuallyOnMain { permission.checks == (0, 1) })
        await drain()
        #expect(box.created == 0)

        coordinator.mouseDown()
        #expect(coordinator.play(song, in: nil, routeName: "canción"))
        #expect(box.created == 1 && coordinator.bar.nowPlaying?.title == "1")
        #expect(await eventuallyOnMain { !backend.log.isEmpty }, "la orden ha llegado al reproductor")

        let volumes = backend.volumes
        permission.reply()
        await task.value
        #expect(box.created == 1 && backend.volumes == volumes, "contestar tarde no lo arranca otra vez")
        #expect(permission.checks == (0, 1))
    }

    @Test("Si el permiso tarda pero llega, se arranca entonces")
    func thePermissionAnswersLate() async {
        let permission = StuckPermission()
        let task = start(isAllowed: { permission.isAuthorized() })
        await clock.advance(by: .seconds(3))
        #expect(await eventuallyOnMain { permission.checks == (0, 1) })
        #expect(box.created == 0)
        permission.reply()
        await task.value
        #expect(box.created == 1)
    }

    @Test("Si ya ha arrancado por otra cosa, no hace nada")
    func alreadyStarted() async {
        let task = start(idleTime: { 0 })
        await clock.advance(by: .seconds(3))
        coordinator.prepare(song)
        await clock.advance(by: .seconds(3))
        await task.value
        #expect(box.created == 1)
    }

    @Test("Lo que hace cuando se tocó por última vez se sabe sin permisos")
    func systemIdleTime() {
        #expect(PlayerWarmUp.systemIdleTime() >= 0)
    }
}
