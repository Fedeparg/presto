import Foundation
import Testing
@testable import Engine
@testable import EngineTestSupport

/// El fundido entre canciones visto desde el motor, con el reproductor de mentira: qué se le pide
/// al sistema, cuándo y en qué orden. Que suene de verdad solo se puede comprobar oyéndolo.
@MainActor
@Suite("Fundido entre canciones")
struct CrossfadeEngineTests {
    let clock = ManualClock()
    let backend: FakeBackend
    let engine: PlayerEngine

    init() {
        backend = FakeBackend(clock: clock)
        engine = PlayerEngine(backend: backend, clock: clock.engineClock)
        // Aquí se mira la ventana recién acabada cada orden. Lo que esperan esos cambios, en `AudioServiceTests`.
        (engine.quietTime, engine.refill) = (.zero, QueueWindow.lookahead)
        engine.keepsQueue = false
    }

    private func until(_ condition: () -> Bool) async -> Bool {
        await clock.wait(until: condition)
        return condition()
    }

    /// Suena `id` y el sistema ya ha asimilado la cola: desde aquí un «siguiente» puede saltar
    /// dentro de la ventana. La espera es un mínimo, no un plazo.
    private func playing(_ id: String, window: String) async {
        #expect(await until { engine.status == .playing && engine.currentTrack?.id == id && backend.text == window }, "\(backend.text) \(backend.log)")
        await clock.finishOrder(of: engine)
        await clock.advance(by: PlayerEngine.queueSettleTime + .milliseconds(50))
    }

    private var queues: [String] { backend.log.filter { $0.hasPrefix("cola") } }
    private var requests: [String] { backend.log.filter { $0.hasPrefix("fundido") } }

    /// Lo que hay justo delante de cada cola nueva en lo que se le ha pedido al sistema.
    private var beforeEachQueue: [String?] {
        backend.log.indices.filter { backend.log[$0].hasPrefix("cola") }.map { $0 > 0 ? backend.log[$0 - 1] : nil }
    }

    // MARK: Apagado

    @Test("Apagado, que es como nace, no se llama a nada: ni al empezar, ni al saltar, ni al cambiar de cola")
    func offNeverTouchesThePlayer() async {
        #expect(engine.crossfade == nil)
        engine.play(tracks("ABCDE"))
        await playing("A", window: "[A]BC")
        engine.skipToNext()
        await playing("B", window: "A[B]CD")
        backend.reachEnd()
        await playing("C", window: "AB[C]DE")
        engine.play(tracks("XYZ"))
        await playing("X", window: "[X]YZ")
        #expect(queues == ["cola ABC", "cola XYZ"])
        #expect(backend.crossfades.isEmpty && requests.isEmpty)
    }

    @Test("Apagarlo sin haberlo encendido tampoco llama a nada")
    func turningOffWhatWasNeverOn() async {
        engine.crossfade = nil
        engine.crossfade = 0
        engine.play(tracks("AB"))
        await playing("A", window: "[A]B")
        #expect(backend.crossfades.isEmpty)
    }

    // MARK: Orden

    @Test("La transición se pide antes de asignar la cola")
    func transitionGoesBeforeTheQueue() async {
        engine.crossfade = 6
        engine.play(tracks("ABC"))
        await playing("A", window: "[A]BC")
        #expect(Array(backend.log.prefix(2)) == ["fundido 6", "cola ABC"], "\(backend.log)")
        #expect(backend.crossfades == [6])
    }

    @Test("Encendido, se repite antes de cada cola nueva: el servicio puede haberse reiniciado")
    func repeatedBeforeEveryQueue() async {
        engine.crossfade = 4
        engine.play(tracks("ABC"))
        await playing("A", window: "[A]BC")
        engine.play(tracks("VWXYZ"), startingAt: 3)
        await playing("Y", window: "X[Y]Z")
        #expect(queues == ["cola ABC", "cola XYZ"])
        #expect(beforeEachQueue == ["fundido 4", "fundido 4"], "\(backend.log)")
    }

    @Test("La canción preparada con el ratón encima, si es lo único cargado, también lleva el fundido por delante")
    func loneHoveredSong() async {
        engine.crossfade = 3
        engine.prepare(track("X"))
        #expect(await until { backend.log.contains("preparar") })
        #expect(backend.log == ["fundido 3", "cola X", "preparar"])
        engine.play(tracks("WXYZ"), startingAt: 1)
        #expect(await until { engine.status == .playing })
        #expect(queues == ["cola X"], "aprovecha la preparada: ya lleva el fundido")
    }

    @Test("Si el servicio se cierra, la cola que se rehace vuelve a llevarlo")
    func serviceRestart() async {
        engine.crossfade = 6
        engine.play(tracks("ABC"))
        await playing("A", window: "[A]BC")
        backend.crash()
        #expect(await until { engine.lastError == .serviceInterrupted })
        backend.clearLog()
        engine.resume()
        #expect(await until { engine.status == .playing && backend.text == "[A]BC" })
        #expect(Array(backend.log.prefix(2)) == ["fundido 6", "cola ABC"], "\(backend.log)")
    }

    // MARK: Límites

    @Test("Los segundos se acotan de 1 a 12; cero, negativo o sin sentido es apagado", arguments: [
        (-3.0, nil), (0.0, nil), (Double.nan, nil), (0.2, 1.0), (1.0, 1.0), (7.5, 7.5), (12.0, 12.0), (12.5, 12.0), (400.0, 12.0), (Double.infinity, 12.0),
    ] as [(Double, Double?)])
    func limits(asked: Double, expected: Double?) async {
        engine.crossfade = asked
        #expect(engine.crossfade == expected)
        #expect(CrossfadeControl.normalized(asked) == expected)
        engine.play(tracks("AB"))
        await playing("A", window: "[A]B")
        #expect(backend.crossfades == (expected.map { [$0] } ?? []), "al sistema solo le llega lo que admite")
    }

    @Test("Lo que admite el sistema es lo que ofrece el motor")
    func range() {
        #expect(PlayerEngine.crossfadeRange == 1...12)
        #expect(CrossfadeControl.normalized(nil) == nil)
    }

    // MARK: Función ausente

    @Test("Si el sistema no tiene la función, no se llama a nada y todo lo demás sigue igual")
    func missingFunction() async {
        backend.isCrossfadeAvailable = false
        engine.crossfade = 6
        engine.play(tracks("ABCDE"))
        await playing("A", window: "[A]BC")
        backend.clearLog()
        engine.skipToNext()
        await playing("B", window: "A[B]CD")
        #expect(backend.log.first == "siguiente" && queues.isEmpty, "sin nada que aplicar, «siguiente» sigue saltando: \(backend.log)")
        engine.crossfade = nil
        engine.play(tracks("XY"))
        await playing("X", window: "[X]Y")
        #expect(backend.crossfades.isEmpty)
    }

    // MARK: Cambiarlo con música sonando

    @Test("Encenderlo con música sonando no toca lo que suena: vale desde la siguiente orden que cambia de canción")
    func turningOnWhilePlaying() async {
        engine.play(tracks("ABCDEF"))
        await playing("A", window: "[A]BC")
        backend.clearLog()

        engine.crossfade = 6
        #expect(backend.log.isEmpty, "el cambio no le pide nada al sistema")
        #expect(engine.status == .playing && backend.isPlaying && backend.text == "[A]BC")

        // La lista sigue sola: la canción entra como antes, sin cola nueva.
        backend.reachEnd()
        await playing("B", window: "A[B]CD")
        #expect(queues.isEmpty && requests.isEmpty, "\(backend.log)")
        #expect(backend.isPlaying)

        // El usuario cambia de canción: esa orden lleva cola nueva, con el fundido por delante.
        backend.clearLog()
        engine.skipToNext()
        await playing("C", window: "B[C]DE")
        #expect(Array(backend.log.prefix(2)) == ["fundido 6", "cola BCDE"], "\(backend.log)")
        #expect(!backend.log.contains("siguiente"))

        // Ya aplicado, «siguiente» vuelve a saltar dentro de la ventana.
        backend.clearLog()
        engine.skipToNext()
        await playing("D", window: "BC[D]EF")
        #expect(backend.log.first == "siguiente" && queues.isEmpty && requests.isEmpty, "\(backend.log)")
    }

    /// Lo que mandan las teclas multimedia va directo al sistema, dentro de la cola que ya tiene. Rehacerla
    /// entonces cortaría lo que acaba de empezar, así que el cambio espera a la siguiente orden de Presto.
    @Test("Una tecla multimedia no aplica el cambio pendiente ni corta nada: lo aplica la siguiente orden de Presto")
    func mediaKeysDoNotApplyIt() async {
        engine.play(tracks("ABCDE"))
        await playing("A", window: "[A]BC")
        backend.clearLog()
        engine.crossfade = 6
        backend.externalMove(to: 1)
        await playing("B", window: "A[B]CD")
        #expect(queues.isEmpty && requests.isEmpty && backend.isPlaying, "\(backend.log)")
        engine.skipToNext()
        await playing("C", window: "B[C]DE")
        #expect(beforeEachQueue == ["fundido 6"], "\(backend.log)")
    }

    @Test("«Anterior» aplica el cambio pendiente solo si cambia de canción: si vuelve al principio, no; pausar y reanudar, tampoco")
    func ordersThatStayInTheSong() async {
        engine.play(tracks("ABCDE"), startingAt: 1)
        await playing("B", window: "A[B]CD")
        engine.crossfade = 6

        // Lleva más de tres segundos: es la misma canción, desde el principio.
        backend.setTime(30)
        backend.clearLog()
        engine.skipToPrevious()
        await playing("B", window: "A[B]CD")
        #expect(backend.log.contains("posición 0") && queues.isEmpty && requests.isEmpty, "\(backend.log)")

        engine.pause()
        #expect(await until { engine.status == .paused && !backend.isPlaying })
        backend.clearLog()
        engine.resume()
        await playing("B", window: "A[B]CD")
        #expect(queues.isEmpty && requests.isEmpty, "\(backend.log)")

        // Al principio de la canción, «anterior» sí va a la de antes, con cola nueva. En pausa la posición
        // de mentira no avanza: no depende de lo que tarde el Mac.
        engine.pause()
        #expect(await until { engine.status == .paused && !backend.isPlaying })
        backend.setTime(1)
        backend.clearLog()
        engine.skipToPrevious()
        #expect(await until { engine.currentTrack?.id == "A" && backend.text == "[A]BC" }, "\(backend.text) \(backend.log)")
        #expect(Array(backend.log.prefix(2)) == ["fundido 6", "cola ABC"], "\(backend.log)")
    }

    @Test("Cambiar la duración con música sonando: igual, en la siguiente orden que cambia de canción")
    func changingTheLengthWhilePlaying() async {
        engine.crossfade = 12
        engine.play(tracks("ABCDE"))
        await playing("A", window: "[A]BC")
        backend.clearLog()
        engine.crossfade = 3
        #expect(backend.log.isEmpty)
        engine.skip(to: engine.queue.upcoming[1].id)
        await playing("C", window: "B[C]DE")
        #expect(Array(backend.log.prefix(2)) == ["fundido 3", "cola BCDE"], "\(backend.log)")
        #expect(backend.crossfades == [12, 3])
    }

    @Test("Apagarlo con música sonando: se quita una vez, en la siguiente cola, y no se vuelve a llamar")
    func turningOffWhilePlaying() async {
        engine.crossfade = 6
        engine.play(tracks("ABCDE"))
        await playing("A", window: "[A]BC")
        backend.clearLog()

        engine.crossfade = nil
        #expect(backend.log.isEmpty && backend.isPlaying)
        engine.skipToNext()
        await playing("B", window: "A[B]CD")
        #expect(Array(backend.log.prefix(2)) == ["fundido no", "cola ABCD"], "\(backend.log)")

        backend.clearLog()
        engine.play(tracks("XYZ"))
        await playing("X", window: "[X]YZ")
        #expect(queues == ["cola XYZ"] && requests.isEmpty, "apagado y ya dicho, no se llama más: \(backend.log)")
        #expect(backend.crossfades == [6, nil])
    }

    @Test("Volver a poner lo que ya hay no es un cambio: «siguiente» sigue saltando")
    func sameValueIsNotAChange() async {
        engine.crossfade = 6
        engine.play(tracks("ABCDE"))
        await playing("A", window: "[A]BC")
        backend.clearLog()
        engine.crossfade = 6
        engine.crossfade = 2
        engine.crossfade = 6
        engine.skipToNext()
        await playing("B", window: "A[B]CD")
        #expect(backend.log.first == "siguiente" && queues.isEmpty && requests.isEmpty, "\(backend.log)")
    }

    @Test("Volver a pulsar la que suena, con un cambio pendiente, también lleva cola nueva")
    func replayingTheCurrentSong() async {
        engine.play(tracks("ABC"))
        await playing("A", window: "[A]BC")
        backend.clearLog()
        engine.crossfade = 6
        engine.play(tracks("ABC"))
        await playing("A", window: "[A]BC")
        #expect(Array(backend.log.prefix(2)) == ["fundido 6", "cola ABC"], "\(backend.log)")
    }

    @Test("Pulsar la siguiente de la lista, con un cambio pendiente, lleva cola nueva en vez de saltar")
    func clickingTheNextSong() async {
        engine.play(tracks("ABC"))
        await playing("A", window: "[A]BC")
        backend.clearLog()
        engine.crossfade = 6
        engine.play(tracks("ABC"), startingAt: 1)
        await playing("B", window: "A[B]C")
        #expect(Array(backend.log.prefix(2)) == ["fundido 6", "cola ABC"], "\(backend.log)")
    }

    @Test("Una canción preparada antes del cambio no se aprovecha: su cola no lleva el fundido")
    func loneHoveredSongFromBeforeTheChange() async {
        engine.prepare(track("X"))
        #expect(await until { backend.log.contains("preparar") })
        #expect(backend.log == ["cola X", "preparar"])
        backend.clearLog()
        engine.crossfade = 6
        engine.play(tracks("WXYZ"), startingAt: 1)
        await playing("X", window: "W[X]YZ")
        #expect(Array(backend.log.prefix(2)) == ["fundido 6", "cola WXYZ"], "\(backend.log)")
    }

    // MARK: La canción preparada y el final de la que suena

    /// Con fundido, la siguiente entra antes del final: una canción preparada con el ratón encima podría
    /// llegar a sonar sin que nadie la pulse. Parado, la posición de mentira no avanza y la cuenta es exacta.
    @Test("Con fundido se deja de preparar antes: a 23 s del final ya no, y sin fundido todavía sí", arguments: [nil, 12.0] as [Double?])
    func preparationKeepsClearOfTheOverlap(crossfade: Double?) async {
        engine.crossfade = crossfade
        engine.play([track("A", duration: 100), track("B")])
        await playing("A", window: "[A]B")
        engine.pause()
        #expect(await until { engine.status == .paused && !backend.isPlaying })
        await clock.advance(by: PlayerEngine.queueSettleTime + .milliseconds(50))

        backend.setTime(10)
        engine.prepare(track("X"))
        #expect(await until { backend.text == "[A]XB" }, "lejos del final se prepara, con fundido o sin él: \(backend.text)")

        backend.setTime(77)
        backend.clearLog()
        engine.prepare(track("Y"))
        // El primer cambio de la cola: esperar a que quede sin Y no vale, porque la preparada caduca sola.
        #expect(await until { backend.log.contains("editar") })
        #expect(backend.text == (crossfade == nil ? "[A]YB" : "[A]B"))
    }

    /// Lo mismo al arrastrar la barra: si va a caer donde la preparada podría entrar, se quita antes de mover nada.
    @Test("Al arrastrar a 23 s del final con fundido se quita antes la preparada; sin él, aún no hace falta", arguments: [nil, 12.0] as [Double?])
    func seekingKeepsClearOfTheOverlap(crossfade: Double?) async {
        engine.crossfade = crossfade
        engine.play([track("A", duration: 100), track("B")])
        await playing("A", window: "[A]B")
        engine.prepare(track("X"))
        #expect(await until { backend.text == "[A]XB" })
        await clock.advance(by: PlayerEngine.queueSettleTime + .milliseconds(50))
        engine.seek(to: 77)
        #expect(backend.text == (crossfade == nil ? "[A]XB" : "[A]B"), "nada más pedirlo: \(backend.log)")
    }

    // MARK: Arrastrar dentro del solape

    /// Con fundido la siguiente entra antes del final, así que el sistema puede cambiar de canción nada más
    /// recibir el salto, cuando aún no se ha visto sonar la de antes. Sin contar con ello, 12 s con la canción
    /// anterior en pantalla, un error y la música parada.
    @Test("Arrastrar la barra dentro del solape pasa a la siguiente, tarde lo que tarde el sistema en cambiar", arguments: [0, 15, 30, 150, 600, 1000])
    func seekingIntoTheOverlap(delay: Int) async {
        engine.crossfade = 6
        engine.play(tracks("ABC"))
        await playing("A", window: "[A]BC")
        backend.clearLog()
        engine.seek(to: 197.5)
        for _ in 0..<100 where !backend.log.contains("posición 197") { await clock.advance(milliseconds: 1) }
        await clock.advance(milliseconds: delay)
        backend.externalMove(to: 1)
        // Más de lo que dura el plazo de una orden.
        for wait in [Duration.seconds(1), .seconds(15)] {
            await clock.advance(by: wait)
            #expect(engine.currentTrack?.id == "B" && engine.status == .playing && engine.lastError == nil, "\(engine.status) \(engine.lastError as Any)")
        }
        #expect(backend.isPlaying && queues.isEmpty && !backend.log.contains("pausa"), "\(backend.log)")
    }

    /// Tras la última no hay solape: parada desde fuera a unos segundos del final, no ha acabado.
    @Test("En la última, pausar desde fuera cerca del final y volver al principio no acaba la lista")
    func pausingTheLastSongNearTheEnd() async {
        engine.crossfade = 6
        engine.play(tracks("AB"), startingAt: 1)
        await playing("B", window: "A[B]")
        engine.seek(to: 195)
        await clock.advance(milliseconds: 500)
        backend.pause()
        #expect(await until { engine.status == .paused })
        backend.setTime(0)
        engine.refreshPosition()
        await clock.advance(milliseconds: 100)
        #expect(engine.status == .paused && engine.currentTrack?.id == "B" && engine.position == 0)
    }

    @Test("Sin dar tiempo a comprobar que suena solo se queda el solape: antes, un salto se comprueba", arguments: [
        (nil, 197.0, true), (nil, 199.0, false), (6, 191.0, true), (6, 193.0, false), (12, 185.0, true), (12, 187.0, false),
    ] as [(Double?, Double, Bool)])
    func seekingBeforeTheOverlapIsConfirmed(crossfade: Double?, target: Double, isConfirmed: Bool) async {
        engine.crossfade = crossfade
        engine.play(tracks("ABC"))
        await playing("A", window: "[A]BC")
        engine.seek(to: target)
        await clock.advance(milliseconds: 100)
        #expect(engine.hasPendingOrder == isConfirmed)
        await clock.finishOrder(of: engine)
        #expect(engine.currentTrack?.id == "A" && engine.status == .playing && engine.lastError == nil)
    }
}

// MARK: - La función interna

/// Un reproductor de mentira con la misma función interna que el de Apple.
@MainActor
@objc(PrestoTestTransitionPlayer)
private final class TransitionPlayer: NSObject {
    static var created = 0
    static var calls: [String] = []
    static let instance = TransitionPlayer()

    static func reset() {
        created = 0
        calls = []
    }

    @objc static func applicationMusicPlayer() -> TransitionPlayer {
        created += 1
        return instance
    }

    @objc(setApplicationMusicPlayerTransitionType:withDuration:)
    func setTransition(_ type: Int, duration: Double) { Self.calls.append("\(type) \(duration)") }
}

/// La clase existe, pero Apple ha quitado la función.
@MainActor
@objc(PrestoTestPlayerWithoutTransition)
private final class PlayerWithoutTransition: NSObject {
    static var created = 0
    @objc static func applicationMusicPlayer() -> PlayerWithoutTransition {
        created += 1
        return PlayerWithoutTransition()
    }
}

/// La función existe con otros parámetros: llamarla como se conoce sería leer lo que no es.
@MainActor
@objc(PrestoTestPlayerWithOtherTransition)
private final class PlayerWithOtherTransition: NSObject {
    static var created = 0
    static var calls = 0
    @objc static func applicationMusicPlayer() -> PlayerWithOtherTransition {
        created += 1
        return PlayerWithOtherTransition()
    }

    @objc(setApplicationMusicPlayerTransitionType:withDuration:)
    func setTransition(_ type: Int, duration: Float) { Self.calls += 1 }
}

/// No tiene de dónde sacar el reproductor.
@MainActor
@objc(PrestoTestPlayerWithoutShared)
private final class PlayerWithoutShared: NSObject {
    @objc(setApplicationMusicPlayerTransitionType:withDuration:)
    func setTransition(_ type: Int, duration: Double) {}
}

@MainActor
@Suite("La función interna del fundido", .serialized)
struct CrossfadeControlTests {
    @Test("Saber si existe no crea el reproductor; se crea al pedir el primer fundido, una sola vez")
    func askingDoesNotCreateThePlayer() {
        TransitionPlayer.reset()
        #expect(CrossfadeControl.isAvailable(className: "PrestoTestTransitionPlayer"))
        let control = CrossfadeControl(className: "PrestoTestTransitionPlayer")
        #expect(control.isAvailable)
        #expect(TransitionPlayer.created == 0 && TransitionPlayer.calls.isEmpty)
        #expect(control.set(6))
        #expect(control.set(3))
        #expect(TransitionPlayer.created == 1)
    }

    @Test("Tipo 1 con los segundos, de 1 a 12; tipo 0 y duración 0 para quitarlo")
    func whatIsSent() {
        TransitionPlayer.reset()
        let control = CrossfadeControl(className: "PrestoTestTransitionPlayer")
        for seconds in [6, 1, 12, 0.3, 40, nil, 0, -2, .nan] as [Double?] { #expect(control.set(seconds)) }
        #expect(TransitionPlayer.calls == ["1 6.0", "1 1.0", "1 12.0", "1 1.0", "1 12.0", "0 0.0", "0 0.0", "0 0.0", "0 0.0"])
    }

    @Test("Sin la clase, sin la función, con otros parámetros o sin de dónde sacar el reproductor: no existe y no se llama a nada", arguments: [
        "PrestoTestNoSuchPlayer", "PrestoTestPlayerWithoutTransition", "PrestoTestPlayerWithOtherTransition", "PrestoTestPlayerWithoutShared", "NSObject", "",
    ])
    func unavailable(className: String) {
        PlayerWithoutTransition.created = 0
        PlayerWithOtherTransition.created = 0
        PlayerWithOtherTransition.calls = 0
        #expect(!CrossfadeControl.isAvailable(className: className))
        let control = CrossfadeControl(className: className)
        #expect(!control.isAvailable)
        #expect(!control.set(6))
        #expect(!control.set(nil))
        #expect(PlayerWithoutTransition.created == 0 && PlayerWithOtherTransition.created == 0 && PlayerWithOtherTransition.calls == 0)
    }

    /// No se afirma que exista: depende de la versión de macOS. Solo se miran los datos de la clase;
    /// el reproductor de verdad no se crea.
    @Test("En este sistema, el motor y el control dicen lo mismo sin crear el reproductor")
    func thisSystem() {
        let isAvailable = CrossfadeControl.isAvailable()
        #expect(PlayerEngine.isCrossfadeAvailable == isAvailable)
        #expect(CrossfadeControl().isAvailable == isAvailable)
        print("Fundido entre canciones en este sistema (\(ProcessInfo.processInfo.operatingSystemVersionString)): \(isAvailable ? "la función existe" : "la función no existe")")
    }
}
