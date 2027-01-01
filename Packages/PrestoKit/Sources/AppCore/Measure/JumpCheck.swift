// No existe en la compilación de publicación: ver docs/fases/fase-7-seguridad-binario.md.
#if !PRESTO_PUBLICA
import Engine
import Foundation
import PrestoUI

/// Los saltos y las pausas que se cruzan unos con otros, uno detrás de otro, y si cada uno acaba como tiene que acabar.
/// Es el paso `saltos` de `QueueCheck`: `Scripts/queue-check.sh --con-mi-cuenta saltos`.
///
/// Con cada caso se comprueba lo mismo: que el motor, la barra y el reproductor del sistema digan la misma canción, el mismo
/// estado y el mismo segundo, y que sean los que se han pedido. Todo lo que toca entra por el inicializador, así que
/// las pruebas lo recorren con un reproductor de mentira, bueno y averiado.
@MainActor
final class JumpCheck {
    struct Result: Codable, Equatable {
        var name: String
        /// Qué ha fallado. Vacío, bien.
        var problems: [String]
    }

    /// Lo que dice el reproductor del sistema. La canción, por su número en la prueba.
    struct System {
        var isPlaying: Bool
        var song: Int?
        var position: TimeInterval?
    }

    /// Lo que hace falta de fuera.
    struct World {
        var play: (Int) -> Void
        /// El número de la canción con ese título.
        var song: (String?) -> Int?
        var system: () -> System
        /// Como el Centro de Control: el motor no lo sabe.
        var pauseOutside: () -> Void
        /// Cuántos cambios de posición le han llegado al sistema.
        var movesSent: () -> Int
        var now: () -> ContinuousClock.Instant = { .now }
        var date: () -> Date = { .now }
        var sleep: (Duration) async -> Void = { try? await Task.sleep(for: $0) }
        /// Hay que parar ya: ha fallado la reproducción, y Apple limita cuántos dispositivos suenan a la vez.
        var mustStop: () -> Bool = { false }
    }

    /// Las canciones que hacen falta, con un minuto o más.
    nonisolated static let songs = 7
    /// Cada cuánto se repite una tecla pulsada.
    static let keyRepeat = Duration.milliseconds(80)

    private(set) var results: [Result] = []
    private let player: PlayerCoordinator
    private let world: World
    private var bar: PlayerBarModel { player.bar }
    private var duration: Double { bar.nowPlaying?.duration ?? 0 }
    private var problems: [String] = []

    init(player: PlayerCoordinator, world: World) { (self.player, self.world) = (player, world) }

    /// Las canciones van de la primera a la última, para que el historial se quede como estaba.
    func run() async {
        await check("Pulsar la primera canción y mover la barra antes de que suene") {
            world.play(0)
            await wait(300)
            let target = seek(to: 0.3)
            await expect(song: 0, at: target, playing: true)
        }
        await check("Pausar y mover la barra enseguida") {
            toggle()
            await wait(20)
            let target = seek(to: 0.5)
            await expect(song: 0, at: target, playing: false, within: 1.5)
            toggle()
            await expect(song: 0, at: target, playing: true)
        }
        await check("Pausar, «siguiente», mover y sonar") {
            toggle()
            await wait(50)
            bar.actions.next?()
            await wait(50)
            let target = seek(to: 0.4)
            await wait(50)
            toggle()
            await expect(song: 1, at: target, playing: true)
        }
        await check("«Anterior» pasados los tres segundos: vuelve al principio") {
            bar.actions.previous?()
            await expect(song: 1, at: 0, playing: true)
        }
        await check("«Anterior» en los tres primeros segundos: va a la de antes") {
            // Lo de antes acaba al segundo y pico de volver al principio.
            bar.actions.previous?()
            await expect(song: 0, at: 0, playing: true)
        }
        await check("«Siguiente» justo cuando la canción se acaba: no se salta una") {
            seek(to: 1 - 1.2 / max(duration, 2))
            let deadline = world.now() + .seconds(20)
            // El motor tarda unas centésimas en saber que el sistema ha pasado solo a la siguiente: hay que pulsar antes.
            while world.system().song == 0, world.now() < deadline, !world.mustStop() { await wait(5) }
            guard world.system().song == 1, world.song(player.engine?.currentTrack?.title) == 0 else {
                return problems.append("no se ha pulsado a tiempo: no se ha podido probar")
            }
            let asked = world.now()
            bar.actions.next?()
            // Si se la saltara, el motor lo arreglaría al segundo y medio: hay que mirar mientras.
            for _ in 0..<50 where problems.isEmpty {
                await wait(20)
                if let song = world.system().song, song != 1 { problems.append("el sistema se ha ido a la canción \(song)") }
            }
            await expect(song: 1, at: 0, playing: true, since: asked)
        }
        await check("Pulsar una canción, pausar mientras carga y mover la barra: no arranca sola") {
            world.play(0)
            await wait(500)
            toggle()
            await wait(300)
            let target = seek(to: 0.3)
            // Lo que tardaría en cargar y arrancar.
            await wait(3000)
            // El sitio lo recuerda el motor: el sistema puede no haberse movido.
            await expect(song: 0, at: target, playing: false, within: 0.5, system: false)
            toggle()
            await expect(song: 0, at: target, playing: true)
        }
        await check("«Siguiente» dos veces muy rápido y pausar") {
            bar.actions.next?()
            await wait(40)
            bar.actions.next?()
            await wait(20)
            toggle()
            // El sistema puede quedarse en la de antes, y callado: al reanudar va con una cola nueva.
            await expect(song: 2, at: 0, playing: false, system: false)
            toggle()
            await expect(song: 2, at: 0, playing: true)
        }
        await check("«Siguiente» y una fila lejana de la cola") {
            bar.actions.next?()
            await wait(40)
            guard let row = bar.queue.upcoming.first(where: { world.song($0.title) == 4 }) else { return problems.append("no está en la cola") }
            bar.actions.playEntry?(row.id)
            await expect(song: 4, at: 0, playing: true)
        }
        await check("Pausar dos veces, una desde fuera, y mover") {
            let position = shownPosition
            world.pauseOutside()
            toggle()
            await expect(song: 4, at: position, playing: false)
            // Otra vez en pausa: el servicio no tiene nada nuevo que contar, y el salto no puede quedarse esperándolo.
            world.pauseOutside()
            let target = seek(to: 0.3)
            await expect(song: 4, at: target, playing: false, within: 1.5)
            toggle()
            await expect(song: 4, at: target, playing: true)
        }
        await check("Flecha pulsada tres segundos y soltar") {
            let sent = world.movesSent(), count = 37
            var target = 0.0
            for step in 1...count {
                target = seek(to: 0.3 + 0.4 * Double(step) / Double(count))
                await wait(Self.keyRepeat)
            }
            let released = world.now()
            await barNeverStepsBack(for: 1.5)
            await expect(song: 4, at: target, playing: true, since: released)
            let moves = world.movesSent() - sent
            if moves != 2 { problems.append("al sistema le han llegado \(moves) saltos, y tenían que ser 2") }
        }
        await check("Flecha pulsada mientras se acaba la canción, y pausar") {
            // El primer salto sale en el acto y deja la canción a punto de acabar; los demás esperan a que se suelte la tecla.
            seek(to: 1 - 1.2 / max(duration, 2))
            await wait(Self.keyRepeat)
            var target = 0.0
            let deadline = world.now() + .seconds(20)
            while world.system().song == 4, world.now() < deadline, !world.mustStop() {
                target = seek(to: 0.5)
                await wait(Self.keyRepeat)
            }
            guard world.system().song != 4 else { return problems.append("la canción no se ha acabado: no se ha podido probar") }
            toggle()
            await expect(song: 4, at: target, playing: false)
            toggle()
            await expect(song: 4, at: target, playing: true)
        }
        // La de antes sigue sonando mientras carga la nueva. Al acabar de cargar, la orden de sonar surte efecto aunque se haya pausado.
        for (song, delay) in [(5, 10), (4, 100), (5, 300)] {
            await check("Con una sonando, pulsar otra y pausar a los \(delay) ms: no arranca sola") {
                world.play(song)
                await wait(delay)
                toggle()
                await staysSilent(for: 4)
                await expect(song: song, at: 0, playing: false, within: 0.5, system: false)
                toggle()
                await expect(song: song, at: 0, playing: true)
            }
        }
        await check("«Detener», con la canción cargando y sonando: se calla, vuelve al principio y deja la cola") {
            world.play(5)
            await wait(100)
            bar.actions.stop?()
            await staysSilent(for: 4)
            await expect(song: 5, at: 0, playing: false, within: 0.5, system: false)
            toggle()
            await expect(song: 5, at: 0, playing: true)
            await wait(2000)
            let (song, upcoming) = (player.engine?.queue.current?.id, bar.queue.upcoming.map(\.id))
            bar.actions.stop?()
            await expect(song: 5, at: 0, playing: false)
            if upcoming.isEmpty || player.engine?.queue.current?.id != song || bar.queue.upcoming.map(\.id) != upcoming { problems.append("la cola ha cambiado") }
        }
        await check("Pulsar una canción sin cargar y mover la barra antes de que suene") {
            world.play(6)
            await wait(300)
            let target = seek(to: 0.3)
            await expect(song: 6, at: target, playing: true)
        }
        if player.engineStatus == .playing || player.engineStatus == .loading { toggle() }
    }

    /// Lo que no puede salir en toda la pasada.
    /// - Parameters:
    ///   - events: los avisos del motor.
    ///   - calls: lo que se ha llamado del reproductor de MediaPlayer.
    static func overall(events: [String], calls: [PlayerTrace.Entry]) -> [Result] {
        [
            Result(name: "Se ve cuándo llega la posición", problems: events.filter { $0.contains("player.positionBlind") }),
            Result(name: "Nadie pregunta la posición al servicio", problems: calls.filter { $0.method.contains("(pregunta)") }.map { "\($0.count) veces, \(Int($0.maximum.rounded())) ms como mucho" }),
            Result(name: "El reproductor solo se toca en el hilo principal", problems: calls.filter { !$0.isMain }.map { "OTRO HILO: \($0.method), \($0.count) veces" }),
            // Sin nada apuntado, lo de arriba saldría bien sin haberlo mirado.
            Result(name: "Se han apuntado las llamadas al reproductor", problems: calls.contains { $0.method == "setCurrentPlaybackTime:" } ? [] : ["ninguna"]),
        ]
    }

    // MARK: Gestos

    private var shownPosition: Double { bar.nowPlaying?.elapsed(at: world.date()) ?? -1 }
    private func toggle() { bar.actions.togglePlayPause?() }
    private func wait(_ milliseconds: Int) async { await wait(.milliseconds(milliseconds)) }
    private func wait(_ duration: Duration) async { await world.sleep(duration) }

    /// Lo mismo que hace la barra al soltarla: enseña el sitio nuevo y luego lo pide. Devuelve el segundo.
    @discardableResult
    private func seek(to fraction: Double) -> Double {
        guard var now = bar.nowPlaying, let duration = now.duration, duration > 0 else {
            problems.append("la barra no enseña ninguna canción")
            return 0
        }
        (now.position, now.positionDate) = (fraction * duration, world.date())
        bar.nowPlaying = now
        bar.actions.seek?(fraction)
        return fraction * duration
    }

    // MARK: Comprobaciones

    private func check(_ name: String, _ body: () async -> Void) async {
        guard !world.mustStop() else { return results.append(Result(name: name, problems: ["no se ha llegado a probar"])) }
        problems = []
        await body()
        if world.mustStop() { problems.append("ha fallado la reproducción") }
        results.append(Result(name: name, problems: problems))
    }

    /// Espera a que se cumpla, y luego mira que siga así medio segundo. Si no, dice en qué se ha quedado.
    /// - Parameters:
    ///   - position: el segundo pedido. Sonando, se puede ir por delante lo que haya pasado desde `asked`.
    ///   - seconds: el plazo. Por defecto, el de cargar una canción.
    ///   - checksSystem: que el sistema esté también en esa canción y en ese segundo. Que suene o no se mira siempre.
    private func expect(song: Int, at position: Double, playing: Bool, within seconds: Double = 15, since asked: ContinuousClock.Instant? = nil, system checksSystem: Bool = true) async {
        let start = world.now()
        func mismatch() -> String? { self.mismatch(song, position, playing, since: asked ?? start, checksSystem: checksSystem) }
        var wrong = mismatch()
        while wrong != nil, world.now() - start < .milliseconds(Int(seconds * 1000)), !world.mustStop() {
            await wait(20)
            wrong = mismatch()
        }
        if wrong == nil {
            await wait(500)
            wrong = mismatch()
        }
        if let wrong { problems.append(wrong) }
    }

    private func mismatch(_ song: Int, _ position: Double, _ playing: Bool, since start: ContinuousClock.Instant, checksSystem: Bool) -> String? {
        let waited = world.now() - start
        let seconds = Double(waited.components.seconds) + Double(waited.components.attoseconds) / 1e18
        let system = world.system()
        let engine = player.engine
        // Un poco de margen: el salto que espera a que se suelte la tecla sigue por donde ha llegado la barra.
        let range = position - 0.5...position + 0.7 + (playing ? seconds : 0)
        func text(_ who: String, _ number: Int?, _ sounds: Bool, _ at: Double?) -> String {
            "\(who): canción \(number.map(String.init) ?? "-") \(sounds ? "sonando" : "en pausa") en \(at.map { String(format: "%.1f", $0) } ?? "?")"
        }
        let seen: [(String, Int?, Bool, Double?)] = [
            ("motor", world.song(engine?.currentTrack?.title), engine?.status == .playing, engine?.position),
            ("barra", world.song(bar.nowPlaying?.title), bar.nowPlaying.map { $0.isPlaying && !$0.isLoading } ?? false, shownPosition),
            ("sistema", checksSystem ? system.song : song, system.isPlaying, checksSystem ? system.position : position),
        ]
        let wrong = seen.filter { $0.1 != song || $0.2 != playing || $0.3.map(range.contains) != true }
        if wrong.isEmpty, engine?.hasPendingOrder == false, engine?.lastError == nil { return nil }
        let what = wrong.isEmpty ? engine?.lastError.map { "\($0)" } ?? "la orden no acaba" : wrong.map(text).joined(separator: "; ")
        return "se esperaba la canción \(song) \(playing ? "sonando" : "en pausa") en \(String(format: "%.1f", position)). \(what)"
    }

    /// Recién pausada, ni la barra dice que suena ni, pasado el segundo que puede tardar en callarse la de antes, se queda
    /// sonando. Al acabar de cargar sí puede oírse un instante: la orden de sonar surte efecto, y se calla al volver.
    private func staysSilent(for seconds: Double) async {
        let start = world.now(), count = problems.count
        var soundsSince: ContinuousClock.Instant?
        while world.now() - start < .milliseconds(Int(seconds * 1000)), problems.count == count, !world.mustStop() {
            await wait(20)
            let now = world.now()
            if bar.nowPlaying?.isPlaying == true { problems.append("la barra dice que suena, \(now - start) después de pausar") }
            soundsSince = now - start > .seconds(1) && world.system().isPlaying ? soundsSince ?? now : nil
            if let soundsSince, now - soundsSince > PauseWatch.ownTime { problems.append("sigue sonando \(now - start) después de pausar") }
        }
    }

    /// Mientras suena, lo que enseña la barra solo va hacia delante. Una corrección de una décima no se ve.
    private func barNeverStepsBack(for seconds: Double) async {
        var last = shownPosition, worst = 0.0
        for _ in 0..<Int(seconds * 50) {
            await wait(20)
            worst = max(worst, last - shownPosition)
            last = shownPosition
        }
        if worst > 0.15 { problems.append(String(format: "la barra ha dado un paso atrás de %.2f s", worst)) }
    }
}
#endif
