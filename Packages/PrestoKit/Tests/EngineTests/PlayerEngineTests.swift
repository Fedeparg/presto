import Foundation
import Metrics
import Testing
@testable import Engine
@testable import EngineTestSupport

@MainActor
@Suite("Motor")
struct PlayerEngineTests {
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

    /// Deja pasar la orden en curso, los avisos agrupados y la espera entre ediciones de la cola.
    private func settle(_ ms: Int = 500) async {
        await clock.finishOrder(of: engine)
        await clock.advance(milliseconds: ms)
    }

    @Test func reproducirDaSoloUnaVentana() async {
        engine.play(tracks("ABCDEFGH"), startingAt: 3)
        #expect(engine.status == .loading)
        #expect(engine.position == 0)
        await settle()
        #expect(engine.status == .playing)
        #expect(backend.log.first == "cola CDEF")
        #expect(backend.text == "C[D]EF")
        #expect(engine.queue.text == "ABC|D|EFGH")
        #expect(Metrics.recent.contains { $0.name == "player.timeToSound" })
    }

    @Test func finNaturalAvanzaYAlargaLaVentana() async {
        engine.play(tracks("ABCDE"))
        await settle()
        backend.reachEnd()
        await settle()
        #expect(engine.queue.text == "A|B|CDE")
        #expect(engine.queue.history.ids == "A")
        #expect(backend.text == "A[B]CD")
        #expect(engine.status == .playing)
    }

    @Test(arguments: ["A", "AB"]) func alAcabarseLaListaSePara(ids: String) async {
        engine.play(tracks(ids), startingAt: ids.count - 1)
        await settle()
        backend.reachEnd()
        await settle(100)
        #expect(engine.status == .stopped)
        #expect(engine.currentTrack == nil)
        engine.togglePlayPause()
        await settle()
        #expect(engine.currentTrack?.id == "A", "vuelve a empezar la lista")
        #expect(engine.status == .playing)
    }

    @Test func siguienteUsaLaVentana() async {
        engine.play(tracks("ABCDE"))
        await settle()
        backend.clearLog()
        engine.skipToNext()
        await settle()
        #expect(backend.log.first == "siguiente")
        #expect(!backend.log.contains { $0.hasPrefix("cola") })
        #expect(backend.text == "A[B]CD")
    }

    @Test func siguienteVariasVecesSeguidas() async {
        engine.play(tracks("ABCDEFG"))
        await settle()
        for _ in 0..<5 { engine.skipToNext() }
        await settle()
        #expect(engine.currentTrack?.id == "F")
        #expect(backend.text == "E[F]G")
        #expect(engine.status == .playing)
    }

    @Test func anteriorVuelveAlPrincipioOALaAnterior() async {
        engine.play(tracks("ABC"), startingAt: 1)
        await settle()
        backend.setTime(50)
        engine.skipToPrevious()
        #expect(engine.currentTrack?.id == "B")
        await settle()
        #expect(engine.position < 3)
        engine.skipToPrevious()
        await settle()
        #expect(engine.currentTrack?.id == "A")
        #expect(backend.text == "[A]BC")
    }

    @Test func saltoQueElServicioIgnoraSeRehace() async {
        engine.play(tracks("ABC"))
        await settle()
        backend.ignoresJumps = true
        engine.skipToNext()
        await settle()
        #expect(backend.log.contains("cola ABC"))
        #expect(engine.status == .playing)
        #expect(engine.currentTrack?.id == "B")
    }

    @Test func pausarYReanudar() async {
        engine.play(tracks("AB"))
        await settle()
        engine.pause()
        #expect(engine.status == .paused)
        await settle(100)
        #expect(engine.status == .paused)
        engine.togglePlayPause()
        await settle()
        #expect(engine.status == .playing)
        #expect(engine.position > 0.8)
    }

    @Test func pausarMientrasCargaNoArranca() async {
        backend.loadDelay = .milliseconds(200)
        engine.play(tracks("AB"))
        await clock.advance(milliseconds: 50)
        engine.pause()
        await settle(400)
        #expect(engine.status == .paused)
        #expect(!backend.isPlaying)
    }

    @Test func siguienteEnPausaSigueEnPausa() async {
        engine.play(tracks("ABC"))
        await settle()
        engine.pause()
        await settle()
        engine.skipToNext()
        await settle()
        #expect(engine.currentTrack?.id == "B")
        #expect(engine.status == .paused)
        #expect(backend.text.contains("[B]"))
    }

    // MARK: Preparar

    @Test func prepararSinNadaCargado() async {
        engine.prepare(track("X"))
        await settle(300)
        #expect(backend.log == ["cola X", "preparar"])
        #expect(engine.queue.isEmpty)
        #expect(engine.status == .stopped)
        engine.play(tracks("WXYZ"), startingAt: 1)
        await settle()
        #expect(!backend.log.dropFirst(2).contains { $0.hasPrefix("cola") }, "aprovecha la preparada")
        #expect(backend.text == "[X]YZ")
        #expect(engine.queue.text == "W|X|YZ")
        engine.skipToPrevious()
        await settle()
        #expect(backend.text == "[W]XY")
    }

    @Test func prepararVariasSeguidasSoloPreparaLaUltima() async {
        for id in "MNOP" {
            engine.prepare(track(String(id)))
            await clock.advance(milliseconds: 20)
        }
        await settle(300)
        #expect(backend.log == ["cola P", "preparar"])
    }

    @Test func prepararMientrasSuenaNoCambiaLaColaVisible() async {
        engine.play(tracks("ABC"))
        await settle()
        engine.prepare(track("X"))
        await settle()
        #expect(backend.text == "[A]XBC")
        #expect(engine.queue.text == "|A|BC")
        backend.clearLog()
        engine.play(tracks("WXYZ"), startingAt: 1)
        await settle()
        #expect(backend.log.first == "siguiente")
        #expect(backend.text == "AW[X]YZ")
        #expect(engine.queue.text == "W|X|YZ")
    }

    @Test func cancelarLaPreparadaDejaLaVentanaComoEstaba() async {
        engine.play(tracks("ABC"))
        await settle()
        engine.prepare(track("X"))
        await settle()
        engine.cancelPreparation()
        await settle()
        #expect(backend.text == "[A]BC")
    }

    @Test func noPreparaCercaDelFinal() async {
        engine.play([track("A", duration: 100), track("B")])
        await settle()
        backend.setTime(90)
        engine.prepare(track("X"))
        await settle()
        #expect(backend.text == "[A]B")
    }

    @Test func siguienteConUnaPreparadaVaALaDeVerdad() async {
        engine.play(tracks("ABC"))
        await settle()
        engine.prepare(track("X"))
        await settle()
        engine.skipToNext()
        await settle()
        #expect(engine.currentTrack?.id == "B")
        #expect(backend.currentTitle?.title == "B")
    }

    /// Una tecla multimedia no sabe que la siguiente entrada es la preparada.
    @Test func siEntraSolaLaPreparadaSeCorrige() async {
        engine.play(tracks("ABC"))
        await settle()
        engine.prepare(track("X"))
        await settle()
        backend.externalMove(to: 1)
        await clock.advance(milliseconds: 100)
        await settle()
        #expect(engine.currentTrack?.id == "B")
        #expect(backend.currentTitle?.title == "B")
    }

    @Test func clicJustoTrasPrepararEsperaYSalta() async {
        engine.play(tracks("ABC"))
        await settle()
        engine.prepare(track("X"))
        await clock.advance(milliseconds: 200)
        backend.hasConfirmedQueue = false
        backend.clearLog()
        engine.play([track("X")])
        await clock.advance(milliseconds: 50)
        #expect(backend.log.isEmpty, "saltar antes de que el servicio asimile el cambio falla")
        await settle()
        #expect(backend.log.first == "siguiente")
        #expect(engine.currentTrack?.id == "X")
    }

    // MARK: Cola

    @Test func editarLaColaSeRefleja() async throws {
        engine.play(tracks("ABCD"))
        await settle()
        engine.playNext(tracks("X"))
        engine.append(tracks("Y"))
        await settle()
        #expect(backend.text == "[A]XB")
        engine.remove(try #require(engine.queue.upcoming.first).id)
        try #require(engine.queue.upcoming.count == 4)
        engine.moveUpcoming(engine.queue.upcoming[2].id, to: 0)
        await settle()
        #expect(backend.text == "[A]DB")
        engine.clearUpcoming()
        await settle()
        #expect(backend.text == "[A]")
    }

    @Test func saltarAUnaFilaLejana() async throws {
        engine.play(tracks("ABCDEFGH"))
        await settle()
        try #require(engine.queue.upcoming.count == 7)
        engine.skip(to: engine.queue.upcoming[4].id)
        await settle()
        #expect(engine.queue.text == "ABCDE|F|GH")
        #expect(backend.text == "E[F]GH")
    }

    @Test func aleatorioYRepeticion() async throws {
        engine.play(tracks("ABCD"))
        await settle()
        engine.setShuffled(true)
        await settle()
        #expect(backend.text == "[A]" + engine.queue.next(2).ids)
        engine.setShuffled(false)
        engine.setRepeatMode(.one)
        await settle()
        #expect(backend.repeatsCurrent)
        #expect(backend.text == "[A]BC")
        engine.setRepeatMode(.all)
        try #require(engine.queue.upcoming.count == 3)
        engine.skip(to: engine.queue.upcoming[2].id)
        await settle()
        #expect(backend.text == "C[D]AB")
        backend.reachEnd()
        await settle()
        #expect(engine.queue.text == "|A|BCD")
    }

    @Test func controlesExternos() async {
        engine.play(tracks("ABC"))
        await settle()
        backend.externalMove(to: 1)
        await settle()
        #expect(engine.currentTrack?.id == "B")
        backend.externalMove(to: 0)
        await settle()
        #expect(engine.currentTrack?.id == "A")
        backend.pause()
        await settle(100)
        #expect(engine.status == .paused)
    }

    /// Al final de la lista el sistema también se para: solo cuenta como final si vuelve al segundo 0.
    @Test func pausaExternaEnLaUltimaNoAcabaLaLista() async {
        engine.play(tracks("AB"), startingAt: 1)
        await settle()
        backend.setTime(30)
        backend.pause()
        await settle()
        #expect(engine.status == .paused)
        #expect(engine.currentTrack?.id == "B")
        #expect(engine.position == 30)
    }

    /// Elegir la preparada deja detrás, en el sistema, lo que sonaba de la otra lista.
    @Test func volverDesdeFueraALaListaDeAntesNoDesencajaLaCola() async {
        engine.play(tracks("ABC"))
        await settle()
        engine.prepare(track("X"))
        await settle()
        engine.play(tracks("WXY"), startingAt: 1)
        await settle()
        #expect(backend.text == "AW[X]Y")
        backend.externalMove(to: 0)
        await settle()
        #expect(engine.queue.text == "W|X|Y")
        #expect(backend.currentTitle?.title == "X", "suena lo que se enseña")
        #expect(engine.status == .playing)
    }

    /// Pulsar otra vez lo que ya suena rebobina, sin cola nueva.
    @Test func pulsarLaQueSuenaVuelveAlPrincipio() async {
        engine.play(tracks("ABC"), startingAt: 1)
        await settle()
        backend.setTime(90)
        backend.clearLog()
        engine.play(tracks("ABC"), startingAt: 1)
        #expect(engine.position == 0)
        await settle()
        #expect(backend.log.first == "posición 0")
        #expect(!backend.log.contains { $0.hasPrefix("cola") })
        #expect(engine.position < 3)
        #expect(engine.queue.text == "A|B|C")
    }

    /// Mientras el sistema no aclara dónde está se reintenta, pero no para siempre.
    @Test func siLaColaDelSistemaNoCuadraSeDejaDeInsistir() async {
        engine.play(tracks("ABC"))
        await settle(2000)
        backend.currentIndex = 1
        backend.clearLog()
        engine.append(tracks("D"))
        engine.playNext(tracks("E"))
        await clock.advance(by: .seconds(4))
        #expect(clock.pendingSleeps == 1, "sigue intentándolo")
        await clock.advance(by: .seconds(4))
        #expect(clock.pendingSleeps == 0, "se ha rendido")
        #expect(backend.log.isEmpty)
        engine.skipToNext()
        await settle()
        #expect(backend.currentTitle?.title == "E", "la siguiente orden lo arregla con una cola nueva")
        #expect(engine.lastError == nil)
    }

    // MARK: Emisoras

    // MARK: Reproducción automática

    /// Las canciones añadidas entran en la cola del sistema como cualquier otra: pasa a ellas solo.
    @Test func lasAñadidasSuenanSinCortes() async {
        engine.play(tracks("A"))
        await settle(2000)
        backend.clearLog()
        engine.appendAutoplay(tracks("XY") + [station])
        #expect(engine.queue.text == "|A|XY" && engine.queue.autoplayCount == 2, "una emisora no entra nunca")
        await settle(2000)
        #expect(backend.text == "[A]XY" && !backend.log.contains { $0.hasPrefix("cola") })
        backend.reachEnd()
        await settle()
        #expect(engine.queue.text == "A|X|Y" && engine.status == .playing && backend.isPlaying)
        engine.skipToPrevious()
        await settle()
        #expect(engine.queue.text == "|A|XY" && engine.status == .playing)
        #expect(engine.removeAutoplay().map(\.id) == ["X", "Y"])
        await settle(2000)
        #expect(backend.text == "[A]" && backend.isPlaying)
        backend.reachEnd()
        await settle()
        #expect(engine.status == .stopped)
    }

    @Test func añadidasConLaListaAcabadaSuenanAlReanudar() async {
        engine.play(tracks("A"))
        await settle()
        backend.reachEnd()
        await settle()
        engine.appendAutoplay(tracks("X"))
        engine.resume()
        await settle()
        #expect(engine.queue.text == "A|X|" && backend.isPlaying)
    }

    private let station = PlayableTrack(id: "ra.1", kind: .station, playParams: .init(id: "ra.1", kind: "radioStation"), title: "Emisora")

    @Test func emisora() async {
        engine.play([station])
        await settle()
        #expect(engine.status == .playing)
        #expect(engine.stationNowPlaying == "Emisora")
        #expect(engine.position == 0)
        backend.clearLog()
        engine.seek(to: 30)
        engine.prepare(track("X"))
        await settle()
        #expect(backend.log.isEmpty, "ni saltar dentro ni preparar nada: cortaría la emisora")
        backend.pause()
        await settle()
        #expect(engine.status == .paused)
        engine.resume()
        await settle()
        #expect(engine.status == .playing)
        engine.play(tracks("AB"))
        #expect(engine.stationNowPlaying == nil)
        await settle()
        #expect(backend.text == "[A]B")
        #expect(engine.position > 0)
    }

    // MARK: Volumen y errores

    @Test func elVolumenSeAcotaYSeReaplica() async {
        engine.volume = 3
        #expect(engine.volume == 1)
        engine.volume = 0.25
        engine.play(tracks("A"))
        await settle(50)
        #expect(backend.volumes.last == 0.25)
        #expect(backend.volumes.allSatisfy { $0 <= 1 })
    }

    @Test func pistaNoReproducible() {
        engine.play([PlayableTrack(id: "1", kind: .song, playParams: nil, title: "Gris")])
        #expect(engine.lastError == .notPlayable(title: "Gris"))
        #expect(engine.status == .stopped)
        #expect(backend.log == ["pausa"])
    }

    @Test func lasNoReproduciblesSeSaltan() {
        let gris = PlayableTrack(id: "1", kind: .song, playParams: nil, title: "Gris")
        engine.play([gris, track("A"), gris, track("B")], startingAt: 1)
        #expect(engine.queue.text == "|A|B")
    }

    @Test func erroresTipados() async {
        backend.playError = NSError(domain: PlayerError.playerDomain, code: 6)
        engine.play(tracks("A"))
        await settle(50)
        #expect(engine.lastError == .notLoaded(title: "A"))
        #expect(engine.status == .paused)
        backend.problem = .noSubscription
        engine.play(tracks("A"))
        await settle(50)
        #expect(engine.lastError == .noSubscription)
        backend.playError = nil
        engine.play(tracks("A"))
        #expect(engine.lastError == nil)
        await settle(50)
        #expect(engine.status == .playing)
    }

    /// Lo que le salía al dueño: el sistema contesta con un error a una canción que sí está cargando. Pedida otra vez, suena.
    @Test(arguments: [0.0, 60]) func siElSistemaNoReconoceLaPedidaSePideOtraVez(start: Double) async {
        engine.play(tracks("AB"))
        await settle()
        if start > 0 {
            engine.pause()
            backend.crash()
            await settle()
            engine.seek(to: start)
        }
        backend.clearLog()
        backend.mismatches = 1
        if start > 0 { engine.resume() } else { engine.play(tracks("CD")) }
        await clock.advance(milliseconds: 200)
        #expect(engine.status == .loading && engine.failureCount == 0, "mientras tanto sigue cargando")
        await settle()
        #expect(engine.status == .playing && engine.lastError == nil && engine.failureCount == 0)
        #expect(backend.log.count { $0.hasPrefix("cola") } == 2)
        #expect(engine.position >= start && engine.position < start + 3)
    }

    /// Nunca un bucle: si tampoco va a la segunda, se dice.
    @Test func soloSePideOtraVezUna() async {
        backend.mismatches = .max
        engine.play(tracks("AB"))
        await settle(5000)
        #expect(engine.lastError == .notPrepared(title: "A") && engine.failureCount == 1 && engine.status == .paused)
        #expect(backend.log.count { $0.hasPrefix("cola") } == 2)
        #expect(clock.pendingSleeps == 0)
    }

    /// El que puede ser la cuenta sonando en otro dispositivo no se repite ni una vez.
    @Test func elLimiteDeDispositivosNoSeRepite() async {
        for error in [NSError(domain: "ICStoreServerError", code: 3062), NSError(domain: PlayerError.playerDomain, code: 6, userInfo: [NSDebugDescriptionErrorKey: "Failed to prepare to play"])] {
            backend.playError = error
            backend.clearLog()
            engine.play(tracks("AB"))
            await settle(5000)
            #expect(engine.lastError == (error.code == 3062 ? .deviceLimit : .notLoaded(title: "A")))
            #expect(backend.log.count { $0.hasPrefix("cola") } == 1)
        }
    }

    /// Antes y después de que el sistema se queje de la canción.
    @Test(arguments: [50, 300]) func laRepeticionVaAlSitioPedidoMientrasCargaba(after: Int) async {
        backend.loadDelay = .milliseconds(200)
        backend.mismatches = 1
        engine.play(tracks("AB"))
        await clock.advance(milliseconds: after)
        engine.seek(to: 60)
        #expect(engine.position == 60 && engine.status == .loading)
        await settle(3000)
        #expect(engine.status == .playing && engine.failureCount == 0 && engine.position > 60 && backend.isPlaying)
        #expect(queuesSent == 2 && backend.log.filter { $0.hasPrefix("posición") } == ["posición 60"])
    }

    /// La repetición es de la orden: si entretanto se pide otra cosa, o se pausa, no vuelve.
    @Test(arguments: [true, false]) func loQueSePidaMientrasSeRepiteManda(pauses: Bool) async {
        backend.mismatches = 1
        engine.play(tracks("AB"))
        await clock.advance(milliseconds: 200)
        if pauses { engine.pause() } else { engine.play(tracks("CD")) }
        await settle(3000)
        #expect(engine.failureCount == 0)
        #expect(engine.currentTrack?.id == (pauses ? "A" : "C") && backend.isPlaying == !pauses && engine.status == (pauses ? .paused : .playing))
        #expect(!pauses || backend.log.count { $0.hasPrefix("cola") } == 1)
    }

    /// El servicio recién abierto es justo cuando más falla: cada motivo tiene su intento.
    @Test func trasCerrarseElServicioTambienSePideOtraVez() async {
        backend.loadDelay = .milliseconds(200)
        backend.ignoresCancellation = true
        engine.play(tracks("AB"))
        await clock.advance(milliseconds: 100)
        backend.crash()
        // Lo que tarda en volver la orden y en creerse que ya no hay cola.
        for _ in 0..<80 where queuesSent < 2 { await clock.advance(milliseconds: 10) }
        #expect(backend.log.count { $0.hasPrefix("cola") } == 2)
        backend.mismatches = 1
        await settle(3000)
        #expect(engine.status == .playing && engine.failureCount == 0)
        #expect(backend.log.count { $0.hasPrefix("cola") } == 3)
    }

    private var queuesSent: Int { backend.log.count { $0.hasPrefix("cola") } }

    /// Lo más corriente, cambiar de canción con otra sonando: el sistema sigue diciendo «suena» un momento por la de antes, y
    /// eso no es que suene la nueva.
    @Test(arguments: [0, 60, 200, 450]) func alCambiarDeCancionTambienSePideOtraVez(stale: Int) async {
        engine.play(tracks("AB"))
        await settle(3000)
        backend.clearLog()
        backend.staleTime = .milliseconds(stale)
        backend.mismatches = 1
        engine.play(tracks("CD"))
        await clock.advance(milliseconds: 2500)
        #expect(engine.status == .playing && engine.failureCount == 0 && engine.currentTrack?.id == "C")
        #expect(backend.isPlaying && queuesSent == 2)
    }

    /// En una emisora no hay posición que mirar: basta con que lo siga diciendo cuando lo de antes ya se ha callado.
    @Test func unaEmisoraTambienSePideOtraVez() async {
        engine.play(tracks("AB"))
        await settle(3000)
        backend.clearLog()
        backend.staleTime = .milliseconds(200)
        backend.mismatches = 1
        engine.play([station])
        await clock.advance(milliseconds: 2500)
        #expect(engine.status == .playing && engine.failureCount == 0 && backend.isPlaying && queuesSent == 2)
    }

    /// Mientras se espera para pedirla otra vez empieza a sonar sola, también si era para seguir por la mitad: se deja.
    @Test(arguments: [0.0, 60]) func siEmpiezaASonarEnLaEsperaNoSeCorta(start: Double) async {
        engine.play(tracks("AB"))
        await settle()
        engine.pause()
        backend.crash()
        await settle()
        engine.seek(to: start)
        backend.clearLog()
        backend.mismatches = 1
        engine.resume()
        await clock.advance(milliseconds: 300)
        backend.externalPlay()
        await clock.advance(milliseconds: 3000)
        #expect(engine.status == .playing && engine.failureCount == 0 && backend.isPlaying)
        #expect(queuesSent == 1 && !backend.log.contains("pausa"))
        #expect(engine.position >= start && engine.position < start + 4)
    }

    /// Y si en ese rato la paran con una tecla multimedia, parada se queda. Al reanudar, sigue.
    @Test func siLaParanEnLaEsperaNoVuelve() async {
        backend.mismatches = 1
        engine.play(tracks("AB"))
        await clock.advance(milliseconds: 200)
        backend.externalPlay()
        await clock.advance(milliseconds: 100)
        backend.pause()
        await clock.advance(milliseconds: 3000)
        #expect(engine.status == .paused && engine.failureCount == 0 && !backend.isPlaying && queuesSent == 1)
        engine.resume()
        await settle()
        #expect(engine.status == .playing && backend.isPlaying)
    }

    /// Pausar aquí mientras se espera no pierde el sitio, ni al seguir por la mitad ni al mover la barra sonando.
    @Test(arguments: [true, false]) func pausarEnLaEsperaNoPierdeElSitio(isSeek: Bool) async {
        engine.play(tracks("AB"))
        await settle(60_000)
        if !isSeek {
            engine.pause()
            await settle(2000)
        }
        let place = isSeek ? 100 : engine.position
        backend.mismatches = 1
        if isSeek { engine.seek(to: place) } else { engine.resume() }
        await clock.advance(milliseconds: 100)
        engine.pause()
        await clock.advance(milliseconds: 2000)
        #expect(engine.status == .paused && abs(engine.position - place) < 0.5)
        engine.resume()
        await settle(1000)
        #expect(engine.status == .playing && engine.failureCount == 0 && backend.isPlaying)
        #expect(engine.position >= place && engine.position < place + 4)
    }

    /// Pausada mientras carga, y el sistema se queja después: ni se pide otra vez ni se avisa. Y si arranca sola, se calla.
    @Test(arguments: [true, false]) func siSeQuejaDeUnaPausadaNoSePideOtraVez(starts: Bool) async {
        engine.play(tracks("AB"))
        await settle(3000)
        engine.pause()
        backend.crash()
        await settle()
        engine.seek(to: 60)
        backend.clearLog()
        backend.loadDelay = .milliseconds(1300)
        backend.ignoresCancellation = true
        backend.mismatches = 1
        backend.startsAfterMismatch = starts
        engine.resume()
        await clock.advance(milliseconds: 100)
        engine.pause()
        await clock.advance(by: .seconds(20))
        #expect(engine.status == .paused && engine.failureCount == 0 && !backend.isPlaying && queuesSent == 1 && engine.position == 60)
    }

    /// Con la duda sin resolver, lo que diga el sistema puede ser de la canción de antes: ni se enseña que suena, ni que se
    /// calle es que alguien haya pausado, aunque la cuenta tarde en contestar.
    @Test func enLaEsperaLoDeAntesNoCuenta() async {
        engine.play(tracks("AB"))
        await settle(3000)
        backend.clearLog()
        backend.staleTime = .milliseconds(400)
        backend.problemDelay = .milliseconds(1400)
        backend.mismatches = 1
        engine.play(tracks("CD"))
        await clock.advance(milliseconds: 1300)
        #expect(engine.status == .loading && queuesSent == 1)
        await clock.advance(milliseconds: 2000)
        #expect(engine.status == .playing && engine.failureCount == 0 && backend.isPlaying && queuesSent == 2)
    }

    /// Un adelanto corto del reloj tampoco es que suene.
    @Test func enLaEsperaUnAdelantoDelRelojNoEsQueSuene() async {
        engine.play(tracks("AB"))
        await settle(3000)
        backend.staleTime = .seconds(600)
        backend.mismatches = 1
        engine.play(tracks("CD"))
        await clock.advance(milliseconds: 100)
        backend.externalPlay()
        await clock.advance(milliseconds: 300)
        #expect(engine.status == .loading && engine.position == 0)
        await clock.advance(milliseconds: 2000)
        #expect(engine.status == .playing && engine.failureCount == 0)
    }

    /// Lo mismo con una que se carga en pausa.
    @Test(arguments: [true, false]) func enPausaTambienSePideOtraVez(isStarted: Bool) async {
        engine.play(tracks("ABCDEFGH"))
        await settle()
        engine.pause()
        await settle(1500)
        backend.clearLog()
        // Aún cargando: la siguiente va también con cola nueva.
        backend.loadDelay = .milliseconds(400)
        engine.skip(to: engine.queue.upcoming[5].id)
        engine.pause()
        await clock.advance(milliseconds: 100)
        backend.loadDelay = .milliseconds(20)
        backend.clearLog()
        engine.skipToNext()
        // Sale cuando acaba de cargar la otra.
        for _ in 0..<100 where queuesSent == 0 { await clock.advance(milliseconds: 5) }
        backend.mismatches = 1
        await clock.advance(milliseconds: 300)
        if isStarted { backend.externalPlay() }
        await clock.advance(milliseconds: 3000)
        #expect(engine.failureCount == 0 && engine.currentTrack?.id == "H")
        #expect(queuesSent == (isStarted ? 1 : 2) && backend.isPlaying == isStarted)
        #expect(engine.status == (isStarted ? .playing : .paused))
    }

    /// A punto de acabar no da tiempo a comprobar que suena y se da por buena, pero no si el sistema se ha quejado.
    @Test func cercaDelFinalTambienSePideOtraVez() async {
        engine.play(tracks("AB"))
        await settle()
        engine.pause()
        backend.crash()
        await settle()
        engine.seek(to: 199)
        backend.clearLog()
        backend.mismatches = 1
        engine.resume()
        await clock.advance(milliseconds: 700)
        #expect(queuesSent == 2 && engine.failureCount == 0 && backend.isPlaying)
    }

    /// Si falla también la segunda y no suena nada, no hay a qué esperar.
    @Test func aLaSegundaSeDiceEnElActo() async {
        backend.mismatches = .max
        engine.play(tracks("AB"))
        await clock.advance(milliseconds: 700)
        #expect(queuesSent == 2 && engine.failureCount == 1 && engine.status == .paused)
    }

    /// El reloj de la canción de antes no vale, aunque acabara de empezar. El de la nueva sí, pero un adelanto corto no es
    /// que haya sonado.
    @Test func laDudaSoloSeFiaDelRelojDeLaNueva() {
        func doubt(from position: Double, runs: Double) -> StartDoubt {
            var doubt = StartDoubt(.notPrepared(title: ""), cause: FakeBackend.mismatch, since: 0.05)
            for t in stride(from: 0.05, to: 0.9, by: 0.01) { doubt.feed(elapsed: t, position: position + min(t, runs), base: 0, isPlaying: true) }
            return doubt
        }
        #expect(!doubt(from: 0.3, runs: 5).hasSounded && doubt(from: 0.3, runs: 5).song.ranAt == nil)
        #expect(!doubt(from: 0, runs: 0.4).hasSounded && doubt(from: 0, runs: 0.4).song.ranAt != nil)
        #expect(doubt(from: 0, runs: 5).hasSounded)
    }

    @Test func lasQueElSistemaRechazaSalenDeLaCola() async {
        backend.unknown = ["X"]
        engine.play(tracks("AXBCD"))
        await settle(1500)
        #expect(engine.queue.text == "|A|BCD")
        #expect(backend.text == "[A]BC")
        engine.playNext(tracks("X"))
        await settle(2500)
        #expect(engine.queue.text == "|A|BCD")
        #expect(backend.text == "[A]BC")
        backend.reachEnd()
        await settle(200)
        #expect(engine.currentTrack?.id == "B")
    }

    /// A station turns the system's repeat off, and the song made ready under the pointer starts without a new queue.
    @Test(arguments: [false, true]) func repeatOneComesBackAfterAStation(isStillLoading: Bool) async {
        engine.setRepeatMode(.one)
        engine.play([radio()])
        await settle(3000)
        #expect(!backend.repeatsCurrent)
        engine.stop()
        backend.clearLog()
        if isStillLoading { backend.loadDelay = .seconds(2) }
        engine.prepare(track("A"))
        await clock.advance(milliseconds: 1000)
        engine.play(tracks("AB"))
        await settle()
        #expect(engine.status == .playing && backend.log.filter { $0.hasPrefix("cola") } == ["cola A"], "\(backend.log)")
        #expect(engine.repeatMode == .one && backend.repeatsCurrent)
    }

    /// El servicio se cierra mientras carga: se rehace la cola una vez, y si vuelve a pasar se avisa.
    @Test(arguments: [1, 2]) func siElServicioSeCierraMientrasCarga(times: Int) async {
        backend.loadDelay = .milliseconds(200)
        backend.ignoresCancellation = true
        engine.play(tracks("AB"))
        for _ in 0..<times {
            await clock.advance(milliseconds: 100)
            backend.crash()
            // Lo que tarda en volver la orden y en creerse que ya no hay cola.
            await clock.advance(milliseconds: 550)
        }
        await settle()
        #expect(backend.log.count { $0.hasPrefix("cola") } == 2)
        #expect(engine.lastError == (times == 1 ? nil : .serviceInterrupted))
        #expect(engine.status == (times == 1 ? .playing : .paused))
        #expect(engine.currentTrack?.id == "A")
    }

    /// El servicio no reconoce la pedida, la quita y arranca con la de al lado.
    @Test func siArrancaOtraPistaSeAvisa() async {
        backend.loadDelay = .milliseconds(200)
        backend.unknown = ["B"]
        engine.play(tracks("ABC"), startingAt: 1)
        await settle()
        #expect(engine.lastError == .notPlayable(title: "B"))
        #expect(engine.status == .paused)
        #expect(!backend.isPlaying)
    }

    /// Apple cambia una versión por otra: ni el número ni el título son los pedidos, pero es la pedida.
    @Test(arguments: [("ABC", 1), ("A", 0)]) func siAppleLaCambiaPorOtraVersionSuena(list: String, index: Int) async {
        let asked = tracks(list)[index].id
        backend.replacements = [asked: ("otro", "Otro título")]
        engine.play(tracks(list), startingAt: index)
        await settle()
        #expect(engine.lastError == nil && engine.status == .playing && backend.isPlaying)
        #expect(engine.currentTrack?.id == asked)
    }

    /// Apple quita la pedida y enseña la siguiente con otro número y otro título: suena la que no es, y no se da por buena.
    @Test func siQuitaLaPedidaYCambiaLaSiguienteSeAvisa() async {
        backend.unknown = ["B"]
        backend.replacements = ["C": ("otro", "Otro título")]
        engine.play(tracks("ABC"), startingAt: 1)
        await settle(3000)
        #expect(engine.lastError == .notPlayable(title: "B") && engine.status == .paused && !backend.isPlaying)
    }

    /// Recién puesta, la cola puede no verse entera: eso no es que falte alguna.
    @Test func siAunNoEnseñaLasDeAlrededorSeEspera() async {
        backend.replacements = ["A": ("otro", "Otro título")]
        backend.neighborsDelay = .milliseconds(950)
        engine.play(tracks("AB"))
        await settle(3000)
        #expect(engine.lastError == nil && engine.status == .playing && backend.isPlaying)
    }

    /// Con la red lenta el sistema tarda en aceptar la orden, y justo entonces empieza a sonar: no se corta.
    @Test func siTardaEnCargarPeroSuenaNoEsUnFallo() async {
        backend.loadDelay = .seconds(14)
        engine.play(tracks("AB"))
        await settle(3000)
        #expect(engine.lastError == nil && engine.status == .playing && backend.isPlaying)
    }

    /// Empieza a sonar justo antes de que venza el plazo, y hacen falta 0,8 s para estar seguro.
    @Test func siEmpiezaAlFinalDelPlazoNoEsUnFallo() async {
        backend.neverSounds = true
        engine.play(tracks("AB"))
        await clock.advance(milliseconds: 11_700)
        backend.externalPlay()
        await clock.advance(milliseconds: 3000)
        #expect(engine.failureCount == 0 && engine.status == .playing && backend.isPlaying)
    }

    /// El reloj avanza y se rebobina sin acabar de arrancar: tampoco se queda así para siempre, se haya quejado o no.
    @Test(arguments: [0, 1]) func siNoAcabaDeArrancarSeAvisa(mismatches: Int) async {
        engine.play(tracks("XY"))
        await settle(3000)
        backend.mismatches = mismatches
        backend.staleTime = .seconds(600)
        engine.play(tracks("AB"))
        if mismatches > 0 {
            await clock.advance(milliseconds: 100)
            backend.externalPlay()
        }
        for _ in 0..<36 {
            await clock.advance(milliseconds: 500)
            backend.setTime(0)
        }
        #expect(engine.failureCount == 1 && engine.status == .paused)
    }

    /// Vence el plazo con la queja sin resolver y, mientras se pregunta por la cuenta, arranca: desde ahí es una canción como
    /// cualquier otra, y se sigue lo que haga el sistema.
    @Test(arguments: [true, false]) func siArrancaPasadoElPlazoSeSigueAlSistema(isPaused: Bool) async {
        engine.play(tracks("XY"))
        await settle(3000)
        backend.mismatches = 1
        backend.staleTime = .seconds(600)
        backend.problemDelay = .milliseconds(1400)
        engine.play(tracks("ABC"))
        await clock.advance(milliseconds: 100)
        backend.externalPlay()
        for _ in 0..<36 {
            await clock.advance(milliseconds: 410)
            backend.setTime(0)
        }
        await clock.advance(milliseconds: 300)
        backend.setTime(0)
        if isPaused {
            await clock.advance(milliseconds: 600)
            backend.pause()
            await clock.advance(milliseconds: 1000)
            #expect(engine.status == .paused && engine.failureCount == 0 && !engine.needsNewQueue)
            return
        }
        await clock.advance(milliseconds: 5000)
        #expect(engine.status == .playing && engine.failureCount == 0 && engine.currentTrack?.id == "A")
        backend.reachEnd()
        await settle()
        #expect(engine.currentTrack?.id == "B" && engine.status == .playing)
    }

    /// Preguntar por la cuenta puede no contestar nunca: se avisa igual, y si entretanto empieza a sonar, no ha fallado.
    @Test(arguments: [true, false]) func siLaCuentaNoContestaNoSeQuedaCargando(starts: Bool) async {
        backend.neverSounds = true
        backend.problemDelay = .seconds(600)
        engine.play(tracks("AB"))
        await clock.advance(milliseconds: 12_500)
        if starts { backend.externalPlay() }
        await clock.advance(milliseconds: 2500)
        #expect(engine.status == (starts ? .playing : .paused) && engine.failureCount == (starts ? 0 : 1))
        #expect(engine.lastError == (starts ? nil : .timedOut(title: "A")) && backend.isPlaying == starts)
    }

    @Test(arguments: [true, false]) func siLaCuentaNoContestaElFalloSaleIgual(isTransient: Bool) async {
        backend.problemDelay = .seconds(600)
        if isTransient { backend.mismatches = .max } else { backend.playError = NSError(domain: PlayerError.playerDomain, code: 6) }
        engine.play(tracks("AB"))
        await clock.advance(milliseconds: 4000)
        #expect(engine.failureCount == 1 && engine.status == .paused)
    }

    /// Sin red el sistema no lo dice: se queda sin sonar, o da un código que vale para todo.
    @Test(arguments: [true, false]) func sinRedSeDice(isSilent: Bool) async {
        backend.problem = .offline
        if isSilent { backend.neverSounds = true } else { backend.mismatches = .max }
        engine.play(tracks("AB"))
        await settle(1000)
        #expect(engine.lastError == .offline && engine.failureCount == 1)
        #expect(backend.log.count { $0.hasPrefix("cola") } == 1)
    }

    /// El sistema se queja de la canción que ya está sonando: se deja sonar.
    @Test func siSeQuejaPeroSuenaNoSeCorta() async {
        engine.play(tracks("ABC"))
        await settle()
        backend.clearLog()
        backend.mismatches = 1
        engine.skipToNext()
        await settle()
        #expect(engine.lastError == nil && engine.status == .playing && engine.currentTrack?.id == "B")
        #expect(!backend.log.contains { $0.hasPrefix("cola") || $0 == "pausa" })
    }

    /// Lo que queda apuntado basta para saber qué ha pasado, y no lleva el título ni el número de la canción.
    @Test func elRegistroDiceElErrorYNoLaCancion() async throws {
        // Los fallos son de todo el proceso, donde corren también otras pruebas: solo esta usa una de estas.
        let song = PlayableTrack(id: "4815162342", kind: .librarySong, playParams: .init(id: "4815162342", kind: "song", isLibrary: true), title: "Título secreto", artist: "Artista secreto", duration: 200)
        backend.mismatches = .max
        engine.play([song])
        await settle(3000)
        #expect(engine.failureCount == 1)
        let lines = Metrics.failures.filter { $0.detail.contains("library-songs sin catálogo") }
        #expect(lines.map(\.name) == ["player.recovered", "player.error"])
        for line in lines.map(\.detail) {
            #expect(line.contains("notPrepared [MPMusicPlayerControllerErrorDomain 6, entrada inesperada]"))
            #expect(!line.contains("secreto") && !line.contains("4815162342"))
        }
        #expect(try #require(lines.last).detail.contains("al pedirla · clic (repetida)"))
    }

    /// La orden se acepta pero la canción no llega a sonar: no se queda «cargando» para siempre.
    @Test func siNoLlegaASonarSeAvisa() async {
        backend.neverSounds = true
        engine.play(tracks("AB"))
        await clock.advance(by: .seconds(11))
        #expect(engine.status == .loading)
        await clock.advance(by: .seconds(2))
        #expect(engine.lastError == .timedOut(title: "A"))
        #expect(engine.status == .paused)
    }

    @Test func trasUnErrorSiguienteVuelveASonar() async {
        backend.playError = NSError(domain: PlayerError.playerDomain, code: 6)
        engine.play(tracks("AB"))
        await settle(50)
        #expect(engine.status == .paused)
        backend.playError = nil
        engine.skipToNext()
        await settle(50)
        #expect(engine.currentTrack?.id == "B")
        #expect(engine.status == .playing)
    }

    @Test func reanudarTrasUnErrorVuelveAIntentarlo() async {
        backend.playError = NSError(domain: PlayerError.playerDomain, code: 6)
        engine.play(tracks("AB"))
        await settle(50)
        backend.playError = nil
        backend.clearLog()
        engine.togglePlayPause()
        await settle(50)
        #expect(backend.log.first == "cola AB")
        #expect(engine.status == .playing)
    }

    /// macOS cierra el servicio cuando no se usa: en pausa no se ha cortado nada, y decirlo sería un aviso sin venir a cuento.
    @Test func siElServicioSeCierraEnPausaNoSeAvisa() async {
        engine.play(tracks("ABC"))
        await clock.advance(by: .seconds(30))
        engine.pause()
        await clock.advance(by: .seconds(60))
        let position = engine.position
        backend.crash()
        await settle(100)
        #expect(engine.failureCount == 0 && engine.lastError == nil && engine.status == .paused)
        #expect(position > 25 && engine.position == position)
        engine.resume()
        await settle()
        #expect(engine.status == .playing && engine.position >= position && engine.position < position + 3)
    }

    /// Quien enseña la posición necesita saber si al reanudar hay que cargar: si no, avanzaría en silencio. Y enterarse.
    @Test(arguments: [true, false]) func siSeCierraEnPausaDiceQueNecesitaOtraCola(crashes: Bool) async {
        engine.play(tracks("ABC"))
        #expect(!engine.needsNewQueue)
        await settle(3000)
        #expect(!engine.needsNewQueue)
        engine.pause()
        await clock.advance(by: .seconds(60))
        #expect(!engine.needsNewQueue, "en pausa, la misma cola sigue puesta")
        let readings = engine.readingCount
        if crashes { backend.crash() }
        await settle(100)
        #expect(engine.needsNewQueue == crashes && (engine.readingCount > readings) == crashes && engine.lastError == nil)
        backend.clearLog()
        engine.resume()
        #expect(!engine.needsNewQueue)
        await settle()
        #expect((queuesSent == 1) == crashes && engine.status == .playing)
    }

    /// Pausada mientras carga, mover la barra hace que al reanudar vaya con otra cola. También eso hay que decirlo.
    @Test func moverLaBarraPausadaMientrasCargaDiceQueNecesitaOtraCola() async {
        backend.loadDelay = .seconds(3)
        backend.ignoresCancellation = true
        engine.play(tracks("AB"))
        await clock.advance(milliseconds: 200)
        engine.pause()
        await clock.advance(milliseconds: 100)
        let readings = engine.readingCount
        #expect(!engine.needsNewQueue)
        engine.seek(to: 60)
        #expect(engine.needsNewQueue && engine.readingCount > readings)
    }

    /// Dice siempre lo que va a hacer `resume()`.
    @Test func necesitaOtraColaCuandoReanudarLaPone() async {
        func check(_ expected: Bool, _ what: Comment) async {
            #expect(engine.needsNewQueue == expected, what)
            backend.playError = nil
            backend.clearLog()
            engine.resume()
            await settle()
            #expect((queuesSent > 0) == expected && engine.status == .playing, what)
        }
        backend.playError = Refused()
        engine.play(tracks("AB"))
        await settle()
        await check(true, "tras un fallo")
        engine.pause()
        await settle()
        engine.seek(to: 60)
        await check(false, "movida en pausa")
        engine.seek(to: 0)
        await settle(1500)
        engine.pause()
        engine.skipToNext()
        await check(false, "con el salto ya dado")
        backend.reachEnd()
        await settle()
        #expect(engine.status == .stopped)
        await check(true, "acabada la lista")
        engine.stop()
        #expect(!engine.needsNewQueue, "sin nada que reanudar")
    }

    /// El sistema puede decir primero que se ha parado y después que el servicio se ha cerrado: sonaba, así que se avisa.
    @Test func siSeParaYLuegoSeCierraSeAvisa() async {
        engine.play(tracks("ABC"))
        await settle()
        backend.pause()
        await clock.advance(milliseconds: 50)
        backend.onChange?()
        await clock.advance(milliseconds: 50)
        #expect(engine.status == .paused)
        backend.crash()
        await clock.advance(milliseconds: 100)
        #expect(engine.failureCount == 1 && engine.lastError == .serviceInterrupted)
    }

    /// Lo mismo con una emisora.
    @Test func siUnaEmisoraSeParaYLuegoSeCierraSeAvisa() async {
        engine.play([station])
        await settle(2000)
        backend.pause()
        await clock.advance(milliseconds: 50)
        #expect(engine.status == .paused)
        backend.crash()
        await clock.advance(milliseconds: 100)
        #expect(engine.failureCount == 1 && engine.lastError == .serviceInterrupted)
    }

    @Test func siElServicioSeCierraSeAvisaYSePuedeSeguir() async {
        engine.volume = 0.3
        engine.play(tracks("ABC"))
        await settle()
        backend.crash()
        await settle(100)
        #expect(engine.lastError == .serviceInterrupted)
        #expect(engine.status == .paused)
        #expect(engine.queue.text == "|A|BC", "la cola no se pierde")
        engine.resume()
        await settle()
        #expect(engine.status == .playing)
        #expect(backend.text == "[A]BC")
        #expect(backend.volumes.last == 0.3)
    }

    @Test func saltarDentroDeLaPista() async {
        engine.play(tracks("AB"))
        await settle()
        engine.seek(to: 60)
        #expect(engine.position == 60)
        await settle()
        #expect(engine.position > 60)
        #expect(engine.status == .playing)
        engine.pause()
        engine.seek(to: 5000)
        await settle(50)
        #expect(engine.position == 199.5, "no se pasa del final")
        #expect(engine.status == .paused)
    }

    /// El sistema pierde el salto con la canción sonando. Se repite una vez; si también se pierde, la música sigue por donde
    /// iba: antes eran doce segundos cargando, un error y silencio.
    @Test(arguments: [1, 2], [0.0, 2, 100]) func siElSistemaPierdeElSaltoNoSeCalla(lost: Int, target: Double) async {
        engine.play(tracks("AB"))
        await settle(20_000)
        backend.clearLog()
        backend.ignoredSeeks = lost
        engine.seek(to: target)
        await clock.advance(milliseconds: 4000)
        #expect(engine.status == .playing && engine.failureCount == 0 && !engine.hasPendingOrder && backend.isPlaying)
        #expect(backend.log.count { $0.hasPrefix("posición") } == 2 && !backend.log.contains("pausa") && queuesSent == 0)
        #expect(lost == 1 ? engine.position >= target && engine.position < target + 4 : engine.position > 24 && engine.position < 27)
    }

    /// El salto a otra canción se pierde, y entretanto se ha pausado y reanudado: suena la de antes, pero no es que la pedida
    /// no se pueda reproducir.
    @Test func siSePierdeElSiguienteYSeReanudaSeRehace() async {
        engine.play(tracks("ABC"))
        await settle(3000)
        backend.ignoresJumps = true
        engine.skipToNext()
        await clock.advance(milliseconds: 20)
        engine.pause()
        await clock.advance(milliseconds: 20)
        engine.resume()
        await clock.advance(milliseconds: 4000)
        #expect(engine.status == .playing && engine.failureCount == 0 && engine.currentTrack?.id == "B" && backend.currentTitle?.title == "B")
    }

    /// Quedan menos segundos de los que hacen falta para confirmar que suena: antes, 12 s con la
    /// barra parada al final y un error, con la siguiente sonando por debajo.
    @Test func arrastrarHastaElFinalPasaALaSiguiente() async {
        engine.play(tracks("ABC"))
        await settle()
        engine.seek(to: 200)
        await clock.advance(milliseconds: 100)
        #expect(engine.status == .playing)
        #expect(!engine.hasPendingOrder)
        await clock.advance(milliseconds: 400)
        backend.reachEnd()
        await clock.advance(milliseconds: 100)
        #expect(engine.currentTrack?.id == "B")
        #expect(engine.status == .playing)
        await clock.advance(by: .seconds(15))
        #expect(engine.lastError == nil)
        #expect(engine.currentTrack?.id == "B")
        #expect(engine.queue.history.ids == "A")
    }

    @Test func arrastrarHastaElFinalDeLaUltimaAcabaLaLista() async {
        engine.play(tracks("AB"), startingAt: 1)
        await settle()
        engine.seek(to: 200)
        await clock.advance(milliseconds: 500)
        backend.reachEnd()
        await clock.advance(milliseconds: 100)
        #expect(engine.status == .stopped)
        #expect(engine.currentTrack == nil)
        #expect(engine.lastError == nil)
    }

    /// El sistema puede decir que está en pausa un momento al reanudar: el final cuenta igual.
    @Test func reanudarEnElUltimoSegundoAcabaLaLista() async {
        engine.play(tracks("AB"), startingAt: 1)
        await settle()
        engine.pause()
        backend.setTime(199.2)
        engine.resume()
        await clock.advance(milliseconds: 100)
        #expect(engine.status == .playing)
        backend.reachEnd()
        await clock.advance(milliseconds: 100)
        #expect(engine.status == .stopped)
        #expect(engine.lastError == nil)
    }

    /// Con el ratón sobre una fila, la preparada va justo detrás de la actual.
    @Test func arrastrarHastaElFinalNoHaceSonarLaPreparada() async {
        engine.play(tracks("ABC"))
        await settle()
        engine.prepare(track("X"))
        await settle()
        #expect(backend.text == "[A]XBC")
        engine.seek(to: 200)
        // Antes de mover nada: saltar puede tardar más de lo que le queda a la canción.
        #expect(backend.text == "[A]BC")
        await clock.advance(milliseconds: 100)
        #expect(backend.text == "[A]BC")
        backend.reachEnd()
        await clock.advance(milliseconds: 100)
        #expect(engine.currentTrack?.id == "B")
        #expect(backend.currentTitle?.title == "B")
        #expect(backend.log.count { $0.hasPrefix("cola") } == 1, "sin rehacer la cola")
    }

    /// Un salto aplazado (la cola se acaba de editar) y, antes de que salga, una pausa: el sistema
    /// sigue en la canción de antes.
    @Test func pausarUnSaltoQueNoHaSalidoNoLoDeshace() async {
        engine.play(tracks("ABC"))
        await settle()
        engine.prepare(track("X"))
        await clock.advance(milliseconds: 200)
        #expect(backend.text == "[A]XBC")
        backend.hasConfirmedQueue = false
        backend.clearLog()
        engine.play(tracks("WXYZ"), startingAt: 1)
        await clock.advance(milliseconds: 50)
        #expect(engine.hasPendingOrder)
        engine.pause()
        await settle()
        #expect(!backend.isPlaying && engine.status == .paused)
        #expect(engine.currentTrack?.id == "X")
        #expect(engine.queue.text == "W|X|YZ")
        #expect(engine.position == 0, "no la de la canción de antes")
        engine.resume()
        await settle()
        #expect(engine.lastError == nil)
        #expect(engine.status == .playing)
        #expect(backend.currentTitle?.title == "X")
    }

    /// Lo mismo con «siguiente»: la canción de antes está en la misma lista, y se volvería a ella.
    @Test func pausarUnSiguienteQueNoHaSalidoNoLoDeshace() async {
        engine.play(tracks("ABC"))
        await settle()
        engine.skipToNext()
        engine.pause()
        await settle()
        #expect(engine.queue.text == "A|B|C" && engine.status == .paused && engine.position == 0)
        engine.resume()
        await settle()
        #expect(backend.currentTitle?.title == "B" && engine.status == .playing)
    }

    /// Lo mismo moviendo la posición en vez de pausar.
    @Test func moverLaPosicionDeUnSaltoQueNoHaSalido() async {
        engine.play(tracks("ABC"))
        await settle()
        engine.prepare(track("X"))
        await clock.advance(milliseconds: 200)
        engine.play([track("X")])
        await clock.advance(milliseconds: 50)
        engine.seek(to: 90)
        #expect(engine.position == 90)
        await settle()
        #expect(engine.lastError == nil)
        #expect(engine.status == .playing)
        #expect(backend.currentTitle?.title == "X")
        #expect(engine.position > 90 && engine.position < 95)
    }

    @Test func pausarAntesDeQueSalgaLaColaNueva() async {
        engine.play(tracks("AB"))
        await settle()
        engine.play(tracks("MN"))
        engine.pause()
        await settle()
        #expect(engine.queue.text == "|M|N")
        engine.resume()
        await settle()
        #expect(backend.currentTitle?.title == "M")
        #expect(engine.status == .playing)
    }

    @Test func trasUnErrorLaMismaCancionLlevaColaNueva() async {
        engine.play(tracks("AB"))
        await settle()
        backend.playError = NSError(domain: PlayerError.playerDomain, code: 6)
        engine.play(tracks("AB"))
        await settle()
        #expect(engine.lastError != nil)
        backend.playError = nil
        backend.clearLog()
        engine.play(tracks("AB"))
        await settle()
        #expect(backend.log.first == "cola AB", "esa misma cola podría volver a fallar")
        #expect(engine.status == .playing)
    }

    /// Lo que se reanuda tras un fallo sigue por donde iba, no desde el principio.
    @Test func reanudarTrasUnErrorSiguePorDondeIba() async {
        engine.play(tracks("AB"))
        await settle()
        backend.playError = NSError(domain: PlayerError.playerDomain, code: 6)
        engine.seek(to: 60)
        await settle()
        #expect(engine.status == .paused)
        #expect(engine.position == 60)
        backend.playError = nil
        engine.seek(to: 70)
        #expect(engine.position == 70, "en pausa se puede elegir otro sitio")
        engine.resume()
        await settle()
        #expect(engine.lastError == nil)
        #expect(engine.position > 70 && engine.position < 75)
    }

    // MARK: Saltos seguidos

    private var seeks: [String] { backend.log.filter { $0.hasPrefix("posición") } }

    /// Una flecha pulsada en la barra de progreso. Cada salto que llega al sistema para la ventana 54–73 ms.
    @Test("Con la tecla pulsada, la posición cambia en el acto y al sistema solo le llegan el primer salto y el último", arguments: [30, 80, 180])
    func holdingAKey(interval: Int) async {
        engine.play(tracks("AB"))
        await settle()
        backend.clearLog()
        for step in 1...10 {
            engine.seek(to: Double(step * 10))
            #expect(engine.position == Double(step * 10))
            await clock.advance(milliseconds: interval)
        }
        #expect(seeks == ["posición 10"], "mientras se repite no sale ninguno más")
        await settle()
        #expect(seeks == ["posición 10", "posición 100"] && engine.status == .playing)
        #expect(engine.position > 100 && engine.position < 103)
        // Un salto suelto no espera.
        engine.seek(to: 20)
        await clock.advance(milliseconds: 5)
        #expect(seeks.last == "posición 20")
    }

    @Test("Pausar antes de que salga el último salto: se queda donde se ha pedido, sin rehacer la cola")
    func pausingWhileHoldingAKey() async {
        engine.play(tracks("AB"))
        await settle()
        backend.clearLog()
        for second in [30.0, 40, 50] { engine.seek(to: second) }
        engine.pause()
        #expect(engine.position == 50 && engine.status == .paused)
        await settle()
        // El primero sale en el acto; de los demás, solo el último.
        #expect(seeks == ["posición 30", "posición 50"] && engine.status == .paused && !backend.isPlaying && engine.position == 50)
        #expect(!backend.log.contains { $0.hasPrefix("cola") })
    }

    @Test("Reanudar antes de que salga el último salto en pausa: suena desde ahí")
    func resumingWhileHoldingAKey() async {
        engine.play(tracks("AB"))
        await settle()
        engine.pause()
        await settle()
        for second in [30.0, 40, 50] { engine.seek(to: second) }
        engine.resume()
        await settle()
        #expect(engine.lastError == nil && engine.status == .playing && engine.position > 50 && engine.position < 55)
    }

    @Test("Si la canción se acaba mientras se espera al último salto, no se mueve la siguiente")
    func theSongEndsWhileHoldingAKey() async {
        engine.play(tracks("ABC"))
        await settle()
        engine.seek(to: 30)
        await clock.advance(milliseconds: 100)
        engine.seek(to: 40)
        backend.reachEnd()
        await settle()
        #expect(engine.currentTrack?.id == "A" && backend.currentTitle?.title == "A")
        #expect(engine.lastError == nil && engine.position > 40 && engine.position < 45)
    }

    /// No está comprobado que el sistema haga caso a la posición de una cola recién puesta.
    @Test func siLaColaNuevaEmpiezaDesdeElPrincipioSeSaltaDespues() async {
        engine.play(tracks("AB"))
        await settle()
        backend.playError = NSError(domain: PlayerError.playerDomain, code: 6)
        engine.seek(to: 60)
        await settle()
        backend.playError = nil
        backend.ignoredSeeks = 1
        engine.resume()
        await settle()
        #expect(engine.lastError == nil)
        #expect(engine.status == .playing)
        #expect(engine.position > 60 && engine.position < 65)
    }

    /// El sistema ha dado la cola por cargada, pero todavía no se sabe si suena.
    @Test func moverLaBarraRecienArrancadaYSinHacerCasoSeRepite() async {
        engine.play(tracks("AB"))
        await clock.advance(milliseconds: 100)
        #expect(backend.isPlaying && engine.hasPendingOrder)
        backend.ignoredSeeks = 1
        engine.seek(to: 60)
        await settle()
        #expect(engine.lastError == nil && engine.status == .playing && engine.position > 60 && engine.position < 65)
        #expect(backend.log.count { $0 == "posición 60" } == 2)
    }

    @Test func trasUnErrorReproducirDesdeFueraSigueDondeEsteElSistema() async {
        engine.play(tracks("AB"))
        await settle()
        engine.pause()
        (backend.ignoredSeeks, backend.neverSounds) = (100, true)
        engine.seek(to: 100)
        engine.resume()
        await settle()
        #expect(engine.lastError != nil && engine.status == .paused && engine.position == 100)
        backend.neverSounds = false
        await clock.advance(by: .seconds(2))
        backend.clearLog()
        backend.externalPlay()
        await settle()
        #expect(engine.lastError == nil && engine.status == .playing && engine.position < 50 && backend.log.isEmpty)
    }

    /// Aquí la orden cancelada no llega a cargar, así que solo que suene dice que la cola ya vale.
    @Test(arguments: [true, false]) func trasSonarMoverLaBarraEnPausaNoPideOtraCola(isExternal: Bool) async {
        engine.play(tracks("AB"))
        await clock.advance(milliseconds: 10)
        engine.pause()
        await clock.advance(milliseconds: 100)
        #expect(!backend.isPlaying)
        if isExternal { backend.externalPlay() } else { engine.resume() }
        await settle()
        #expect(engine.status == .playing)
        engine.pause()
        await settle()
        backend.clearLog()
        engine.seek(to: 60)
        engine.resume()
        await settle()
        #expect(engine.position > 60 && backend.log.contains("posición 60") && !backend.log.contains { $0.hasPrefix("cola") })
    }

    // MARK: Órdenes de fuera a mitad de una carga

    /// Tecla multimedia o auriculares antes de que la orden se dé por buena.
    @Test(arguments: [true, false]) func pausaExternaMientrasSeConfirma(isJump: Bool) async {
        engine.play(tracks("ABC"))
        if isJump {
            await settle()
            engine.skipToNext()
        }
        await clock.advance(milliseconds: 400)
        #expect(engine.hasPendingOrder)
        backend.clearLog()
        backend.pause()
        await clock.advance(by: .seconds(1))
        #expect(engine.status == .paused)
        await clock.advance(by: .seconds(15))
        #expect(engine.status == .paused)
        #expect(!backend.isPlaying, "no vuelve a sonar sola")
        #expect(engine.lastError == nil, "ni es un error")
        #expect(engine.currentTrack?.id == (isJump ? "B" : "A"))
        #expect(!backend.log.contains { $0.hasPrefix("cola") || $0 == "play" })
        engine.resume()
        await settle()
        #expect(engine.status == .playing)
    }

    @Test func siguienteExternoMientrasSeConfirmaUnaColaNueva() async {
        engine.play(tracks("ABC"))
        await clock.advance(milliseconds: 400)
        #expect(engine.hasPendingOrder)
        backend.externalMove(to: 1)
        await settle()
        #expect(engine.lastError == nil, "antes, «no se puede reproducir»")
        #expect(engine.currentTrack?.id == "B")
        #expect(engine.status == .playing)
        #expect(engine.queue.history.ids == "A")
    }

    /// Una canción de menos de un segundo se acaba antes de poder darla por buena.
    @Test func unaPistaMuyCortaAcabaSinError() async {
        engine.play([track("A", duration: 0.6)])
        await clock.advance(milliseconds: 600)
        backend.reachEnd()
        await clock.advance(by: .seconds(1))
        #expect(engine.status == .stopped)
        #expect(engine.lastError == nil)
    }

    // MARK: La tecla de reproducir cuando el sistema tiene otra cosa

    @Test func reproducirDesdeFueraTrasUnErrorSeRecoge() async {
        engine.play(tracks("AB"))
        await settle()
        backend.playError = NSError(domain: PlayerError.playerDomain, code: 6)
        engine.seek(to: 60)
        await settle()
        #expect(engine.lastError != nil)
        backend.playError = nil
        await clock.advance(by: .seconds(2))
        backend.externalPlay()
        await clock.advance(milliseconds: 100)
        #expect(engine.lastError == nil)
        #expect(engine.status == .playing, "suena: la barra no puede decir que está en pausa")
        #expect(engine.failureCount == 1)
    }

    /// El sistema sigue diciendo un instante que suena después de pausarlo.
    @Test func recienPausadoNoSeTomaPorUnaOrdenDeFuera() async {
        engine.play(tracks("AB"))
        await settle()
        backend.playError = NSError(domain: PlayerError.playerDomain, code: 6)
        engine.seek(to: 60)
        await clock.advance(milliseconds: 100)
        backend.playError = nil
        backend.externalPlay()
        await clock.advance(milliseconds: 100)
        #expect(engine.lastError != nil)
        backend.pause()
        await clock.advance(by: .seconds(3))
        #expect(engine.lastError != nil)
        #expect(engine.status == .paused)
    }

    @Test func reproducirDesdeFueraConLaListaAcabadaLaVuelveAEmpezar() async {
        engine.play(tracks("AB"), startingAt: 1)
        await settle()
        backend.reachEnd()
        await clock.advance(by: .seconds(2))
        #expect(engine.status == .stopped)
        backend.externalPlay()
        await settle()
        #expect(engine.status == .playing)
        #expect(engine.currentTrack?.id == "A")
        #expect(backend.currentTitle?.title == "A")
    }

    @Test func reproducirDesdeFueraLoQueNoSeHabiaMandado() async {
        engine.play(tracks("AB"))
        await settle()
        engine.play(tracks("MN"))
        engine.pause()
        await clock.advance(by: .seconds(2))
        backend.externalPlay()
        await settle()
        #expect(backend.currentTitle?.title == "M", "la que se ve, no la de antes")
        #expect(engine.status == .playing)
    }

    @Test func laPreparadaNoSuenaSinHaberlaPulsado() async {
        engine.prepare(track("X"))
        await clock.advance(by: .seconds(2))
        backend.externalPlay()
        await settle()
        #expect(!backend.isPlaying)
        #expect(engine.status == .stopped)
        #expect(engine.queue.isEmpty)
    }

    @Test func siguienteConLaListaAcabadaVaALaSegunda() async {
        engine.play(tracks("ABC"), startingAt: 2)
        await settle()
        backend.reachEnd()
        await settle()
        engine.skipToNext()
        await settle()
        #expect(engine.queue.text == "A|B|C")
        #expect(engine.status == .paused, "no estaba sonando nada")
        engine.resume()
        await settle()
        #expect(backend.currentTitle?.title == "B")
    }

    @Test func siguienteConUnaSolaYLaListaAcabadaNoHaceNada() async {
        engine.play(tracks("A"))
        await settle()
        backend.reachEnd()
        await settle()
        engine.skipToNext()
        #expect(engine.status == .stopped)
        #expect(engine.queue.text == "A|-|")
    }

    @Test func anteriorConRepetirTodoVuelveALaQueAcabaDeSonar() async {
        engine.setRepeatMode(.all)
        engine.play(tracks("ABC"), startingAt: 2)
        await settle()
        backend.reachEnd()
        await settle()
        #expect(engine.queue.text == "|A|BC")
        engine.skipToPrevious()
        await settle()
        #expect(engine.queue.text == "AB|C|")
        #expect(backend.currentTitle?.title == "C")
        #expect(engine.status == .playing)
    }

    // MARK: La posición, leída de verdad

    /// Con una pista sin cargar, el sistema adelanta su reloj y lo rebobina al arrancar el audio.
    @Test func alDarsePorBuenaSeVuelveALeerLaPosicion() async {
        engine.play(tracks("AB"))
        await clock.advance(milliseconds: 500)
        #expect(engine.status == .playing)
        let early = engine.position, count = engine.readingCount
        #expect(early > 0.4)
        backend.setTime(0)
        await clock.advance(milliseconds: 100)
        #expect(engine.readingCount == count, "todavía no se sabe si suena")
        await clock.finishOrder(of: engine)
        #expect(engine.readingCount > count)
        #expect(engine.position < 1.1, "la de verdad, sin el adelanto")
    }

    @Test func alDarLaVueltaConUnaSolaCancionSeAvisa() async {
        engine.setRepeatMode(.all)
        engine.play(tracks("A"))
        await settle(3000)
        backend.setTime(199)
        await settle()
        let count = engine.readingCount
        backend.reachEnd()
        await clock.advance(milliseconds: 100)
        #expect(engine.readingCount > count)
        #expect(engine.position < 1)
        let again = engine.readingCount
        await clock.advance(by: .seconds(2))
        #expect(engine.readingCount > again, "otra vez cuando el reloj ya es de fiar")
    }

    @Test func releerLaPosicionTrasUnSaltoDeFueraSinAviso() async {
        engine.play(tracks("AB"))
        await settle(3000)
        backend.setTime(120)
        let count = engine.readingCount
        engine.refreshPosition()
        await clock.advance(milliseconds: 50)
        #expect(engine.readingCount == count + 1)
        #expect(engine.position > 120 && engine.position < 121)
        let reads = backend.blockingReads
        _ = engine.position
        #expect(backend.blockingReads == reads, "recién leída, no se vuelve a preguntar")
    }

    @Test func enReposoNoSeLeeNada() async {
        engine.play(tracks("AB"))
        await clock.advance(by: .seconds(5))
        let count = engine.readingCount
        #expect(clock.pendingSleeps == 0)
        await clock.advance(by: .seconds(60))
        #expect(engine.readingCount == count)
    }

    @Test func siElServicioSeCierraSeReanudaPorDondeIba() async {
        engine.play(tracks("AB"))
        await clock.advance(by: .seconds(40))
        backend.crash()
        await clock.advance(milliseconds: 100)
        #expect(engine.lastError == .serviceInterrupted)
        #expect(engine.position > 39 && engine.position < 41)
        engine.resume()
        await settle()
        #expect(engine.status == .playing)
        #expect(engine.position > 39 && engine.position < 43)
    }

    /// La cola nueva se prepara, se mueve y suena: pausada antes de moverse, el sistema está al principio.
    @Test(arguments: [100, 3000]) func pausarMientrasSeRecuperaNoPierdeLaPosicion(wait: Int) async {
        engine.play(tracks("AB"))
        await clock.advance(by: .seconds(40))
        backend.crash()
        await clock.advance(milliseconds: 100)
        let position = engine.position
        #expect(position > 39)
        backend.loadDelay = .milliseconds(800)
        engine.resume()
        await clock.advance(milliseconds: 200)
        engine.pause()
        #expect(engine.position == position)
        await clock.advance(milliseconds: wait)
        #expect(engine.position == position && engine.status == .paused && !backend.isPlaying)
        engine.resume()
        await settle()
        #expect(engine.status == .playing)
        #expect(backend.time >= position && backend.time < position + 3)
    }

    /// Si ya ha empezado, vale lo que diga el sistema: ni retrocede ni hace falta cargarla otra vez.
    @Test func pausarRecienRecuperadaSigueConLaMismaCola() async {
        engine.play(tracks("AB"))
        await clock.advance(by: .seconds(40))
        backend.crash()
        await clock.advance(milliseconds: 100)
        engine.resume()
        await clock.advance(milliseconds: 500)
        #expect(engine.status == .playing && engine.hasPendingOrder)
        engine.pause()
        backend.clearLog()
        engine.resume()
        await settle()
        #expect(engine.status == .playing && !backend.log.contains { $0.hasPrefix("cola") })
        #expect(backend.time > 40)
    }

    // MARK: Órdenes que se quedan a medias

    /// Antes la orden se quedaba puesta: «cargando» para siempre, y al pasar el ratón por otra
    /// canción el hilo principal se quedaba dando vueltas.
    @Test func unaInterrupcionSueltaLaOrden() async {
        backend.playError = NSError(domain: PlayerError.playerDomain, code: 2)
        engine.play(tracks("AB"))
        await clock.advance(milliseconds: 100)
        #expect(!engine.hasPendingOrder)
        #expect(engine.status == .paused)
        #expect(engine.lastError == nil)
        backend.playError = nil
        engine.prepare(track("X"))
        await settle()
        #expect(backend.text == "[A]XB")
        engine.resume()
        await settle()
        #expect(engine.status == .playing)
    }

    @Test func pararMientrasArrancaNoDejaNadaSonando() async {
        backend.loadDelay = .milliseconds(300)
        backend.ignoresCancellation = true
        engine.play(tracks("AB"))
        await clock.advance(milliseconds: 100)
        engine.stop()
        await clock.advance(by: .seconds(1))
        #expect(engine.status == .stopped)
        #expect(!backend.isPlaying)
    }

    @Test func pararBorraElError() async {
        backend.playError = NSError(domain: PlayerError.playerDomain, code: 6)
        engine.play(tracks("A"))
        await settle()
        #expect(engine.lastError != nil)
        engine.stop()
        #expect(engine.lastError == nil)
        #expect(engine.failureCount == 1)
    }

    @Test func detenerVuelveAlPrincipioYConservaLaCola() async {
        engine.play(tracks("ABC"), startingAt: 1)
        await settle()
        engine.seek(to: 40)
        await settle()
        engine.stopAtStart()
        await settle()
        #expect(engine.status == .paused && !backend.isPlaying && engine.position == 0 && engine.queue.text == "A|B|C")
        engine.resume()
        await settle()
        #expect(engine.status == .playing && backend.isPlaying && backend.time < 5 && engine.queue.text == "A|B|C")
    }

    /// Con el salto o la cola nueva aún sin mandar, el sistema sigue en la canción de antes.
    @Test func detenerMientrasCambiaDeCanciónSeQuedaEnLaNueva() async {
        engine.play(tracks("ABC"))
        await settle()
        engine.skipToNext()
        engine.stopAtStart()
        await settle()
        #expect(engine.status == .paused && !backend.isPlaying && engine.queue.text == "A|B|C" && engine.position == 0)
        engine.resume()
        await settle()
        #expect(engine.currentTrack?.id == "B" && backend.isPlaying && backend.time < 5)
    }

    @Test func detenerUnaEmisoraSoloLaCalla() async {
        engine.play([station])
        await settle()
        engine.stopAtStart()
        await settle()
        #expect(engine.status == .paused && !backend.isPlaying && engine.currentTrack?.id == station.id)
        engine.resume()
        await settle()
        #expect(backend.isPlaying)
    }

    @Test func pararVaciaLaCola() async {
        engine.play(tracks("AB"))
        await settle()
        engine.stop()
        #expect(engine.status == .stopped)
        #expect(engine.queue.isEmpty)
        #expect(engine.queue.history.ids == "A")
        await settle(100)
        #expect(engine.status == .stopped)
    }
}
