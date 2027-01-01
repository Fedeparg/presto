// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import Foundation
import Store
import Testing

@testable import AppCore
@testable import Engine
@testable import EngineTestSupport
@testable import PrestoUI

/// La pasada con música de `Scripts/queue-check.sh … saltos`, con el reproductor de mentira: sale bien con el motor como
/// está, y dice qué falla cuando algo está averiado. Si no lo dijera, que saliera bien con la app no querría decir nada.
@MainActor
@Suite("La prueba de los saltos cruzados")
struct JumpCheckTests {
    private let clock = ManualClock()
    private let service: FakeService
    private let player: PlayerCoordinator
    private let rows = (0..<JumpCheck.songs).map { TrackRow(id: "\($0)", title: "Título \($0)", artist: "Artista", durationMs: 200_000 + $0 * 1000) }

    init() {
        service = FakeService(clock: clock)
        player = PlayerCoordinatorTests.makeCoordinator(backend: service, store: .inMemory(), box: .init(), clock: clock)
    }

    /// Recorre la prueba entera adelantando el reloj. Devuelve los casos que salen mal.
    @discardableResult
    private func run(breaking: ((FakeService) -> Void)? = nil, atCase index: Int = 0) async -> [JumpCheck.Result] {
        let (clock, service, player, rows) = (clock, service, player, rows)
        var breakIfDue: () -> Void = {}
        let check = JumpCheck(player: player, world: .init(
            // Aquí también, que la cola sale al milisegundo.
            play: { breakIfDue(); player.play(rows[$0], in: .tracks(title: "", rows), routeName: "prueba") },
            song: { title in rows.firstIndex { $0.title == title } },
            system: {
                .init(isPlaying: service.isPlaying, song: rows.firstIndex { $0.title == service.currentTitle?.title }, position: service.isPositionKnown ? service.elapsed : nil)
            },
            pauseOutside: { service.sendPause() }, movesSent: { service.log.count { $0.hasPrefix("mover") } },
            now: { clock.now }, date: { clock.date }, sleep: { try? await clock.sleep(for: $0) }
        ))
        var isDone = false, isBroken = false
        breakIfDue = {
            guard !isBroken, check.results.count >= index else { return }
            breaking?(service)
            isBroken = true
        }
        Task {
            await check.run()
            isDone = true
        }
        while !isDone {
            breakIfDue()
            service.endSongIfDue()
            await clock.advance(milliseconds: 10)
        }
        #expect(check.results.count == 17 && service.hangs.isEmpty)
        return check.results.filter { !$0.problems.isEmpty }
    }

    @Test("Con el motor como está, sale bien, y dura lo que dice el documento")
    func everythingIsRight() async {
        let start = clock.now
        let wrong = await run()
        #expect(wrong == [], "\(wrong.map { [$0.name] + $0.problems })")
        #expect(!service.isSounding, "no se queda sonando")
        let seconds = (clock.now - start).components.seconds
        #expect((40...100).contains(seconds), "\(seconds) s")
    }

    @Test("Ve que el sistema no hace caso a los saltos")
    func ignoredSeeks() async {
        let wrong = await run { $0.ignoresSeeks = true }
        #expect(wrong.contains { $0.name.hasPrefix("Pausar y mover") && $0.problems.contains { $0.contains("sistema") } })
    }

    @Test("Ve que no se ha pausado")
    func ignoredPauses() async {
        #expect(await run { $0.ignoresPauses = true }.contains { $0.name.hasPrefix("«Siguiente» dos veces") })
    }

    @Test("Ve que suena otra canción")
    func anotherSong() async {
        #expect(await run(breaking: { $0.startsAtNext = true }, atCase: 16).contains { $0.problems.contains { $0.contains("sistema: canción") } })
    }

    @Test("Ve que un salto en pausa se queda esperando a un servicio callado")
    func silence() async {
        #expect(await run(breaking: { $0.isSilent = true }, atCase: 9).contains { $0.name.hasPrefix("Pausar dos veces") })
    }

    @Test("Lo que no puede salir en toda la pasada")
    func overall() {
        let seek = PlayerTrace.Entry(method: "setCurrentPlaybackTime:", isMain: true, count: 3)
        #expect(JumpCheck.overall(events: ["player.seek salto"], calls: [seek]).filter { !$0.problems.isEmpty } == [])
        let asked = PlayerTrace.Entry(method: "currentPlaybackTime (pregunta)", isMain: true, count: 1), other = PlayerTrace.Entry(method: "play", isMain: false, count: 1)
        #expect(JumpCheck.overall(events: ["player.positionBlind  0.0 ms"], calls: [asked, other]).filter { $0.problems.isEmpty } == [])
    }

    /// Lo que se lee al acabar: `Scripts/queue_report.py`.
    @Test("El guion acaba con error si algún caso sale mal o la pasada no llega al final")
    func report() async throws {
        func outcome(_ cases: [JumpCheck.Result]?, steps: [QueueCheck.Report.Mark] = [.init(at: 0, what: "play:0")]) async throws -> (status: Int32, output: String) {
            var report = QueueCheck.Report()
            report.cases = cases
            report.steps = steps
            report.notes = ["Sin acceso"]
            let file = FileManager.default.temporaryDirectory.appending(path: "presto-saltos-\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: file) }
            try JSONEncoder().encode(report).write(to: file)
            return try await runTool("/usr/bin/python3", [DistributionScriptTests.repository.appending(path: "Scripts/queue_report.py").path, file.path])
        }
        let right = try await outcome([.init(name: "Uno", problems: [])])
        #expect(right.status == 0 && right.output.contains("BIEN  Uno"))
        let wrong = try await outcome([.init(name: "Uno", problems: []), .init(name: "Dos", problems: ["se esperaba otra cosa"])])
        #expect(wrong.status != 0 && wrong.output.contains("MAL   Dos") && wrong.output.contains("se esperaba otra cosa"))
        #expect(try await outcome([]).status != 0)
        #expect(try await outcome(nil).status == 0)
        let unstarted = try await outcome(nil, steps: [])
        #expect(unstarted.status != 0 && unstarted.output.contains("no ha llegado a empezar. Sin acceso"))
    }
}
#endif
