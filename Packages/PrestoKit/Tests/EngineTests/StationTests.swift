import Foundation
import Testing
@testable import Engine
@testable import EngineTestSupport

/// Las emisoras de canciones, con un sistema de mentira que tarda en dar títulos y que puede negarse a pasar.
@MainActor
@Suite("Emisoras de canciones")
struct StationTests {
    private let clock = ManualClock()
    private let backend: FakeBackend
    private let engine: PlayerEngine

    init() {
        backend = FakeBackend(clock: clock)
        backend.radioSongs = radioSongs("ABCDEF")
        engine = PlayerEngine(backend: backend, clock: clock.engineClock)
    }

    private func settle(_ ms: Int = 500) async {
        await clock.finishOrder(of: engine)
        await clock.advance(milliseconds: ms)
    }

    private func start(_ station: PlayableTrack = radio()) async {
        engine.play([station])
        await settle()
        #expect(engine.status == .playing)
        backend.clearLog()
    }

    private var shown: String? { engine.stationEntry?.title }

    @Test func enseñaLaCanciónYPorDóndeVa() async {
        await start()
        #expect(shown == "A" && engine.stationHasSongs && engine.duration == 200)
        #expect(abs(engine.position - 0.5) < 0.1)
    }

    /// Ni otra cola ni ningún cambio en la que hay: solo el salto.
    @Test func siguienteSoloPideUnSalto() async {
        await start()
        await clock.advance(by: .seconds(20))
        engine.skipToNext()
        #expect(backend.log.first == "siguiente", "sale en la misma vuelta que el clic")
        #expect(shown == "B" && engine.position == 0)
        await settle(1000)
        #expect(backend.log == ["siguiente", "play"] && engine.status == .playing && shown == "B")
        #expect(engine.queue.text == "|ra.1|")
        #expect(engine.position > 0.5 && engine.position < 2 && engine.stationSkipFailures == 0)
    }

    @Test func seAdelantaAlSistemaSiYaSabeCuálViene() async {
        await start()
        backend.onOrder = { [clock] _ in try? await clock.sleep(for: .milliseconds(400)) }
        engine.skipToNext()
        #expect(shown == "B")
        await clock.advance(milliseconds: 200)
        #expect(shown == "B" && backend.radioIndex == 0 && engine.position == 0, "no vuelve a la de antes mientras el sistema llega")
        await clock.advance(milliseconds: 1000)
        #expect(shown == "B" && engine.status == .playing)
    }

    /// Saltar sin nada detrás acabaría la emisora: se espera a que Apple ponga la que viene.
    @Test func esperaALaQueViene() async {
        backend.radioNextDelay = .milliseconds(900)
        await start()
        engine.skipToNext()
        await clock.advance(milliseconds: 100)
        engine.skipToNext()
        #expect(shown == "B")
        await clock.advance(milliseconds: 500)
        #expect(backend.log.filter { $0 == "siguiente" }.count == 1, "la tercera aún no ha llegado")
        await clock.advance(by: .seconds(2))
        #expect(shown == "C" && engine.status == .playing && engine.stationSkipFailures == 0)
    }

    @Test func variosSaltosSeguidosCuentanTodos() async {
        await start()
        for _ in 0..<3 { engine.skipToNext() }
        await clock.advance(by: .seconds(1))
        #expect(shown == "D" && engine.status == .playing)
    }

    /// El título llega tarde: se queda el de antes, sin pasar por el nombre de la emisora.
    @Test func unTítuloQueLlegaTarde() async {
        backend.radioNameDelay = .milliseconds(800)
        await start()
        backend.moveRadio(by: 1)
        await clock.advance(milliseconds: 300)
        #expect(shown == "A" && engine.stationHasSongs)
        await clock.advance(milliseconds: 900)
        #expect(shown == "B")
    }

    @Test func siElTítuloNoLlegaNoSeQuedaElDeAntes() async {
        await start()
        backend.radioNameDelay = .seconds(60)
        backend.moveRadio(by: 1)
        await clock.advance(by: .seconds(5))
        #expect(shown == "Emisora" && engine.stationHasSongs && engine.duration == nil)
    }

    @Test func unSaltoRechazadoSeDiceYLaMúsicaSigue() async {
        await start()
        backend.radioRefusal = Refused()
        engine.skipToNext()
        await settle()
        #expect(engine.stationSkipFailures == 1 && engine.stationSkipError == .notSkipped)
        #expect(shown == "A" && engine.status == .playing && backend.isPlaying && engine.lastError == nil && engine.failureCount == 0)
        #expect(engine.position > 0.5)
        // Y se puede volver a intentar.
        backend.radioRefusal = nil
        engine.skipToNext()
        await settle()
        #expect(shown == "B" && engine.stationSkipFailures == 1)
    }

    @Test func unSaltoIgnoradoTambiénSeDice() async {
        await start()
        backend.ignoresJumps = true
        engine.skipToNext()
        await clock.advance(by: .seconds(6))
        #expect(engine.stationSkipFailures == 1 && shown == "A" && engine.status == .playing)
    }

    @Test func sinRedLoDice() async {
        await start()
        backend.radioRefusal = URLError(.notConnectedToInternet)
        engine.skipToNext()
        await settle()
        #expect(engine.stationSkipError == .offline)
    }

    @Test func elSaltoQueDejaEnPausaVuelveASonar() async {
        backend.radioPausesOnSkip = true
        await start()
        engine.skipToNext()
        await settle()
        #expect(engine.status == .playing && backend.isPlaying && shown == "B")
    }

    @Test func enPausaPasaSinSonar() async {
        await start()
        engine.pause()
        await settle()
        engine.skipToNext()
        await settle()
        #expect(shown == "B" && engine.status == .paused && !backend.isPlaying && engine.position == 0)
    }

    @Test func lasTeclasMultimediaSeRecogen() async {
        await start()
        backend.moveRadio(by: 1)
        await settle()
        #expect(shown == "B" && engine.position < 1 && backend.log.isEmpty)
    }

    @Test func moverseYVolverAlPrincipio() async {
        await start()
        engine.seek(to: 120)
        await settle()
        #expect(backend.log.first == "posición 120" && engine.position > 120 && engine.position < 122 && engine.status == .playing)
        engine.skipToPrevious()
        await settle()
        #expect(shown == "A" && engine.position < 2, "más allá de 3 segundos, al principio")
        engine.skipToNext()
        await settle()
        engine.skipToPrevious()
        await settle()
        #expect(shown == "A" && backend.log.contains("anterior"))
        #expect(!backend.log.contains { $0.hasPrefix("cola") || $0 == "editar" })
    }

    /// El salto de la emisora vuelve cuando ya suena otra cola: no la toca.
    @Test func otraColaAMedioSaltar() async {
        await start()
        backend.onOrder = { [clock] name in if name == "siguiente" { try? await clock.sleep(for: .seconds(2)) } }
        backend.radioRefusal = Refused()
        engine.skipToNext()
        engine.play(tracks("XYZ"))
        #expect(engine.stationEntry == nil && !engine.stationHasSongs)
        await settle(4000)
        #expect(engine.status == .playing && backend.isPlaying && engine.stationSkipFailures == 0 && backend.text.hasPrefix("[X]"))
    }

    @Test func enDirectoNoCambiaNada() async {
        await start(radio(isLive: true))
        #expect(engine.stationEntry == nil && !engine.stationHasSongs && engine.position == 0 && engine.duration == nil)
        engine.skipToNext()
        engine.skipToPrevious()
        engine.seek(to: 30)
        await settle()
        #expect(backend.log.isEmpty)
    }

    @Test func sinElDatoDecideLoQueSuena() async {
        await start(radio(isLive: nil))
        #expect(engine.stationHasSongs)
        backend.radioSongs = [StationEntry(id: "1", title: "Programa de la mañana")]
        await start(radio("ra.2", isLive: nil))
        await clock.advance(by: .seconds(3))
        #expect(!engine.stationHasSongs && engine.stationEntry?.title == "Programa de la mañana")
    }

    /// Con «repetir una» puesto de antes, la emisora no saldría de la primera.
    @Test func noHeredaRepetirUna() async {
        engine.setRepeatMode(.one)
        await start()
        #expect(!backend.repeatsCurrent)
    }

    @Test func laCarátulaDeLaWebSeHacePlantilla() throws {
        #expect(StationEntry.template(try #require(URL(string: "https://example.com/a/600x600bb.jpg"))) == "https://example.com/a/{w}x{h}bb.jpg")
        #expect(StationEntry.template(try #require(URL(string: "musicKit://artwork/a/600x600"))) == nil)
    }
}

/// Lo mismo con el servicio que borra la posición con cada orden, y que se queja de la entrada que se le da.
@MainActor
@Suite("Emisoras de canciones, con el servicio de audio")
struct StationServiceTests {
    private let clock = ManualClock()
    private let service: FakeService
    private let engine: PlayerEngine

    init() {
        service = FakeService(clock: clock)
        service.radioSongs = radioSongs("KLMN")
        engine = PlayerEngine(backend: service, clock: clock.engineClock)
    }

    private var queuesSent: Int { service.log.count { $0.hasPrefix("cola ra") } }

    /// La entrada inicial deja de ser la emisora en cuanto Apple pone la primera canción: eso es lo normal, no una queja.
    @Test(arguments: [false, true], [true, false]) func laEntradaInesperadaNoPoneOtraCola(isAfterSongs: Bool, canPlayWhileLoading: Bool) async {
        service.canPlayWhileLoading = canPlayWhileLoading
        if isAfterSongs {
            engine.play(tracks("AB"))
            await clock.advance(by: .seconds(6))
            service.clearLog()
        }
        service.mismatches = 1
        engine.play([radio()])
        await clock.advance(by: .seconds(6))
        #expect(queuesSent == 1 && service.isSounding && engine.status == .playing && engine.failureCount == 0)
        #expect(engine.stationEntry?.title == "K" && engine.stationHasSongs)

        service.clearLog()
        engine.skipToNext()
        #expect(engine.stationEntry?.title == "L")
        await clock.advance(by: .seconds(3))
        #expect(service.isSounding && engine.status == .playing && engine.stationEntry?.title == "L" && abs(engine.position - service.elapsed) < 0.1)
        if canPlayWhileLoading { #expect(queuesSent == 0, "la orden de sonar va suelta: la otra mandaría la cola entera") }
        #expect(service.hangs.isEmpty && service.aborts.isEmpty && service.editCount == 0)
    }

    @Test(arguments: [0, 1]) func unSaltoRechazadoNoPierdeLaPosición(mismatches: Int) async {
        service.mismatches = mismatches
        engine.play([radio()])
        await clock.advance(by: .seconds(40))
        service.refusesRadioSkips = true
        engine.skipToNext()
        await clock.advance(by: .seconds(2))
        #expect(engine.stationSkipFailures == 1 && engine.stationEntry?.title == "K" && engine.status == .playing && service.isSounding)
        #expect(service.elapsed > 30 && abs(engine.position - service.elapsed) < 0.2)
        engine.refreshPosition()
        await clock.advance(by: .seconds(5))
        #expect(abs(engine.position - service.elapsed) < 0.2)
    }

    /// Con otra emisora o una lista, lo de la anterior no se queda puesto ni se toca su cola antes de tiempo.
    @Test func deUnaEmisoraAUnaListaYAlRevés() async {
        engine.play([radio()])
        await clock.advance(by: .seconds(5))
        service.nextTime = .seconds(1)
        engine.skipToNext()
        engine.play(tracks("ABCDEF"))
        #expect(engine.stationEntry == nil)
        await clock.advance(by: .seconds(6))
        #expect(service.currentTitle?.title == "A" && service.isSounding && engine.status == .playing)
        engine.append(tracks("XYZ"))
        engine.play([radio("ra.2")])
        #expect(engine.stationEntry == nil)
        await clock.advance(by: .seconds(6))
        #expect(engine.stationHasSongs && service.isSounding && service.aborts.isEmpty && service.hangs.isEmpty)
    }
}
