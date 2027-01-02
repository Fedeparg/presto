import Foundation
import Metrics
import Testing
@testable import Engine
@testable import EngineTestSupport

/// Cambiar de canción sin ponerle otra cola al servicio, y sin pedirle nunca un cambio que lo cierre.
@MainActor
@Suite("Cambiar de canción con la cola que ya suena")
struct LiveQueueTests {
    let clock = ManualClock()
    let service: FakeService
    let engine: PlayerEngine

    init() {
        service = FakeService(clock: clock)
        engine = PlayerEngine(backend: service, clock: clock.engineClock)
    }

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

    /// Con solo cuatro detrás, a la quinta salía una cola nueva, y otra por cada pulsación mientras cargaba.
    @Test("Doce «siguiente» seguidas: ni una cola nueva", arguments: [60, 150, 300, 700, 1200], [45, 300])
    func longSkipping(pause: Int, editTime: Int) async {
        engine.play(tracks("ABCDEFGHIJKLMNOP"))
        await clock.advance(by: .seconds(6))
        service.editTime = .milliseconds(editTime)
        service.clearLog()
        for title in "BCDEFGHIJKLM".map(String.init) {
            let sent = service.log.count
            engine.skipToNext()
            // Las ocho primeras ya las tiene el servicio: salen en el acto.
            if title <= "I" { #expect(service.log.count == sent + 2, "\(title): \(service.log)") }
            await clock.advance(milliseconds: pause)
            #expect(engine.currentTrack?.title == title)
        }
        await clock.advance(by: .seconds(2))
        #expect(!service.log.contains { $0.hasPrefix("cola") || $0 == "pausa" }, "\(service.log)")
        #expect(service.currentTitle?.title == "M" && engine.status == .playing && service.heard.last == "M")
        #expect(service.earlyJumps.isEmpty && service.hangs.isEmpty && service.aborts.isEmpty)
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
        #expect(service.entries.map(\.id).joined().hasSuffix("ABCDEFGH"), "\(service.entries.map(\.id))")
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

    /// El segundo salto contesta en el acto, y el primero aún no: la cola no se puede tocar.
    /// Añadir o quitar las de la reproducción automática es un cambio como los demás: espera a que se confirme el anterior.
    @Test("Lo de la reproducción automática no toca la cola con un cambio sin confirmar", arguments: [5, 40, 150, 400], [45, 300, 900])
    func autoplayWaitsItsTurn(pause: Int, editTime: Int) async {
        engine.play(tracks("AB"))
        await clock.advance(by: .seconds(6))
        service.editTime = .milliseconds(editTime)
        service.clearLog()
        engine.appendAutoplay(tracks("KLMNOPQRST"))
        await clock.advance(milliseconds: pause)
        engine.removeAutoplay()
        await clock.advance(milliseconds: pause)
        engine.appendAutoplay(tracks("KLMNOPQRST"))
        for (index, title) in "BKLMN".map(String.init).enumerated() {
            await clock.advance(milliseconds: pause)
            engine.skipToNext()
            engine.appendAutoplay([track(String("UVWXY".dropFirst(index).prefix(1)))])
            #expect(engine.currentTrack?.title == title)
        }
        await clock.advance(by: .seconds(5))
        #expect(service.aborts.isEmpty && service.hangs.isEmpty && service.earlyJumps.isEmpty)
        #expect(engine.currentTrack?.title == "N" && service.currentTitle?.title == "N" && engine.status == .playing && service.isSounding)
        #expect(service.entries.map(\.id).joined().hasSuffix("NOPQRSTUV"), "\(service.entries.map(\.id))")
    }

    @Test("Otra orden de saltar con la primera sin contestar: la cola no se cambia hasta que conteste")
    func editWaitsForEveryJump() async {
        engine.play(tracks("ABCDEFGH"))
        await clock.advance(by: .seconds(6))
        service.nextTime = .milliseconds(400)
        engine.skipToNext()
        await clock.advance(milliseconds: 10)
        engine.pause()
        engine.skipToNext()
        await clock.advance(milliseconds: 20)
        engine.playNext([track("Z")])
        await clock.advance(by: .seconds(2))
        #expect(service.aborts.isEmpty && service.entries.map(\.id).contains("Z"), "\(service.aborts) \(service.log)")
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

    // MARK: Clic con la cola viva

    /// Con una cola nueva macOS da la música por parada y rehace la tarjeta «Ahora suena».
    @Test("Un clic con música sonando no pone cola nueva, y no se oye nada entre medias", arguments: [45, 300], [true, false])
    func clickWhilePlaying(editTime: Int, isPaused: Bool) async {
        await start("ABC")
        service.editTime = .milliseconds(editTime)
        if isPaused { engine.pause(); await clock.advance(milliseconds: 300) }
        service.clearLog()
        engine.play(tracks("VWXYZ"), startingAt: 2)
        #expect(engine.currentTrack?.id == "X" && engine.queue.text == "VW|X|YZ", "a la vista, en el acto")
        await clock.advance(milliseconds: editTime + 150)
        #expect(service.log == ["siguiente", "sonar"] && service.heard == ["X"])
        await clock.advance(by: .seconds(4))
        expect("X", 3...5, playing: true)
        #expect(service.entries.map(\.id).joined().hasSuffix("WXYZ") && service.aborts.isEmpty && service.earlyJumps.isEmpty)
        engine.skipToPrevious()
        await clock.advance(by: .seconds(1))
        engine.skipToPrevious()
        await clock.advance(by: .seconds(1))
        expect("W", 0...2, playing: true)
        service.endSong()
        await clock.advance(by: .seconds(1))
        expect("X", 0...2, playing: true)
        #expect(!service.log.contains { $0.hasPrefix("cola") }, "\(service.log)")
    }

    @Test("Varios clics seguidos con música sonando: solo suena la última, sin cola nueva", arguments: [1, 30, 80, 200])
    func clicksInARow(gap: Int) async {
        await start("ABC")
        for song in "PQRS" {
            engine.play(tracks(String(song) + "YZ"))
            await clock.advance(milliseconds: gap)
        }
        await clock.advance(by: .seconds(5))
        expect("S", 3...5.3, playing: true)
        #expect(service.heard.last == "S" && !service.log.contains { $0.hasPrefix("cola") } && service.aborts.isEmpty, "\(service.log)")
        #expect(service.entries.map(\.id).joined().hasSuffix("SYZ"))
    }

    @Test("Pulsar y pausar antes de que haya salido, y reanudar: suena la pulsada, sin cola nueva", arguments: [5, 40, 100, 250], [5, 60, 1000])
    func clickPauseAndPlay(pause: Int, resume: Int) async {
        await start("ABC")
        service.editTime = .milliseconds(200)
        engine.play(tracks("XYZ"))
        await clock.advance(milliseconds: pause)
        engine.pause()
        #expect(engine.status == .paused && engine.currentTrack?.id == "X" && engine.position < 0.3)
        await clock.advance(milliseconds: resume)
        engine.resume()
        await clock.advance(by: .seconds(4))
        expect("X", 2.5...4.3, playing: true)
        #expect(!service.log.contains { $0.hasPrefix("cola") } && service.aborts.isEmpty, "\(service.log)")
    }

    @Test("Pulsar y pausar: no suena nada, y se queda en la pulsada")
    func clickAndPause() async {
        await start("ABC")
        engine.play(tracks("XYZ"))
        await clock.advance(milliseconds: 20)
        engine.pause()
        await clock.advance(by: .seconds(3))
        expect("X", 0...0.1, playing: false)
        #expect(!service.heard.contains("X"))
    }

    @Test("En pausa: pulsar otra, pausar y «siguiente» dos veces. Nada espera al servicio ni suena")
    func clickPauseAndNextWhilePaused() async {
        await start("ABC")
        engine.pause()
        await clock.advance(by: .seconds(1))
        engine.play(tracks("VWXYZ"))
        engine.pause()
        engine.skipToNext()
        await clock.advance(milliseconds: 500)
        engine.skipToNext()
        await clock.advance(milliseconds: 500)
        expect("X", 0...0, playing: false)
        #expect(service.heard.isEmpty && service.aborts.isEmpty, "\(service.heard) \(service.log)")
    }

    @Test("Una canción suelta pulsada con una lista sonando: al acabar no sigue con la lista de antes")
    func singleClickEndsThere() async {
        await start("ABC")
        engine.play(tracks("X"))
        await clock.advance(by: .seconds(4))
        #expect(service.entries.last?.id == "X" && service.currentTitle?.title == "X" && service.aborts.isEmpty)
    }

    @Test("Si el servicio no llega a aceptarla, va con cola nueva")
    func clickNeverTaken() async {
        await start("ABC")
        service.editTime = .seconds(3)
        engine.play(tracks("XYZ"))
        await clock.advance(by: .seconds(7))
        #expect(service.log.contains("cola XYZ") && engine.currentTrack?.id == "X" && service.currentTitle?.title == "X" && engine.status == .playing)
    }

    // MARK: Lo que tarda el servicio y de lo que se queja

    /// Con el cambio aún de camino a los 350 ms salía una cola nueva, y la música se cortaba 1,4 s.
    @Test("Pulsar una fila recién preparada con el servicio lento: se espera lo que falte, sin cola nueva", arguments: [300, 400, 900])
    func clickOnSlowPreparation(editTime: Int) async {
        await start("ABC")
        service.editTime = .milliseconds(editTime)
        engine.prepare(track("X"))
        engine.prepareNow()
        await clock.advance(milliseconds: 70)
        engine.play(tracks("XYZ"))
        await clock.advance(by: .seconds(5))
        #expect(service.log == ["siguiente", "sonar"], "\(service.log)")
        #expect(service.currentTitle?.title == "X" && engine.status == .playing)
        #expect(service.aborts.isEmpty && service.earlyJumps.isEmpty && service.hangs.isEmpty)
    }

    /// Se pedía otra vez a los 0,5 s, justo cuando empezaba a sonar, o en el acto si la pillaba sin cola.
    @Test("El sistema se queja de la canción y la carga igual: no se pone otra cola", arguments: [200, 600, 1200], [0, 5, 150])
    func complaintKeepsTheQueue(load: Int, blank: Int) async {
        for song in ["ABC", "XYZ"] {
            (service.mismatches, service.loadTime, service.blankTime) = (1, .milliseconds(load), .milliseconds(blank))
            service.clearLog()
            // La segunda, con la primera sonando.
            engine.keepsQueue = false
            engine.play(tracks(song))
            await clock.advance(by: .seconds(5))
            #expect(service.log == ["cola \(song)", "preparar y sonar"], "\(service.log)")
            expect(String(song.prefix(1)), 3...5, playing: true)
        }
    }

    @Test("Se queja y no llega a sonar: se pide otra vez, una sola")
    func complaintWithoutSound() async {
        (service.mismatches, service.loadTime) = (1, .milliseconds(200))
        engine.play(tracks("ABC"))
        await clock.advance(milliseconds: 100)
        service.forgetPlay()
        await clock.advance(by: .seconds(5))
        #expect(service.log.filter { $0 == "cola ABC" }.count == 2, "\(service.log)")
        expect("A", 2...4, playing: true)
    }

    @Test("El servicio se cae de verdad mientras carga: cola nueva")
    func crashWhileLoading() async {
        engine.play(tracks("ABC"))
        await clock.advance(milliseconds: 300)
        service.crash()
        await clock.advance(by: .seconds(6))
        #expect(service.log.filter { $0 == "cola ABC" }.count == 2, "\(service.log)")
        #expect(engine.status == .playing && service.isSounding)
    }

    /// El primer clic de la sesión: se tiraba lo preparado, aunque le faltaban 80 ms.
    @Test("La preparada con el ratón de la que se queja el sistema sirve para el clic", arguments: [100, 430, 3000])
    func complaintWhilePreparing(wait: Int) async {
        (service.mismatches, service.loadTime, service.blankTime) = (1, .milliseconds(700), .milliseconds(5))
        engine.prepare(track("A"))
        await clock.advance(milliseconds: 160 + wait)
        engine.play(tracks("ABC"))
        await clock.advance(by: .seconds(4))
        #expect(service.log.filter { $0.hasPrefix("cola") } == ["cola A"], "\(service.log)")
        #expect(engine.status == .playing && service.heard == ["A"] && engine.lastError == nil && service.hangs.isEmpty)
        #expect(service.entries.map(\.id).joined() == "ABC")
    }

    /// Sin esto no se fiaba de la cola nunca más, y cada clic volvía a parar la música.
    @Test("La misma cola puesta dos veces: sus entradas valen al rato, las de otra no")
    func resentQueue() {
        let start = ContinuousClock.now, abc = tracks("ABC")
        var queue = QueueConfirmation()
        queue.set(abc, startingAt: 0, old: [], new: ["p1", "p2"], at: start)
        #expect(!queue.isConfirmed(["p1", "p2"], at: start + .seconds(9)) && queue.isConfirmed(["s1", "s2"], at: start))
        queue.set(abc, startingAt: 0, old: ["s1", "s2"], new: ["p3", "p4"], at: start)
        #expect(!queue.isConfirmed(["s1", "s2"], at: start + .seconds(1)), "podrían ser las de antes")
        #expect(queue.isConfirmed(["s1", "s2"], at: start + .seconds(3)))
        #expect(!queue.isConfirmed(["p3", "p4"], at: start + .seconds(9)))
        // Una quitada ya no vuelve a valer.
        queue.edit(removed: ["s2"], added: ["p5"])
        #expect(!queue.isConfirmed(["s1", "s2"], at: start + .seconds(9)) && queue.isConfirmed(["s1", "s5"], at: start + .seconds(9)))
        // Con otra cola, las de la anterior no valen nunca.
        queue.set(tracks("XYZ"), startingAt: 0, old: ["s1", "s5"], new: ["p6"], at: start + .seconds(9))
        #expect(!queue.isConfirmed(["s1", "s5"], at: start + .seconds(60)) && queue.isConfirmed(["s7"], at: start + .seconds(9)))
    }

    private struct Entry: Identifiable, Equatable { let id: String }

    /// Noting the first change before the second one failed left the queue without an answer, and nothing else got into it.
    @Test("If a song cannot be added, the queue stays as it was and still takes other changes")
    func failedChange() throws {
        let now = ContinuousClock.now, abc = tracks("ABC")
        var queue = QueueConfirmation(), entries = ["s1", "s2", "s3"].map { Entry(id: $0) }
        queue.set(abc, startingAt: 1, old: [], new: ["p1", "p2", "p3"], at: now)
        func edit(_ range: Range<Int>, _ songs: String) -> QueueWindow.Edit { .init(range: range, slots: tracks(songs).map { .init(item: nil, track: $0) }) }
        func make(_ track: PlayableTrack) throws -> Entry { if track.id == "X" { throw Refused() } else { Entry(id: "new \(track.id)") } }
        #expect(throws: Refused.self) { try queue.apply([edit(2..<3, "D"), edit(1..<1, "X")], to: &entries, making: make) }
        #expect(entries.map(\.id) == ["s1", "s2", "s3"] && queue.isConfirmed(entries.map(\.id), at: now))
        // The places of each change count on the ones before it.
        try queue.apply([edit(2..<3, "DE"), edit(1..<1, "F")], to: &entries, making: make)
        #expect(entries.map(\.id) == ["s1", "new F", "s2", "new D", "new E"] && !queue.isConfirmed(entries.map(\.id), at: now))
        #expect(queue.isConfirmed(["s1", "s4", "s2", "s5", "s6"], at: now))
    }

    @Test("Si el servicio no acepta un cambio, el registro dice por qué, sin títulos")
    func stuckQueueIsLogged() async {
        await start("ABCD")
        service.editTime = .seconds(60)
        engine.playNext([track("Secreto")])
        await clock.advance(by: .seconds(1))
        engine.playNext([track("Secreto")])
        await clock.advance(by: .seconds(9))
        let line = Metrics.failures.last { $0.detail.contains("cola · no se aclara · sin confirmar") }?.detail
        #expect(line != nil && line?.contains("Secreto") == false && engine.lastError == nil, "\(line ?? "nada")")
    }

    /// El segundo clic de la sesión: el salto salía bien, y el «sonar» de detrás volvía a mandar la cola.
    @Test("Tras una queja, pulsar otra, pausar y reanudar no vuelven a mandar la cola", arguments: [0, 5])
    func ordersAfterComplaint(blank: Int) async {
        (service.mismatches, service.loadTime, service.blankTime) = (1, .milliseconds(600), .milliseconds(blank))
        engine.play(tracks("ABC"))
        await clock.advance(milliseconds: 1700)
        #expect(service.isSounding)
        service.clearLog()
        engine.play(tracks("XYZ"))
        await clock.advance(by: .seconds(4))
        expect("X", 3...4, playing: true)
        engine.pause()
        await clock.advance(by: .seconds(1))
        engine.resume()
        await clock.advance(by: .seconds(1))
        expect("X", 4...5.1, playing: true)
        #expect(!service.log.contains { $0.hasPrefix("cola") }, "\(service.log)")
        #expect(service.aborts.isEmpty && service.earlyJumps.isEmpty)
    }

    @Test("Varios clics mientras carga la primera cola: después solo sale la del último", arguments: [0, 1], [30, 120])
    func clicksWhileFirstLoads(mismatches: Int, gap: Int) async {
        (service.mismatches, service.loadTime) = (mismatches, .milliseconds(700))
        engine.play(tracks("ABC"))
        await clock.advance(milliseconds: 60)
        for song in "PQRS" {
            engine.play(tracks(String(song) + "YZ"))
            #expect(engine.currentTrack?.id == String(song))
            await clock.advance(milliseconds: gap)
        }
        await clock.advance(by: .seconds(4))
        #expect(service.log.filter { $0.hasPrefix("cola") } == ["cola ABC", "cola SYZ"], "\(service.log)")
        #expect(service.heard == ["S"] && service.hangs.isEmpty && service.aborts.isEmpty)
        #expect(engine.status == .playing && engine.currentTrack?.id == "S" && service.currentTitle?.title == "S")
    }

    @Test("Pulsar otra, pausar y reanudar con la primera cargando: suena la pulsada, y en pausa nada", arguments: [false, true])
    func clickAndPauseWhileFirstLoads(resumes: Bool) async {
        service.loadTime = .milliseconds(700)
        engine.play(tracks("ABC"))
        await clock.advance(milliseconds: 100)
        engine.play(tracks("XYZ"))
        await clock.advance(milliseconds: 100)
        engine.pause()
        await clock.advance(milliseconds: 1500)
        #expect(service.heard.isEmpty && engine.status == .paused && engine.currentTrack?.id == "X")
        guard resumes else { return }
        engine.resume()
        await clock.advance(by: .seconds(4))
        #expect(service.heard == ["X"] && engine.status == .playing && engine.currentTrack?.id == "X")
    }

    /// Al abrir la app, pasar por encima de varias filas ponía una cola por cada una, todas seguidas.
    @Test("El ratón pasa por varias filas sin nada sonando: con una cargando, solo sale después la última", arguments: [0, 1], [("ABCDE", 160), ("ABC", 360)])
    func hoveringWhileLoading(mismatches: Int, rows: (list: String, gap: Int)) async {
        (service.mismatches, service.loadTime) = (mismatches, .milliseconds(700))
        for song in rows.list {
            engine.prepare(track(String(song)))
            await clock.advance(milliseconds: rows.gap)
        }
        await clock.advance(by: .seconds(3))
        let last = String(rows.list.last!)
        #expect(service.log.filter { $0.hasPrefix("cola") } == ["cola A", "cola " + last], "\(service.log)")
        engine.play(tracks(last + "YZ"))
        await clock.advance(by: .seconds(2))
        #expect(service.log.filter { $0.hasPrefix("cola") }.count == 2 && service.heard == [last], "\(service.log)")
    }

    // MARK: Apretar el botón del ratón

    @Test("Al apretar el botón se prepara ya lo que tiene debajo, y el clic solo espera lo que le falte")
    func mouseDownPreparesAtOnce() async {
        await start("ABC")
        engine.prepare(track("X"))
        await clock.advance(milliseconds: 20)
        #expect(service.editCount == 0)
        engine.prepareNow()
        await clock.advance(milliseconds: 5)
        #expect(service.entries.map(\.id).contains("X"))
        await clock.advance(milliseconds: 75)
        engine.play(tracks("XYZ"))
        #expect(service.log == ["siguiente", "sonar"], "sin esperar: ya está")
        await clock.advance(by: .seconds(4))
        expect("X", 3...5, playing: true)
        #expect(service.aborts.isEmpty && service.earlyJumps.isEmpty)
        // Sin nada debajo, o con la fila ya dejada, no hace nada.
        let edits = service.editCount
        engine.prepare(track("W"))
        engine.cancelPreparation()
        engine.prepareNow()
        await clock.advance(milliseconds: 50)
        #expect(!service.entries.map(\.id).contains("W") && service.editCount == edits)
    }
}
