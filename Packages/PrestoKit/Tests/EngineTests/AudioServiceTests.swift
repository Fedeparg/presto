import Foundation
import Testing
@testable import Engine
@testable import EngineTestSupport

/// El motor con un servicio de audio que tarda en decir la posición, y a veces no contesta. Pase lo que pase, nada puede
/// parar el hilo principal esperándolo.
@MainActor
@Suite("El motor y lo que tarda el servicio de audio")
struct AudioServiceTests {
    let clock = ManualClock()
    let service: FakeService
    let engine: PlayerEngine

    init() {
        service = FakeService(clock: clock)
        engine = PlayerEngine(backend: service, clock: clock.engineClock)
    }

    private func settle() async { await clock.finishOrder(of: engine) }

    /// Suena la primera desde hace unos segundos.
    private func start(_ list: String = "ABCDE") async {
        engine.play(tracks(list))
        await clock.advance(by: .seconds(6))
        #expect(engine.status == .playing && service.isSounding && service.elapsed > 4)
        service.clearLog()
    }

    /// El motor y el servicio dicen lo mismo, y es esto.
    private func expect(_ song: String, _ range: ClosedRange<Double>, playing: Bool, _ location: SourceLocation = #_sourceLocation) {
        #expect(engine.lastError == nil && !engine.hasPendingOrder && engine.status == (playing ? .playing : .paused), sourceLocation: location)
        #expect(engine.currentTrack?.id == song && service.currentTitle?.title == song && service.isSounding == playing, sourceLocation: location)
        #expect(range.contains(engine.position) && range.contains(service.elapsed), "motor \(engine.position), servicio \(service.elapsed)", sourceLocation: location)
        #expect(service.hangs.isEmpty, sourceLocation: location)
    }

    private var moves: [String] { service.log.filter { $0.hasPrefix("mover") } }

    // MARK: Varias «siguiente» seguidas

    /// Cada «sonar» tarda en volver una carga entera, aunque la canción ya suene por el anterior.
    @Test("Pasando varias seguidas, deja de decir que carga al poco de sonar la pedida, sin esperar a que vuelva la orden", arguments: [(1, 350), (4, 350), (5, 350), (6, 350), (6, 430)])
    func manyNext(times: Int, gap: Int) async throws {
        await start("ABCDEFGHIJ")
        for i in 0..<times {
            if i > 0 { await clock.advance(milliseconds: gap) }
            engine.skipToNext()
        }
        let song = try #require(engine.currentTrack?.id)
        #expect(engine.status == .loading)
        let asked = clock.now
        var sounds: Double?, ends: Double?
        for _ in 0..<5000 where sounds == nil || ends == nil {
            await clock.advance(milliseconds: 1)
            let elapsed = (clock.now - asked).seconds
            if sounds == nil, service.isSounding, service.currentTitle?.title == song { sounds = elapsed }
            if ends == nil, engine.status == .playing {
                ends = elapsed
                #expect(abs(engine.position - service.elapsed) < 0.1, "y dice por dónde va")
            }
        }
        let late = try #require(ends) - #require(sounds)
        #expect(late >= 0 && late < (times == 1 ? 0.15 : 0.65), "\(late) s")
        await clock.advance(by: .seconds(4))
        expect(song, 3...12, playing: true)
    }

    // MARK: Una orden mientras otra espera noticias

    enum Gesture: CaseIterable { case pause, seek, click, pauseAndPlay }

    @Test("«Siguiente» dos veces muy rápido y otra cosa: manda la canción pedida, no la que lleva el sistema", arguments: Gesture.allCases)
    func nextNextAnd(_ gesture: Gesture) async {
        await start()
        engine.skipToNext()
        await clock.advance(milliseconds: 40)
        engine.skipToNext()
        await clock.advance(milliseconds: 20)
        switch gesture {
        case .pause: engine.pause()
        case .seek: engine.seek(to: 60)
        case .click: engine.play(tracks("CDE"))
        case .pauseAndPlay:
            engine.pause()
            await clock.advance(milliseconds: 20)
            engine.resume()
        }
        await clock.advance(by: .seconds(6))
        if gesture == .pause {
            #expect(engine.currentTrack?.id == "C" && engine.status == .paused && !service.isSounding && engine.lastError == nil)
            engine.resume()
            await clock.advance(by: .seconds(4))
        }
        expect("C", gesture == .seek ? 60...66 : 0...6.1, playing: true)
    }

    /// Con 40 ms entre los dos, el primero ya ha salido; a la vez, la entrada hay que nombrarla y se esperan noticias.
    @Test("En pausa, «siguiente» dos veces y sonar", arguments: [0, 40])
    func pausedNextNextAndPlay(gap: Int) async {
        await start()
        service.pushTime = .milliseconds(200)
        engine.pause()
        await clock.advance(milliseconds: gap == 0 ? 0 : 1000)
        engine.skipToNext()
        await clock.advance(milliseconds: gap)
        engine.skipToNext()
        await clock.advance(milliseconds: 20)
        engine.resume()
        await settle()
        expect("C", 0...4, playing: true)
    }

    @Test("En pausa, «siguiente» dos veces, mover y sonar")
    func pausedNextNextSeekAndPlay() async {
        await start()
        engine.pause()
        await clock.advance(by: .seconds(1))
        engine.skipToNext()
        await clock.advance(milliseconds: 40)
        engine.skipToNext()
        engine.seek(to: 60)
        #expect(engine.position == 60)
        await clock.advance(milliseconds: 500)
        #expect(engine.position == 60 && engine.status == .paused)
        engine.resume()
        await settle()
        expect("C", 60...64, playing: true)
    }

    @Test("Pausar con el salto esperando noticias: se queda en el sitio pedido y no hace falta otra cola")
    func pauseWhileASeekWaits() async {
        await start()
        engine.pause()
        await clock.advance(by: .seconds(1))
        service.pushTime = .milliseconds(200)
        engine.resume()
        await clock.advance(milliseconds: 20)
        engine.seek(to: 60)
        await clock.advance(milliseconds: 20)
        #expect(moves.isEmpty, "espera a la respuesta de sonar")
        engine.pause()
        #expect(engine.position == 60)
        await clock.advance(by: .seconds(2))
        expect("A", 60...60, playing: false)
        engine.resume()
        await settle()
        expect("A", 60...64, playing: true)
        #expect(!service.log.contains { $0.hasPrefix("cola") })
    }

    @Test("Un salto que ya ha salido no se repite al pausar")
    func pauseAfterTheSeekLeft() async {
        await start()
        engine.seek(to: 60)
        await clock.advance(milliseconds: 100)
        engine.pause()
        await clock.advance(by: .seconds(1))
        #expect(moves == ["mover A 60"])
        expect("A", 60...61, playing: false)
    }

    /// Una tecla multimedia, o el Centro de Control. Pausar lo pausado borra la posición y no trae otra.
    @Test("Pausar desde fuera lo que ya está en pausa no deja el salto siguiente esperando")
    func pausedAgainFromOutside() async {
        await start()
        engine.pause()
        await clock.advance(by: .seconds(1))
        service.sendPause()
        #expect(!service.isPositionKnown)
        engine.seek(to: 60)
        await clock.advance(milliseconds: 100)
        #expect(moves == ["mover A 60"])
        await clock.advance(by: .seconds(1))
        expect("A", 60...60, playing: false)
    }

    // MARK: Pausar mientras carga

    enum WhileLoading: CaseIterable { case pauseAndSeek, seekAndPause, pauseAndNext }

    /// La orden de sonar no se para al cancelarla: acaba cuando la canción carga, y entonces suena.
    @Test("Pulsar una canción, pausar mientras carga y seguir tocando: no arranca sola", arguments: WhileLoading.allCases, [true, false])
    func pausedWhileLoading(_ gesture: WhileLoading, isFirst: Bool) async {
        if !isFirst { await start("VWXYZ") }
        engine.play(tracks("ABCDE"))
        switch gesture {
        case .pauseAndSeek:
            await clock.advance(milliseconds: 500)
            engine.pause()
            await clock.advance(milliseconds: 300)
            engine.seek(to: 60)
        case .seekAndPause:
            await clock.advance(milliseconds: 300)
            engine.seek(to: 60)
            await clock.advance(milliseconds: 100)
            engine.pause()
        case .pauseAndNext:
            await clock.advance(milliseconds: 100)
            engine.pause()
            engine.skipToNext()
        }
        await clock.advance(by: .seconds(5))
        let song = gesture == .pauseAndNext ? "B" : "A", place = gesture == .pauseAndNext ? 0.0 : 60
        #expect(!service.isSounding && engine.status == .paused && !engine.hasPendingOrder && engine.lastError == nil)
        #expect(engine.currentTrack?.id == song && engine.position == place)
        engine.resume()
        await settle()
        expect(song, place...place + 4, playing: true)
    }

    nonisolated static let loads = [300, 700, 1300, 2500]
    nonisolated static let pauses = [10, 50, 100, 200, 300, 600]

    /// Al poner la cola el sistema sigue diciendo que suena, por la canción de antes, y no es que la hayan reproducido desde
    /// fuera: cuando la nueva cargue hay que callarla, tarde lo que tarde.
    @Test("Con una sonando se pone otra lista y se pausa mientras carga: no suena ni dice que suena", arguments: loads, pauses)
    func pausedWhileTheOldOneStillCounts(load: Int, after: Int) async {
        // Pausar sin más, volver al principio («Detener») y la primera canción, sin nada sonando antes.
        for (isFirst, goesBack) in [(false, false), (false, true), (true, false), (true, true)] {
            let clock = ManualClock(), service = FakeService(clock: clock), engine = PlayerEngine(backend: service, clock: clock.engineClock)
            if !isFirst {
                engine.play(tracks("ABCDE"))
                await clock.advance(by: .seconds(6))
            }
            service.loadTime = .milliseconds(load)
            service.clearLog()
            engine.play(tracks("XYZ"), startingAt: 1)
            await clock.advance(milliseconds: after)
            engine.pause()
            if goesBack { engine.seek(to: 0) }
            var sounding = 0, shown = 0
            // Más que cualquier plazo del motor: tampoco puede acabar en un aviso.
            for _ in 0..<2000 {
                await clock.advance(milliseconds: 10)
                if service.isSounding { sounding += 1 }
                if engine.status != .paused { shown += 1 }
            }
            let what: Comment = "primera \(isFirst), al principio \(goesBack): \(service.log)"
            #expect(sounding == 0 && shown == 0 && engine.failureCount == 0 && !engine.hasPendingOrder, what)
            #expect(service.log.count { $0.hasPrefix("cola") } == 1 && engine.currentTrack?.id == "Y" && engine.position < 1, what)
            engine.resume()
            await clock.advance(by: .seconds(5))
            #expect(engine.status == .playing && service.isSounding && service.currentTitle?.title == "Y" && engine.failureCount == 0, what)
        }
    }

    /// El sistema dice que suena un poco antes de que vuelva la orden: es por ella, no desde fuera.
    @Test("Pausada mientras carga, suena un momento antes de que vuelva la orden: se calla, y nunca dice que suena", arguments: [true, false])
    func pausedAndTheOrderReturnsLate(isFirst: Bool) async {
        service.canPlayWhileLoading = false
        if !isFirst { await start() }
        (service.playTime, service.returnTime) = (.milliseconds(300), .milliseconds(150))
        engine.play(tracks("XYZ"))
        await clock.advance(milliseconds: 1400)
        #expect(service.log.last == "sonar" && !service.isSounding, "ya se le ha mandado, y aún no suena")
        engine.pause()
        for _ in 0..<400 {
            await clock.advance(milliseconds: 10)
            #expect(engine.status == .paused)
        }
        #expect(service.heard.last == "X" && !service.isSounding && engine.failureCount == 0)
    }

    @Test("Pausar mientras carga y reanudar: lo que se haga después desde fuera se recoge en el acto")
    func resumedAfterPausingWhileLoading() async {
        engine.play(tracks("ABC"))
        await clock.advance(milliseconds: 100)
        engine.pause()
        await clock.advance(milliseconds: 100)
        engine.resume()
        await settle()
        #expect(engine.status == .playing)
        service.changeOutside(by: 1)
        await clock.advance(milliseconds: 50)
        #expect(engine.currentTrack?.id == "B" && engine.status == .playing)
    }

    /// Las teclas, los auriculares o el Centro de Control, justo después de la pausa, mientras carga o mucho después.
    @Test("Pausar mientras carga y reproducir desde fuera: suena, y lo dice", arguments: loads, [0, 20, 200, 700, 3000])
    func externalPlayAfterPausingWhileLoading(load: Int, after: Int) async {
        for goesBack in [false, true] {
            let clock = ManualClock(), service = FakeService(clock: clock), engine = PlayerEngine(backend: service, clock: clock.engineClock)
            engine.play(tracks("ABCDE"))
            await clock.advance(by: .seconds(6))
            service.loadTime = .milliseconds(load)
            service.clearLog()
            engine.play(tracks("XYZ"), startingAt: 1)
            await clock.advance(milliseconds: 100)
            engine.pause()
            if goesBack { engine.seek(to: 0) }
            await clock.advance(milliseconds: after)
            Task { try? await service.sendPlay() }
            await clock.advance(by: .seconds(6))
            let what: Comment = "al principio \(goesBack): \(service.log)"
            #expect(engine.status == .playing && service.isSounding && engine.currentTrack?.id == "Y" && engine.failureCount == 0, what)
            #expect(service.log.count { $0.hasPrefix("cola") } == 1 && abs(engine.position - service.elapsed) < 0.1, what)
        }
    }

    /// Si el sistema dice que suena desde que se lo piden, aunque esté cargando, al volver la orden ya no se calla.
    @Test("Reproducir desde fuera mientras carga, y el sistema lo dice en el acto: no se calla al acabar de cargar")
    func externalPlayShownWhileLoading() async {
        engine.play(tracks("ABC"))
        await clock.advance(milliseconds: 100)
        engine.pause()
        await clock.advance(milliseconds: 300)
        Task { try? await service.sendPlay() }
        service.showPlaying()
        await clock.advance(milliseconds: 500)
        #expect(engine.status == .playing)
        await clock.advance(by: .seconds(3))
        #expect(engine.status == .playing && service.isSounding && engine.failureCount == 0)
    }

    enum SeekWhileLoading: CaseIterable { case playing, prepared, resumed, twice, replaced, paused, thenPaused, preparedAndPaused }

    @Test("Mover la barra antes de que la cola esté cargada, si el sistema no hace caso: acaba en el sitio pedido", arguments: SeekWhileLoading.allCases, [true, false])
    func seekWhileLoading(_ gesture: SeekWhileLoading, isFirst: Bool) async {
        if !isFirst { await start("VWXYZ") }
        service.ignoresSeeksWhileLoading = true
        if gesture == .prepared || gesture == .preparedAndPaused {
            engine.stop()
            engine.prepare(track("A"))
            await clock.advance(milliseconds: 200)
        }
        if gesture == .replaced {
            // Lo que cargue esta no dice nada de la siguiente.
            engine.play(tracks("MNO"))
            await clock.advance(milliseconds: 800)
        }
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: gesture == .replaced ? 700 : 300)
        if [.paused, .resumed, .replaced, .preparedAndPaused].contains(gesture) {
            engine.pause()
            await clock.advance(milliseconds: 100)
        }
        if gesture == .resumed {
            engine.resume()
            await clock.advance(milliseconds: 20)
        }
        if gesture == .twice {
            engine.seek(to: 30)
            await clock.advance(milliseconds: 100)
        }
        engine.seek(to: 60)
        #expect(engine.position == 60)
        if gesture == .thenPaused {
            await clock.advance(milliseconds: 100)
            engine.pause()
        }
        await clock.advance(by: .seconds(6))
        #expect(engine.lastError == nil)
        if [.paused, .thenPaused, .replaced, .preparedAndPaused].contains(gesture) {
            #expect(engine.status == .paused && !service.isSounding && engine.position == 60)
            engine.resume()
            await settle()
        }
        expect("A", 60...66, playing: true)
    }

    /// Avanza y apunta por qué segundos se ha oído la canción.
    private func listen(for duration: Duration) async -> [Double] {
        var heard: [Double] = []
        for _ in 0..<Int(duration.seconds * 100) {
            await clock.advance(milliseconds: 10)
            if service.isSounding { heard.append(service.elapsed) }
        }
        return heard
    }

    enum Before: CaseIterable { case nothing, another, nothingAndWaits, anotherAndWaits }

    /// Visto con el reproductor de Apple: la ventana se paraba de 0,6 a 1 s. También cuando no se puede dejar dada la orden
    /// de sonar (`Waits`).
    @Test("Mover la barra mientras carga: se ve en el acto, no se mueve nada hasta que carga y suena desde ahí, sin oírse el principio", arguments: [[60], [30, 90, 60], [60, 0, 60], [60, 0]], Before.allCases)
    func seekWaitsForTheQueue(_ places: [Double], before: Before) async {
        let waits = before == .nothingAndWaits || before == .anotherAndWaits
        service.canPlayWhileLoading = !waits
        if before == .another || before == .anotherAndWaits { await start("VWXYZ") }
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: 300)
        for place in places {
            let readings = engine.readingCount
            engine.seek(to: place)
            #expect(engine.position == place && engine.status == .loading && engine.readingCount > readings)
            await clock.advance(milliseconds: 80)
            #expect(engine.position == place && engine.status == .loading)
        }
        let place = places.last!
        // Una sola pausa, para quitar la orden de sonar que ya estaba dada.
        let loading = ["cola ABC"] + (waits ? ["preparar"] : ["preparar y sonar", "pausa"])
        #expect(service.log == loading)
        let heard = await listen(for: .seconds(4))
        #expect(service.log == loading + (place > 0 ? ["mover A 60"] : []) + ["sonar"])
        #expect(heard.first.map { $0 >= place && $0 < place + 0.1 } == true)
        expect("A", place + 2...place + 4, playing: true)
    }

    // MARK: La orden de sonar, mientras carga

    @Test("Suena en cuanto carga, aunque la app tarde en enterarse", arguments: [0, 40, 400], [true, false])
    func soundsAsSoonAsItLoads(late: Int, isFirst: Bool) async {
        if !isFirst { await start("VWXYZ") }
        service.prepareReturnTime = .milliseconds(late)
        engine.play(tracks("ABCDE"))
        let asked = clock.now
        var soundsAt: Double?
        for _ in 0..<3000 where soundsAt == nil {
            await clock.advance(milliseconds: 1)
            if service.isSounding { soundsAt = (clock.now - asked).seconds }
        }
        #expect(soundsAt.map { $0 < service.loadTime.seconds + 0.01 } == true, "\(soundsAt ?? -1) s")
        await clock.advance(by: .seconds(3))
        expect("A", 2...4, playing: true)
        #expect(service.log == ["cola ABC", "preparar y sonar"])
    }

    @Test("Sin poder dejarla dada, se espera a que cargue, como antes")
    func waitsWhenItCannotBeQueued() async {
        service.canPlayWhileLoading = false
        engine.play(tracks("ABCDE"))
        await settle()
        expect("A", 0...2, playing: true)
        #expect(service.log == ["cola ABC", "preparar", "sonar"])
    }

    @Test("Si el servicio pierde la orden de sonar mientras carga, suena igual al acabar")
    func playsIfTheOrderIsLost() async {
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: 300)
        service.forgetPlay()
        await clock.advance(by: .seconds(4))
        expect("A", 2...4, playing: true)
        #expect(service.log == ["cola ABC", "preparar y sonar", "sonar ya"])
    }

    @Test("Una emisora también suena en cuanto carga, y pausarla mientras carga la calla", arguments: [true, false])
    func stationWhileLoading(pauses: Bool) async {
        engine.play([PlayableTrack(id: "R", kind: .station, playParams: .init(id: "R", kind: "radioStation"), title: "R")])
        await clock.advance(milliseconds: 300)
        if pauses { engine.pause() }
        await clock.advance(by: .seconds(4))
        #expect(service.isSounding == !pauses && engine.status == (pauses ? .paused : .playing))
        #expect(Set(service.log) == Set(["cola R", "preparar y sonar"]).union(pauses ? ["pausa"] : []), "\(service.log)")
    }

    @Test("Reanudar sin que llegue a sonar no pierde el segundo por el que iba", arguments: [0, 150, 400])
    func resumingInSilenceKeepsThePlace(stale: Int) async {
        await start()
        service.staleTime = .milliseconds(stale)
        engine.pause()
        await clock.advance(milliseconds: 50)
        engine.skipToNext()
        await clock.advance(milliseconds: 50)
        engine.seek(to: 80)
        await clock.advance(milliseconds: 120)
        service.isSilent = true
        engine.resume()
        await clock.advance(by: .seconds(30))
        let shown = engine.position
        service.isSilent = false
        engine.resume()
        await clock.advance(by: .seconds(5))
        #expect(shown > 79 && service.elapsed > 79, "enseña \(shown) y reanuda en \(service.elapsed), \(engine.status) \(service.log)")
    }

    // MARK: Pasar canciones

    /// Con cada salto se retocaba la cola, y el siguiente la encontraba recién cambiada y ponía una nueva.
    @Test("«Siguiente» cada poco: saltan todas dentro de la cola que ya tiene el sistema", arguments: [60, 150, 300, 450, 700, 1200])
    func skippingAlong(every pause: Int) async {
        engine.play(tracks("ABCDEFGH"))
        await clock.advance(by: .seconds(6))
        service.clearLog()
        for title in "BCDE".map(String.init) {
            engine.skipToNext()
            await clock.advance(milliseconds: pause)
            #expect(engine.currentTrack?.title == title)
        }
        await clock.advance(by: .seconds(1))
        #expect(!service.log.contains { $0.hasPrefix("cola") }, "\(service.log)")
        #expect(service.currentTitle?.title == "E" && engine.status == .playing)
        #expect(service.earlyJumps.isEmpty && service.hangs.isEmpty)
    }

    @Test("«Siguiente» con la anterior aún sin sonar sale en el acto")
    func secondSkipLeavesAtOnce() async {
        engine.play(tracks("ABCDEFGH"))
        await clock.advance(by: .seconds(6))
        service.clearLog()
        engine.skipToNext()
        await clock.advance(milliseconds: 20)
        engine.skipToNext()
        #expect(service.log == ["siguiente", "sonar", "siguiente", "sonar"])
        await clock.advance(milliseconds: 20)
        engine.skipToPrevious()
        await clock.advance(by: .seconds(1))
        #expect(service.log.contains("anterior") && service.currentTitle?.title == "B" && engine.currentTrack?.title == "B")
    }

    /// De una lista al botón de «siguiente» se pasa por encima de filas que se preparan y se dejan.
    @Test("El ratón deja una fila y se pulsa «siguiente»: no espera", arguments: [5, 50, 200, 400, 900])
    func skippingAfterHover(pause: Int) async {
        engine.play(tracks("ABCDEFGH"))
        await clock.advance(by: .seconds(6))
        engine.prepare(track("Z"))
        await clock.advance(milliseconds: 600)
        engine.cancelPreparation()
        service.clearLog()
        await clock.advance(milliseconds: pause)
        engine.skipToNext()
        #expect(service.log == ["elegir B", "sonar"])
        await clock.advance(by: .seconds(4))
        #expect(service.heard == ["B"] && engine.currentTrack?.title == "B" && engine.status == .playing)
        #expect(service.entries.map(\.id).joined().hasSuffix("ABCDEF"), "\(service.entries.map(\.id))")
        #expect(service.earlyJumps.isEmpty && service.hangs.isEmpty)
    }

    @Test("«Siguiente» recién cambiada la cola espera lo que falte, sin poner otra", arguments: [10, 100, 300])
    func skippingAfterEdit(pause: Int) async {
        engine.play(tracks("ABCDEFGH"))
        await clock.advance(by: .seconds(6))
        engine.playNext([track("Z")])
        await clock.advance(milliseconds: 40 + pause)
        service.clearLog()
        engine.skipToNext()
        await clock.advance(by: .seconds(1))
        #expect(service.log == ["siguiente", "sonar"] && service.heard == ["Z"] && service.earlyJumps.isEmpty)
    }

    /// El dueño lo cerró así: muchas «siguiente» seguidas y pausar.
    @Test("Siguiente, anterior, pausa y clic sin parar: ningún cambio de la cola cierra el servicio", arguments: 0..<60)
    func mashing(seed: Int) async {
        var random = SeededRNG(state: UInt64(seed))
        service.editTime = .milliseconds([20, 45, 300].randomElement(using: &random)!)
        service.echoTime = .milliseconds([10, 60, 400].randomElement(using: &random)!)
        service.nextTime = .milliseconds([0, 10, 120].randomElement(using: &random)!)
        service.loadTime = .milliseconds([80, 600, 1300].randomElement(using: &random)!)
        let songs = tracks("ABCDEFGHIJKLMNOP")
        engine.play(songs)
        for _ in 0..<60 {
            await clock.advance(milliseconds: [0, 5, 30, 90, 200, 400, 900, 2500].randomElement(using: &random)!)
            switch Int.random(in: 0..<12, using: &random) {
            case 0..<5: engine.skipToNext()
            case 5, 6: engine.skipToPrevious()
            case 7, 8: engine.togglePlayPause()
            case 9: engine.play(songs, startingAt: .random(in: 0..<songs.count, using: &random))
            case 10: engine.prepare(songs.randomElement(using: &random)!)
            default: engine.playNext([songs.randomElement(using: &random)!])
            }
        }
        #expect(service.aborts.isEmpty && service.hangs.isEmpty && service.earlyJumps.isEmpty)
        // Y al parar, suena lo que se ve.
        engine.resume()
        await clock.advance(by: .seconds(8))
        #expect(engine.status == .playing && service.isSounding && service.currentTitle?.title == engine.currentTrack?.title)
    }

    enum Silencer: CaseIterable { case pause, stopAtStart, stop }

    @Test("Callarla mientras carga: no suena al acabar, por mucho que la orden ya estuviera dada", arguments: Silencer.allCases, [0, 1, 2, 100, 900, 1290])
    func silencedWhileLoading(_ gesture: Silencer, after: Int) async {
        await start("VWXYZ")
        service.playTime = .milliseconds(100)
        engine.play(tracks("ABCDE"))
        if after > 0 { await clock.advance(milliseconds: after) }
        switch gesture {
        case .pause: engine.pause()
        case .stopAtStart: engine.stopAtStart()
        case .stop: engine.stop()
        }
        #expect(await listen(for: .seconds(5)).isEmpty && !service.heard.contains("A"), "\(service.log)")
        #expect(engine.status == (gesture == .stop ? .stopped : .paused) && engine.failureCount == 0 && service.hangs.isEmpty)
    }

    /// Lo peor: la canción ya está lista y sonando, y a la app no le ha llegado. Se calla en el acto.
    @Test("Callarla o moverla cuando ya ha cargado pero la app no lo sabe", arguments: [true, false])
    func gestureBetweenLoadingAndKnowing(moves: Bool) async {
        await start("VWXYZ")
        (service.playTime, service.prepareReturnTime) = (.milliseconds(100), .milliseconds(400))
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: 1350)
        if moves { engine.seek(to: 60) } else { engine.pause() }
        let heard = await listen(for: .seconds(5))
        if moves {
            #expect(heard.first.map { $0 >= 60 } == true, "\(heard.first ?? -1)")
            expect("A", 62...66, playing: true)
        } else {
            #expect(heard.isEmpty && engine.status == .paused && engine.failureCount == 0)
        }
    }

    @Test("Otra canción mientras carga una: la primera no se oye ni un momento", arguments: [1, 2, 20, 300, 1200], [true, false])
    func anotherSongWhileLoading(after: Int, next: Bool) async {
        await start("VWXYZ")
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: after)
        if next { engine.skipToNext() } else { engine.play(tracks("MNO")) }
        await clock.advance(by: .seconds(6))
        #expect(!service.heard.contains("A"), "\(service.heard) \(service.log)")
        expect(next ? "B" : "M", 3...6, playing: true)
    }

    @Test("Callada mientras carga, la siguiente que se pulse no manda otra pausa", arguments: [Silencer.pause, .stop])
    func oneSilenceIsEnough(_ gesture: Silencer) async {
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: 300)
        if gesture == .pause { engine.pause() } else { engine.stop() }
        await clock.advance(milliseconds: 100)
        #expect(service.log.last == "pausa")
        service.clearLog()
        engine.play(tracks("MNO"))
        await clock.advance(by: .seconds(4))
        #expect(service.log.first == "cola MNO")
        expect("M", 1...4, playing: true)
    }

    // MARK: Lo que dice el sistema de la canción de antes

    /// Visto con el reproductor de Apple: pausando a los 10 ms de elegir otra, motor y barra decían 140 ms que sonaba.
    @Test("Elegir otra y pausar enseguida: no dice que suena, aunque el sistema lo diga aún por la de antes", arguments: [1, 10, 60, 300], [0, 200, 290])
    func pausedRightAfterJumping(after: Int, lag: Int) async {
        for isClick in [true, false] {
            engine.stop()
            await start()
            (service.playingLag, service.changeTime) = (.milliseconds(lag), .milliseconds(70))
            if isClick { engine.play(tracks("ABCDE"), startingAt: 1) } else { engine.skipToNext() }
            await clock.advance(milliseconds: after)
            engine.pause()
            var shown = 0
            for _ in 0..<100 {
                await clock.advance(milliseconds: 10)
                if engine.status != .paused { shown += 10 }
            }
            #expect(shown == 0 && !service.isSounding, "clic \(isClick): \(shown) ms, \(service.log)")
            expect("B", 0...0.5, playing: false)
            service.playingLag = .zero
        }
    }

    @Test("Pausada justo después de saltar, lo que se ponga a sonar desde fuera se recoge")
    func outsidePlayAfterPausingAJump() async {
        await start()
        (service.playingLag, service.changeTime) = (.milliseconds(200), .milliseconds(70))
        engine.skipToNext()
        await clock.advance(milliseconds: 10)
        engine.pause()
        await clock.advance(milliseconds: 1500)
        Task { try? await service.sendPlay() }
        await clock.advance(by: .seconds(2))
        expect("B", 1...3, playing: true)
    }

    // MARK: «Siguiente» desde fuera mientras carga

    @Test("«Siguiente» desde fuera mientras carga: suena esa, y no es ningún error", arguments: [100, 600, 1200], [true, false])
    func outsideNextWhileLoading(after: Int, isFirst: Bool) async {
        if !isFirst { await start("VWXYZ") }
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: after)
        service.changeOutside(by: 1)
        await clock.advance(by: .seconds(8))
        expect("B", 5...9, playing: true)
        #expect(engine.failureCount == 0 && !engine.queue.history.contains { $0.track.id == "A" }, "\(service.log)")
    }

    @Test("«Siguiente» desde fuera mientras carga y mover la barra: no se mueve la que no es", arguments: [true, false], [100, 600, 1200])
    func outsideNextAndSeekWhileLoading(seeksFirst: Bool, after: Int) async {
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: after)
        if seeksFirst { engine.seek(to: 60) }
        await clock.advance(milliseconds: 20)
        service.changeOutside(by: 1)
        await clock.advance(milliseconds: 20)
        if !seeksFirst { engine.seek(to: 60) }
        await clock.advance(by: .seconds(10))
        expect("A", 62...70, playing: true)
        #expect(!moves.contains { $0.hasPrefix("mover B") } && engine.failureCount == 0, "\(service.log)")
    }

    @Test("Movida desde fuera justo después de moverla aquí: manda la de fuera", arguments: [30, 100, 300, 600, 900])
    func outsideSeekAfterSeek(after: Int) async {
        await start()
        engine.seek(to: 60)
        await clock.advance(milliseconds: after)
        service.sendPosition(120)
        await clock.advance(by: .seconds(5))
        expect("A", 124...126, playing: true)
    }

    @Test("Dos saltos seguidos que el sistema pierde: se repite el último, aunque al darlo ya se enseñara el sitio del primero")
    func twoLostSeeks() async {
        await start()
        service.ignoresSeeks = true
        engine.seek(to: 60)
        await clock.advance(milliseconds: 2)
        engine.seek(to: 120)
        await clock.advance(milliseconds: 100)
        service.ignoresSeeks = false
        await clock.advance(by: .seconds(5))
        expect("A", 122...126, playing: true)
    }

    @Test("Dos «siguiente» desde fuera mientras carga con la barra movida: se rehace una vez, y luego manda el sistema")
    func outsideNextTwiceWhileLoading() async {
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: 100)
        engine.seek(to: 60)
        service.changeOutside(by: 1)
        for _ in 0..<300 where service.log.filter({ $0.hasPrefix("cola") }).count < 2 { await clock.advance(milliseconds: 10) }
        await clock.advance(milliseconds: 300)
        service.changeOutside(by: 1)
        await clock.advance(by: .seconds(8))
        expect("B", 4...8, playing: true)
        #expect(service.log.filter { $0.hasPrefix("cola") }.count == 2 && moves.isEmpty && engine.failureCount == 0, "\(service.log)")
    }

    /// Cuenta el reloj de la canción nueva, y el de una que acaba de empezar se le parece.
    @Test("Mientras carga no dice que suena, aunque la de antes acabe de empezar y el sistema lo siga diciendo")
    func notPlayingWhileLoading() async {
        service.oldStopsAfter = nil
        engine.play(tracks("VWXYZ"))
        for _ in 0..<300 where !service.isPlaying { await clock.advance(milliseconds: 10) }
        engine.play(tracks("ABCDE"))
        for _ in 0..<125 {
            await clock.advance(milliseconds: 10)
            #expect(engine.status == .loading && engine.position == 0)
        }
        await settle()
        expect("A", 0...2, playing: true)
    }

    @Test("Si el sistema se queja de la primera y aun así suena, la siguiente no manda pausar")
    func complaintLeavesNothingQueued() async {
        (service.mismatches, service.loadTime) = (1, .milliseconds(200))
        engine.play(tracks("ABCDE"))
        await clock.advance(by: .seconds(6))
        expect("A", 3...6, playing: true)
        service.clearLog()
        engine.play(tracks("MNO"))
        await clock.advance(by: .seconds(4))
        #expect(service.log == ["cola MNO", "preparar y sonar"])
        expect("M", 1...4, playing: true)
    }

    @Test("Detener con una cola cargando, preparar otra con el ratón, pulsarla y mover la barra: no se espera al servicio", arguments: [100, 400, 800], [200, 500, 700])
    func stopPrepareClickAndSeek(stop: Int, hover: Int) async {
        for after in [100, 300, 600, 900] {
            engine.play(tracks("VWXYZ"))
            await clock.advance(milliseconds: stop)
            engine.stop()
            engine.prepare(track("A"))
            await clock.advance(milliseconds: hover)
            engine.play(tracks("ABC"))
            await clock.advance(milliseconds: after)
            engine.seek(to: 60)
            await clock.advance(by: .seconds(5))
            expect("A", 62...66, playing: true)
            engine.stop()
            await clock.advance(by: .seconds(3))
        }
    }

    /// Pedir otra vez la misma cola hace que el servicio empiece de nuevo.
    @Test("Pausar y reanudar mientras carga, o pulsar la que se prepara con el ratón encima: se espera a la misma carga", arguments: [true, false])
    func joinsTheLoad(isPrepared: Bool) async {
        if isPrepared { engine.prepare(track("A")) } else { engine.play(tracks("ABCDE")) }
        await clock.advance(milliseconds: 600)
        if isPrepared {
            engine.play(tracks("ABCDE"))
        } else {
            engine.pause()
            await clock.advance(milliseconds: 100)
            engine.resume()
        }
        let asked = clock.now
        var soundsAt: Double?
        for _ in 0..<3000 where soundsAt == nil {
            await clock.advance(milliseconds: 1)
            if service.isSounding { soundsAt = (clock.now - asked).seconds }
        }
        #expect(soundsAt.map { $0 < 0.9 } == true, "\(soundsAt ?? -1) s")
        #expect(service.log.count { $0.hasPrefix("preparar") } == 1 && service.log.last == "sonar al cargar", "\(service.log)")
        await clock.advance(by: .seconds(3))
        expect("A", 2...4, playing: true)
    }

    enum AfterSeeking: CaseIterable { case pauseAndPlay, pauseSeekAndPlay, next, anotherSong, sameSong, previous }

    @Test("Mover la barra mientras carga y seguir tocando: manda lo último, y no se oye nada más", arguments: AfterSeeking.allCases, [20, 200, 600])
    func seekWhileLoadingAnd(_ gesture: AfterSeeking, after: Int) async {
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: 300)
        engine.seek(to: 60)
        await clock.advance(milliseconds: after)
        var song = "A", place = 60.0
        switch gesture {
        case .pauseAndPlay, .pauseSeekAndPlay:
            engine.pause()
            #expect(engine.position == 60)
            await clock.advance(milliseconds: 100)
            if gesture == .pauseSeekAndPlay {
                place = 90
                engine.seek(to: 90)
            }
            engine.resume()
        case .next: (song, place) = ("B", 0); engine.skipToNext()
        case .anotherSong: (song, place) = ("X", 0); engine.play(tracks("XYZ"))
        case .sameSong: place = 0; engine.play(tracks("ABCDE"))
        case .previous: place = 0; engine.skipToPrevious()
        }
        #expect(engine.position == place && engine.status == .loading && engine.currentTrack?.id == song)
        let heard = await listen(for: .seconds(4))
        #expect(service.heard == [song] && heard.first.map { $0 >= place && $0 < place + 0.1 } == true, "\(service.log)")
        expect(song, place + 1...place + 4, playing: true)
    }

    /// Sin la barra de por medio, «siguiente» en la cola que carga también nombraba la entrada, y se paraba igual.
    @Test("«Siguiente», otra fila y la misma canción mientras carga la primera: nada espera al servicio", arguments: [20, 200, 600], [true, false])
    func movingAlongTheQueueWhileLoading(after: Int, isFirst: Bool) async {
        if !isFirst { await start("VWXYZ") }
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: after)
        engine.skipToNext()
        await clock.advance(milliseconds: after)
        engine.skip(to: engine.queue.upcoming[1].id)
        #expect(engine.currentTrack?.id == "D")
        await clock.advance(by: .seconds(4))
        expect("D", 1...4, playing: true)
        #expect(service.heard == ["D"])
    }

    @Test("Pausar mientras carga, reanudar y mover la barra antes de que acabe: la misma cola, y sin oírse el principio")
    func seekAfterResumingWhileLoading() async {
        await start("VWXYZ")
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: 200)
        engine.pause()
        #expect(engine.position == 0, "y no por donde iba la de antes")
        await clock.advance(milliseconds: 100)
        #expect(engine.position == 0 && !engine.needsNewQueue)
        engine.resume()
        #expect(engine.position == 0)
        await clock.advance(milliseconds: 100)
        engine.seek(to: 60)
        let heard = await listen(for: .seconds(4))
        #expect(heard.first.map { $0 >= 60 && $0 < 60.1 } == true)
        #expect(service.log.count { $0.hasPrefix("cola") } == 1 && moves == ["mover A 60"])
        expect("A", 61...64, playing: true)
    }

    /// La primera acaba de cargar con la segunda ya puesta.
    @Test("Pulsar dos listas seguidas y pausar mientras carga la segunda: enseña su principio, y no por donde iba la de antes")
    func pauseAfterTwoClicks() async {
        await start("VWXYZ")
        engine.play(tracks("MNO"))
        await clock.advance(milliseconds: 1000)
        engine.play(tracks("ABC"))
        await clock.advance(milliseconds: 600)
        engine.pause()
        #expect(engine.position == 0)
        await clock.advance(by: .seconds(4))
        #expect(engine.position == 0 && engine.status == .paused && service.heard.isEmpty)
    }

    /// La que viene detrás en la cola que carga, con el salto esperando.
    @Test("Pausar mientras carga, pulsar la siguiente de la lista y mover la barra: suena desde ahí, sin oírse el principio")
    func seekInTheNextOneWhileLoading() async {
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: 400)
        engine.pause()
        await clock.advance(milliseconds: 100)
        engine.play(tracks("ABCDE"), startingAt: 1)
        await clock.advance(milliseconds: 100)
        engine.seek(to: 60)
        let heard = await listen(for: .seconds(4))
        #expect(service.heard == ["B"] && heard.first.map { $0 >= 60 && $0 < 60.1 } == true, "\(service.log)")
        expect("B", 61...64, playing: true)
    }

    @Test("«Siguiente», pausar y reanudar con la cola aún cargando: solo se oye la pedida", arguments: [(1, 1), (10, 50), (100, 100), (100, 700), (400, 400), (700, 20)], [true, false])
    func nextPauseAndResumeWhileLoading(gaps: (Int, Int), isFirst: Bool) async {
        if !isFirst { await start("VWXYZ") }
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: 200)
        engine.skipToNext()
        await clock.advance(milliseconds: gaps.0)
        engine.pause()
        await clock.advance(milliseconds: gaps.1)
        #expect(engine.currentTrack?.id == "B" && engine.position == 0 && engine.status == .paused)
        engine.resume()
        let asked = clock.now
        var soundsAt: Double?
        for _ in 0..<400 {
            await clock.advance(milliseconds: 10)
            if service.isSounding, soundsAt == nil { soundsAt = (clock.now - asked).seconds }
            #expect(engine.currentTrack?.id == "B")
        }
        #expect(service.heard == ["B"] && engine.failureCount == 0 && soundsAt.map { $0 < 1.4 } == true, "\(service.log)")
        expect("B", 2...5, playing: true)
    }

    @Test("Pulsando varias canciones seguidas, la última tarda lo mismo que pulsada sola", arguments: [1, 20, 150, 500, 1250, 1310], [true, false])
    func severalSongsInARow(gap: Int, isFirst: Bool) async {
        if !isFirst { await start("VWXYZ") }
        for list in ["ABC", "DEF", "GHI", "JKL", "MNO"] {
            // La orden sale con el clic.
            if list == "MNO" { service.clearLog() }
            engine.play(tracks(list))
            if list != "MNO" { await clock.advance(milliseconds: gap) }
        }
        let asked = clock.now
        var soundsAt: Double?
        for _ in 0..<4000 where soundsAt == nil {
            await clock.advance(milliseconds: 1)
            if service.isSounding, service.currentTitle?.title == "M" { soundsAt = (clock.now - asked).seconds }
        }
        #expect(soundsAt.map { $0 < service.loadTime.seconds + 0.02 } == true, "\(soundsAt ?? -1) s, \(service.log)")
        #expect(service.heard.last == "M" && !service.heard.contains { "ADGJ".contains($0) } || gap > 1300)
        #expect(service.log.filter { $0 != "pausa" } == ["cola MNO", "preparar y sonar"])
        await clock.advance(by: .seconds(3))
        expect("M", 2...4, playing: true)
    }

    /// El salto vuelve con otra cola ya puesta, y el «sonar» que lleva detrás no es para ella.
    @Test("«Siguiente» que tarda en volver, otra lista y mover la barra: no se oye el principio", arguments: [100, 400, 900])
    func lateNextWithAnotherQueueLoading(next: Int) async {
        await start()
        service.nextTime = .milliseconds(next)
        engine.skipToNext()
        await clock.advance(milliseconds: 50)
        engine.play(tracks("XYZ"))
        await clock.advance(milliseconds: next + 100)
        #expect(service.log.last == "preparar y sonar")
        engine.seek(to: 60)
        let heard = await listen(for: .seconds(4))
        #expect(heard.first.map { $0 >= 60 && $0 < 60.1 } == true && service.log.count { $0 == "sonar" } == 1, "\(service.log)")
        expect("X", 61...64, playing: true)
    }

    @Test("«Siguiente» que no ha vuelto, otra lista y «siguiente» desde fuera: se recoge, que ese salto era de la cola de antes")
    func outsideChangeWithANextStillOut() async {
        await start()
        service.nextTime = .seconds(20)
        engine.skipToNext()
        await clock.advance(milliseconds: 50)
        engine.play(tracks("XYZ"))
        await clock.advance(by: .seconds(5))
        service.changeOutside(by: 1)
        await clock.advance(milliseconds: 100)
        expect("Y", 0...1, playing: true)
    }

    @Test("Mover la barra casi al final mientras carga: se da por buena sin esperar a una confirmación que no cabe")
    func seekToTheEndWhileLoading() async {
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: 300)
        engine.seek(to: 199)
        await clock.advance(milliseconds: 1100)
        #expect(engine.status == .playing && !engine.hasPendingOrder && service.elapsed > 199 && moves == ["mover A 199"])
    }

    @Test("Pulsar la canción que se está preparando con el ratón encima y mover la barra: suena desde ahí, sin oírse el principio")
    func seekWhileThePreparedOneLoads() async {
        engine.prepare(track("A"))
        await clock.advance(milliseconds: 400)
        engine.play(tracks("ABCDE"))
        // Sin esperar ni a que la orden salga.
        engine.seek(to: 60)
        #expect(engine.position == 60 && engine.status == .loading)
        let heard = await listen(for: .seconds(4))
        #expect(heard.first.map { $0 >= 60 && $0 < 60.1 } == true && moves == ["mover A 60"])
        expect("A", 61...64, playing: true)
    }

    @Test("El servicio se cierra con el salto esperando a que cargue: se rehace, y suena desde el sitio pedido")
    func theServiceClosesWithASeekWaiting() async {
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: 300)
        engine.seek(to: 60)
        await clock.advance(milliseconds: 200)
        service.crash()
        #expect(engine.position == 60 && engine.status == .loading)
        await clock.advance(by: .seconds(5))
        #expect(service.log.count { $0.hasPrefix("cola") } == 2 && engine.failureCount == 0)
        expect("A", 60...64, playing: true)
    }

    @Test("Con el servicio callado, mover la barra mientras carga no lo espera: acaba en un error, y se sigue desde ahí")
    func silenceWithASeekWaiting() async {
        service.isSilent = true
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: 300)
        engine.seek(to: 60)
        await clock.advance(by: .seconds(40))
        #expect(service.hangs.isEmpty && engine.lastError != nil && engine.status == .paused && engine.position == 60)
        service.isSilent = false
        engine.resume()
        await settle()
        expect("A", 60...64, playing: true)
    }

    /// Con la tecla multimedia o el Centro de Control. El motor recordaba el sitio, y el sistema no sabe nada de él.
    @Test("Pausar mientras carga, mover la barra y reproducir desde fuera: suena desde el sitio elegido", arguments: [true, false])
    func externalPlayAfterMovingWhileLoading(seeksFirst: Bool) async {
        service.ignoresSeeksWhileLoading = true
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: 500)
        if seeksFirst {
            engine.seek(to: 60)
            await clock.advance(milliseconds: 400)
            engine.pause()
        } else {
            engine.pause()
            await clock.advance(milliseconds: 300)
            engine.seek(to: 60)
        }
        await clock.advance(by: .seconds(3))
        #expect(engine.status == .paused && engine.position == 60 && !service.isSounding)
        try? await service.sendPlay()
        await clock.advance(by: .seconds(4))
        expect("A", 60...64.1, playing: true)
        #expect(moves.last == "mover A 60")
    }

    @Test("Si desde fuera se pasa antes a otra canción, el sitio elegido no se le aplica")
    func externalPlayOfAnotherSong() async {
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: 500)
        engine.pause()
        await clock.advance(milliseconds: 300)
        engine.seek(to: 60)
        await clock.advance(by: .seconds(3))
        service.changeOutside(by: 1)
        try? await service.sendPlay()
        await clock.advance(by: .seconds(4))
        expect("B", 3...4.1, playing: true)
        #expect(moves.isEmpty)
    }

    /// Lo que cuesta recordar el sitio es otra cola al reanudar: solo si de verdad estaba cargando.
    @Test("En pausa, con la canción ya cargada, mover la barra no pide otra cola")
    func seekInPauseOnceLoaded() async {
        engine.play(tracks("ABCDE"))
        await clock.advance(milliseconds: 1500)
        #expect(engine.hasPendingOrder && service.isSounding, "cargada y sin confirmar")
        engine.pause()
        await clock.advance(milliseconds: 100)
        engine.seek(to: 60)
        await clock.advance(by: .seconds(1))
        expect("A", 60...60, playing: false)
        engine.resume()
        await settle()
        expect("A", 60...64, playing: true)
        #expect(service.log.count { $0.hasPrefix("cola") } == 1)
        // Lo mismo con una cola que se carga ya en pausa.
        engine.play(tracks("MNO"))
        engine.pause()
        engine.skipToNext()
        await clock.advance(by: .seconds(3))
        #expect(service.log.last { $0 != "pausa" } == "preparar" && !service.isSounding, "\(service.log)")
        service.clearLog()
        engine.seek(to: 60)
        await clock.advance(by: .seconds(1))
        engine.resume()
        await settle()
        #expect(engine.position > 60 && !service.log.contains { $0.hasPrefix("cola") }, "\(service.log)")
    }

    /// Lo que tarda en volver la orden de pasar a la siguiente son 200 ms. Si al volver se callara, faltaría un «sonar».
    @Test("«Siguiente», pausar y reanudar antes de que el salto acabe: suena la siguiente", arguments: [5, 30, 60, 120], [true, false])
    func resumeWhileGoingToTheNext(_ milliseconds: Int, pausesOnNext: Bool) async {
        await start()
        engine.seek(to: 100)
        await clock.advance(by: .seconds(3))
        (service.nextTime, service.pausesOnNext) = (.milliseconds(200), pausesOnNext)
        engine.skipToNext()
        await clock.advance(milliseconds: 20)
        engine.pause()
        await clock.advance(milliseconds: milliseconds)
        engine.resume()
        await clock.advance(by: .seconds(4))
        expect("B", 2...4.1, playing: true)
    }

    @Test("Pulsar otra canción y mover la barra antes de que el salto acabe: no se oye el principio de la nueva")
    func anotherSongWhileGoingToTheNext() async {
        await start()
        service.nextTime = .milliseconds(200)
        engine.skipToNext()
        await clock.advance(milliseconds: 50)
        engine.play(tracks("XYZ"))
        engine.seek(to: 60)
        await clock.advance(milliseconds: 1000)
        #expect(service.log == ["siguiente", "cola XYZ", "preparar y sonar", "pausa"] && !service.heard.contains("X"))
        await settle()
        #expect(engine.lastError == nil && engine.currentTrack?.id == "X" && engine.position > 60)
    }

    /// Nombrar la entrada en la cola que está cargando pararía el hilo principal hasta que acabe.
    @Test("«Siguiente» en pausa mientras se prepara otra cola en pausa: va con una nueva, sin esperar a nadie")
    func nextWhilePreparingInPause() async {
        await start()
        engine.pause()
        await clock.advance(by: .seconds(1))
        engine.play(tracks("VWXYZ"))
        // Pausar lo pausado borra la posición, y el servicio no manda otra.
        engine.pause()
        engine.skipToNext()
        await clock.advance(milliseconds: 500)
        #expect(service.log.last == "preparar")
        engine.skipToNext()
        await clock.advance(milliseconds: 1400)
        #expect(!engine.hasPendingOrder && service.log.filter { $0 != "pausa" }.suffix(2) == ["cola WXYZ", "preparar"], "\(service.log)")
        expect("X", 0...0, playing: false)
    }

    @Test("«Siguiente» en pausa, reanudar, pausar y mover mientras el salto acaba: no arranca sola")
    func pauseAfterResumingAPausedNext() async {
        await start()
        engine.pause()
        await clock.advance(by: .seconds(1))
        service.nextTime = .milliseconds(200)
        engine.skipToNext()
        await clock.advance(milliseconds: 50)
        (service.playTime, service.pushTime) = (.milliseconds(500), .milliseconds(300))
        engine.resume()
        await clock.advance(milliseconds: 560)
        engine.pause()
        engine.seek(to: 60)
        await clock.advance(milliseconds: 50)
        #expect(engine.hasPendingOrder, "el salto espera noticias, y el segundo «sonar» aún no ha vuelto")
        await clock.advance(by: .seconds(4))
        #expect(!service.isSounding && engine.status == .paused && !engine.hasPendingOrder && engine.position == 60)
    }

    @Test("Parar mientras el sistema va a la siguiente: no vuelve a sonar")
    func stopWhileGoingToTheNext() async {
        await start()
        service.nextTime = .milliseconds(200)
        engine.skipToNext()
        await clock.advance(milliseconds: 50)
        engine.stop()
        await clock.advance(by: .seconds(3))
        #expect(!service.log.contains("sonar") && !service.isSounding && engine.status == .stopped)
    }

    @Test("Pausar mientras el sistema va a la siguiente: no se le manda sonar después")
    func pauseWhileGoingToTheNext() async {
        await start()
        service.nextTime = .milliseconds(200)
        engine.skipToNext()
        await clock.advance(milliseconds: 50)
        #expect(service.log == ["siguiente"])
        engine.pause()
        await clock.advance(by: .seconds(3))
        #expect(!service.log.contains("sonar") && service.heard.isEmpty)
        expect("B", 0...0, playing: false)
        engine.resume()
        await settle()
        expect("B", 0...4, playing: true)
    }

    // MARK: La canción se acaba sola

    @Test("Un salto justo cuando la canción se acaba vuelve a ella", arguments: [0, 15])
    func seekAsTheSongEnds(_ milliseconds: Int) async {
        await start()
        service.endSong()
        await clock.advance(milliseconds: milliseconds)
        engine.seek(to: 100)
        await settle()
        expect("A", 100...104, playing: true)
    }

    /// El motor tarda unas centésimas en enterarse. Con fundido, la nueva va ya por el segundo 3.
    @Test("«Siguiente» justo cuando la canción se acaba: suena la siguiente, no la de después", arguments: [0, 15], [0, 3.05])
    func nextAsTheSongEnds(_ milliseconds: Int, position: Double) async {
        await start()
        service.endSong(nextAt: position)
        await clock.advance(milliseconds: milliseconds)
        engine.skipToNext()
        #expect(engine.currentTrack?.id == "B")
        await clock.advance(by: .seconds(4))
        expect("B", position + 3.9...position + 4.1, playing: true)
        #expect(service.heard == ["B"])
        // Y todo sigue en su sitio.
        engine.skipToNext()
        await settle()
        expect("C", 0...4, playing: true)
    }

    /// Las dos órdenes de fuera ya están hechas, y el motor aún no lo sabe.
    @Test("Un «siguiente» de fuera seguido de otro en la app lleva a la que se ve después", arguments: [1, 2])
    func nextAfterOneFromOutside(_ times: Int) async {
        await start()
        service.changeOutside(by: times)
        service.clearLog()
        engine.skipToNext()
        await clock.advance(by: .seconds(4))
        expect("B", 0...4.1, playing: true)
        // Si el sistema iba por otra, se nombra la entrada: un paso llevaría a la de al lado.
        #expect(service.heard == (times == 1 ? [] : ["B"]) && service.log.contains("elegir B") == (times == 2))
    }

    @Test("Reanudar o mover la barra mientras se espera para nombrar la entrada: manda la canción pedida", arguments: [Gesture.pauseAndPlay, .seek])
    func gestureWhileNamingTheEntry(_ gesture: Gesture) async {
        await start()
        service.changeOutside(by: 2)
        service.pushTime = .milliseconds(200)
        engine.pause()
        engine.skipToNext()
        await clock.advance(milliseconds: 50)
        #expect(engine.hasPendingOrder && !service.log.contains("elegir B"), "sin noticias desde la pausa, espera")
        if gesture == .seek { engine.seek(to: 60) }
        engine.resume()
        await clock.advance(by: .seconds(5))
        expect("B", gesture == .seek ? 60...65 : 0...5, playing: true)
        #expect(service.heard == ["C", "B"], "la C, solo la de fuera")
    }

    @Test("«Anterior» justo cuando la canción se acaba: vuelve al principio de la que se oía", arguments: [0, 15])
    func previousAsTheSongEnds(_ milliseconds: Int) async {
        await start()
        engine.skipToNext()
        await clock.advance(by: .seconds(6))
        service.endSong()
        await clock.advance(milliseconds: milliseconds)
        service.clearLog()
        engine.skipToPrevious()
        await clock.advance(by: .seconds(4))
        expect("B", 0...4, playing: true)
        #expect(service.heard == ["B"])
    }

    @Test("Un «anterior» de fuera seguido de otro en la app no retrocede dos")
    func previousAfterOneFromOutside() async {
        await start()
        engine.skipToNext()
        await clock.advance(by: .seconds(3))
        engine.skipToNext()
        await clock.advance(milliseconds: 1800)
        #expect(engine.currentTrack?.id == "C" && !engine.hasPendingOrder && engine.position < 3)
        service.changeOutside(by: -1)
        service.clearLog()
        engine.skipToPrevious()
        await clock.advance(by: .seconds(4))
        expect("B", 0...4.1, playing: true)
        #expect(service.heard.isEmpty)
    }

    @Test("Con una flecha pulsada, la canción se acaba y se pausa: no queda la siguiente en el segundo de esta")
    func pauseAfterTheSongEndedHoldingAKey() async {
        await start()
        engine.seek(to: 30)
        await clock.advance(milliseconds: 100)
        engine.seek(to: 195)
        service.endSong()
        await clock.advance(milliseconds: 50)
        engine.pause()
        #expect(engine.position == 195)
        await clock.advance(by: .seconds(3))
        expect("A", 195...195, playing: false)
        engine.resume()
        await clock.advance(milliseconds: 500)
        #expect(service.currentTitle?.title == "A" && service.isSounding && service.elapsed > 195)
    }

    @Test("Reanudar mientras la cola nueva todavía va hacia el sitio pedido")
    func resumeWhileTheNewQueueIsOnItsWay() async {
        await start()
        engine.seek(to: 30)
        await clock.advance(milliseconds: 100)
        engine.seek(to: 100)
        service.endSong()
        engine.pause()
        await clock.advance(milliseconds: 300)
        #expect(service.log.contains { $0.hasPrefix("cola") } && !moves.contains("mover A 100"))
        engine.resume()
        await settle()
        expect("A", 100...104, playing: true)
    }

    @Test("Pulsar otra canción mientras se carga una que empezaba a mitad: la nueva empieza por el principio")
    func clickWhileLoadingFromTheMiddle() async {
        await start()
        engine.play(tracks("XYZ"))
        engine.seek(to: 100)
        await clock.advance(milliseconds: 300)
        #expect(service.log.suffix(2) == ["preparar y sonar", "pausa"])
        engine.play(tracks("MNO"))
        await settle()
        expect("M", 0...4, playing: true)
        #expect(moves.isEmpty)
    }

    // MARK: Agrupar solo lo que es un mismo gesto

    @Test("«Anterior» y un salto en otra canción no esperan a nada, aunque se acabe de mover la barra")
    func onlyTheSameGestureIsGrouped() async {
        await start()
        engine.seek(to: 60)
        await clock.advance(milliseconds: 100)
        engine.skipToPrevious()
        await clock.advance(milliseconds: 20)
        #expect(moves == ["mover A 60", "mover A 0"])
        await settle()
        engine.seek(to: 60)
        engine.skipToNext()
        await clock.advance(milliseconds: 120)
        engine.seek(to: 70)
        await clock.advance(milliseconds: 20)
        #expect(moves.last == "mover B 70")
        await settle()
        expect("B", 70...74, playing: true)
    }

    @Test("Al soltar la flecha se sigue por donde ha llegado la barra mientras se esperaba, sin pasar del final ni comerse el principio", arguments: [100.0, 0, 199.5])
    func theBarDoesNotStepBack(_ target: Double) async {
        await start("AB")
        engine.seek(to: 30)
        await clock.advance(milliseconds: 80)
        engine.seek(to: target)
        await clock.advance(milliseconds: 251)
        let expected = target == 100 ? 100.25 : target
        #expect(abs(service.elapsed - expected) < 0.02, "\(service.elapsed)")
        // En pausa no corre nada.
        engine.pause()
        await clock.advance(by: .seconds(1))
        engine.seek(to: 30)
        engine.seek(to: 50)
        await clock.advance(by: .seconds(1))
        expect("A", 50...50, playing: false)
    }

    // MARK: El servicio no contesta

    @Test("Mover la posición con el servicio callado: si vuelve, se rehace solo")
    func silenceThatEnds() async {
        await start()
        engine.pause()
        service.isSilent = true
        await clock.advance(milliseconds: 100)
        engine.seek(to: 60)
        engine.resume()
        await clock.advance(by: .seconds(3))
        #expect(moves.isEmpty && engine.lastError == nil && engine.status == .loading && engine.position == 60)
        service.isSilent = false
        await clock.advance(by: .seconds(2))
        await settle()
        #expect(service.log.contains { $0.hasPrefix("cola") })
        expect("A", 60...64, playing: true)
    }

    @Test("Si no vuelve, acaba en un error, y se puede reanudar desde ahí")
    func silence() async {
        await start()
        engine.pause()
        service.isSilent = true
        await clock.advance(milliseconds: 100)
        engine.seek(to: 60)
        engine.resume()
        await clock.advance(by: .seconds(15))
        #expect(engine.lastError != nil && engine.status == .paused && engine.position == 60 && service.hangs.isEmpty)
        service.isSilent = false
        engine.resume()
        await settle()
        expect("A", 60...64, playing: true)
    }

    @Test("En pausa no molesta con un error: recuerda el sitio y sigue desde ahí")
    func silenceWhilePaused() async {
        await start()
        engine.pause()
        service.isSilent = true
        await clock.advance(milliseconds: 100)
        let readings = engine.readingCount
        engine.seek(to: 60)
        await clock.advance(by: .seconds(5))
        #expect(engine.lastError == nil && !engine.hasPendingOrder && engine.status == .paused && engine.position == 60 && service.hangs.isEmpty)
        #expect(engine.needsNewQueue && engine.readingCount > readings)
        service.isSilent = false
        engine.resume()
        await settle()
        expect("A", 60...64, playing: true)
    }

    /// Visto con el reproductor de Apple: sonaba bien, y la barra estuvo doce segundos cargando y acabó en error.
    @Test("Pausar, «siguiente», mover y sonar cuando el sistema aún dice el segundo de antes", arguments: [0, 50, 150, 400])
    func resumeWithAnOldPosition(stale: Int) async {
        await start()
        service.staleTime = .milliseconds(stale)
        engine.pause()
        await clock.advance(milliseconds: 50)
        engine.skipToNext()
        await clock.advance(milliseconds: 50)
        engine.seek(to: 80)
        await clock.advance(milliseconds: 120)
        engine.resume()
        await clock.advance(by: .seconds(3))
        expect("B", 82...84, playing: true)
    }

    /// El sistema tarda en cambiar de canción, y entretanto sigue en la de antes: no es que la hayan puesto desde fuera.
    @Test(
        "«Siguiente», pausar y reanudar antes de que el sistema cambie: se queda en la pedida, sin avisos",
        arguments: [100, 200, 400, 600, 1000], [(1, 50), (10, 10), (50, 100), (100, 100), (200, 200), (200, 400)])
    func quickNextPauseAndResume(next: Int, gaps: (Int, Int)) async {
        for pausesOnNext in [false, true] {
            let clock = ManualClock(), service = FakeService(clock: clock), engine = PlayerEngine(backend: service, clock: clock.engineClock)
            engine.play(tracks("ABCDE"))
            await clock.advance(by: .seconds(6))
            engine.seek(to: 70)
            await clock.advance(by: .seconds(2))
            (service.nextTime, service.pausesOnNext) = (.milliseconds(next), pausesOnNext)
            engine.skipToNext()
            await clock.advance(milliseconds: gaps.0)
            engine.pause()
            var other = 0
            func run(_ ms: Int) async {
                for _ in 0..<(ms / 10) {
                    await clock.advance(milliseconds: 10)
                    if engine.currentTrack?.id != "B" || engine.position > 60 { other += 1 }
                }
            }
            await run(gaps.1)
            engine.resume()
            await run(6000)
            let what: Comment = "motor \(engine.status) \(engine.currentTrack?.id ?? "-"), servicio \(service.currentTitle?.title ?? "-"), \(service.log)"
            #expect(other == 0 && engine.failureCount == 0 && engine.status == .playing, what)
            #expect(service.isSounding && service.currentTitle?.title == "B" && abs(engine.position - service.elapsed) < 0.1, what)
        }
    }

    @Test("En pausa, lo que diga el sistema del sitio recién pedido puede ser viejo: la barra no se mueve de ahí", arguments: [150, 400])
    func seekInPauseWithAnOldReading(stale: Int) async {
        await start()
        service.staleTime = .milliseconds(stale)
        engine.pause()
        await clock.advance(milliseconds: 50)
        engine.skipToNext()
        await clock.advance(milliseconds: 50)
        engine.seek(to: 80)
        for _ in 0..<200 {
            await clock.advance(milliseconds: 10)
            #expect(engine.position == 80)
        }
        // Lo que se mueva después desde fuera sí vale.
        service.staleTime = .zero
        service.sendPosition(120)
        await clock.advance(milliseconds: 50)
        #expect(engine.position == 120 && engine.status == .paused)
    }

    @Test("Movida desde fuera justo después de moverla aquí en pausa: se recoge, aunque un poco más tarde")
    func movedOutsideRightAfterSeeking() async {
        await start()
        engine.pause()
        await clock.advance(by: .seconds(1))
        engine.seek(to: 60)
        await clock.advance(milliseconds: 100)
        service.sendPosition(120)
        await clock.advance(milliseconds: 1100)
        #expect(engine.position == 120)
    }

    @Test("Pausar recién movida, antes de saber si suena desde ahí: la barra no vuelve atrás", arguments: [5, 50, 200])
    func pauseRightAfterSeeking(after: Int) async {
        await start()
        service.staleTime = .milliseconds(400)
        engine.seek(to: 80)
        await clock.advance(milliseconds: after)
        engine.pause()
        for _ in 0..<100 {
            await clock.advance(milliseconds: 10)
            #expect(engine.position >= 80 && engine.position < 81)
        }
        #expect(engine.status == .paused)
    }

    @Test("Mover, pausar y que se cierre el servicio antes de que diga por dónde va: recuerda el sitio pedido")
    func crashAfterSeekingAndPausing() async {
        await start()
        (service.staleTime, service.pushTime) = (.milliseconds(400), .milliseconds(300))
        engine.seek(to: 80)
        await clock.advance(milliseconds: 50)
        engine.pause()
        await clock.advance(milliseconds: 50)
        service.crash()
        await clock.advance(by: .seconds(2))
        #expect(engine.position >= 80 && engine.position < 81 && engine.status == .paused)
        engine.resume()
        await clock.advance(by: .seconds(5))
        expect("A", 80...86, playing: true)
    }

    @Test("El servicio se cierra con la canción recién movida: sigue desde el sitio pedido", arguments: [150, 400], [nil, 5, 60, 200])
    func crashAfterSeekingInPause(stale: Int, afterResuming: Int?) async {
        await start()
        service.staleTime = .milliseconds(stale)
        engine.pause()
        await clock.advance(milliseconds: 50)
        engine.skipToNext()
        await clock.advance(milliseconds: 50)
        engine.seek(to: 80)
        await clock.advance(milliseconds: 120)
        if let afterResuming {
            engine.resume()
            await clock.advance(milliseconds: afterResuming)
            service.crash()
        } else {
            service.crash()
            await clock.advance(by: .seconds(2))
            #expect(engine.position == 80 && engine.status == .paused)
            engine.resume()
        }
        await clock.advance(by: .seconds(8))
        expect("B", 80...89, playing: true)
    }

    @Test("Ir a una fila lejana con el servicio callado tampoco se queda cargando")
    func selectingInSilence() async {
        await start()
        engine.skipToNext()
        await clock.advance(milliseconds: 5)
        service.isSilent = true
        engine.skipToNext()
        await clock.advance(by: .seconds(15))
        #expect(engine.currentTrack?.id == "C" && engine.lastError != nil && engine.status == .paused && service.hangs.isEmpty)
        service.isSilent = false
        engine.resume()
        await settle()
        expect("C", 0...4, playing: true)
    }

    // MARK: Lo que rodea a cada orden

    /// Cada orden, justo después de otra: con la posición sin llegar, y contestada la anterior.
    @Test("Después de cualquier orden, lo que contestó el servicio antes ya no vale")
    func everyOrderNeedsNews() async throws {
        await start()
        let orders: [(String, () async throws -> Void)] = [
            ("sonar", { try await service.play() }), ("pausar", { service.pause() }), ("siguiente", { try await service.skipToNext() }),
            ("anterior", { try await service.skipToPrevious() }), ("parar", { service.stop() }),
        ]
        for (name, order) in orders {
            service.seek(to: 20)
            try await order()
            #expect(!service.isPositionKnown)
            service.isSilent = true
            let wait = Task { try await service.waitForService() }
            await clock.advance(by: .seconds(5))
            await #expect(throws: PlayerError.serviceInterrupted, "\(name)") { try await wait.value }
            service.isSilent = false
            service.seek(to: 20)
            await clock.advance(by: .seconds(1))
        }
        // Una cola nueva no borra la posición, pero si no la había, la respuesta de antes tampoco vale.
        service.seek(to: 20)
        service.isSilent = true
        try service.setQueue(tracks("XY"), startingAt: 0)
        let wait = Task { try await service.waitForService() }
        await clock.advance(by: .seconds(5))
        await #expect(throws: PlayerError.serviceInterrupted) { try await wait.value }
    }

    @Test("Preparar la cola, mover y elegir contestan: lo siguiente no espera")
    func answersCount() async throws {
        await start()
        let answers: [(String, () async throws -> Void)] = [
            ("mover", { service.seek(to: 20) }), ("elegir", { service.select(1) }),
            ("preparar", {
                let load = Task { try await service.prepare() }
                await clock.advance(by: .seconds(2))
                try await load.value
            }),
        ]
        for (name, answer) in answers {
            service.pushTime = .seconds(60)
            service.pause()
            try await answer()
            let asked = clock.now
            let wait = Task { try await service.waitForService(); return clock.now }
            await clock.advance(by: .seconds(5))
            #expect(try await wait.value == asked, "\(name)")
        }
    }

    @Test("Mientras no llega la posición se da la que deja cada orden, no la de la canción de antes")
    func whatEachOrderLeaves() async throws {
        await start()
        /// Sonando por el segundo 20 y pico, y sin la posición.
        func forget() async throws {
            service.seek(to: 20)
            await clock.advance(by: .seconds(1))
            #expect(abs(service.time - 21) < 0.1)
            try await service.play()
            #expect(!service.isPositionKnown && abs(service.time - 21) < 0.1, "sonar no la cambia")
        }
        try await forget()
        service.pause()
        #expect(abs(service.time - 21) < 0.1)
        try await service.play()
        try await forget()
        try await service.skipToNext()
        #expect(service.time == 0)
        try await forget()
        try await service.skipToPrevious()
        #expect(service.time == 0)
        try await forget()
        service.select(1)
        #expect(service.time == 0)
        await clock.advance(by: .seconds(1))
        try await forget()
        try service.setQueue(tracks("XY"), startingAt: 0)
        #expect(service.time == 0)
        let load = Task { try await service.prepare() }
        await clock.advance(by: .seconds(2))
        try await load.value
        try await service.play()
        service.seek(to: 50)
        #expect(service.time == 50 && service.hangs.isEmpty)
        try await forget()
        service.stop()
        #expect(service.time == 0)
    }
}
