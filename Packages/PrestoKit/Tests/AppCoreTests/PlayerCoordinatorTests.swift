import Foundation
import Store
import Testing

@testable import AppCore
@testable import Engine
@testable import EngineTestSupport
@testable import PrestoUI

/// El coordinador con el motor de verdad y un reproductor del sistema de mentira.
@MainActor
@Suite("Coordinador del reproductor")
struct PlayerCoordinatorTests {
    @MainActor final class Box {
        var engine: PlayerEngine?
        var created = 0
    }

    /// Si se ve la app, según la prueba.
    @MainActor final class Presence {
        var isVisible = true
        private(set) lazy var app = AppPresence { self.isVisible }
    }

    let clock = ManualClock()
    let backend: FakeBackend
    let store = LocalStore.inMemory()
    let box = Box()
    let presence = Presence()
    let coordinator: PlayerCoordinator

    init() {
        backend = FakeBackend(clock: clock)
        coordinator = Self.makeCoordinator(backend: backend, store: store, box: box, clock: clock, presence: presence)
    }

    /// Motor, reproductor de mentira y coordinador con el mismo reloj, que solo avanza en `settle`.
    static func makeCoordinator(backend: any PlayerBackend, store: LocalStore, box: Box, clock: ManualClock, presence: Presence = Presence()) -> PlayerCoordinator {
        PlayerCoordinator(state: store.state, now: { clock.date }, sleep: { try await clock.sleep(for: $0) }, presence: presence.app) {
            let engine = PlayerEngine(backend: backend, clock: clock.engineClock)
            box.engine = engine
            box.created += 1
            return engine
        }
    }

    private var bar: PlayerBarModel { coordinator.bar }
    private var engine: PlayerEngine { box.engine! }

    private func rows(_ ids: String, explicit: Set<Character> = []) -> [TrackRow] {
        ids.map { TrackRow(id: String($0), title: String($0), artist: "Artista", album: "Álbum", durationMs: 200_000, isExplicit: explicit.contains($0)) }
    }

    private func album(_ ids: String, explicit: Set<Character> = []) -> PageContent {
        .detail(DetailHeader(title: "Álbum de prueba", artwork: ArtworkSpec(urlTemplate: "https://example.com/{w}x{h}.jpg")), tracks: rows(ids, explicit: explicit), more: [])
    }

    private func play(_ id: Character, in ids: String) {
        coordinator.play(rows(String(id))[0], in: album(ids), routeName: "album")
    }

    /// Deja pasar la orden en curso, los avisos agrupados y la espera entre ediciones de la cola.
    private func settle(_ ms: Int = 500) async {
        if let engine = box.engine { await clock.finishOrder(of: engine) }
        await clock.advance(milliseconds: ms)
    }

    private var queueText: String {
        "\(bar.queue.history.map(\.title).joined())|\(bar.queue.current?.title ?? "-")|\(bar.queue.upcoming.map(\.title).joined())"
    }

    // MARK: Reproducir

    @Test("Sin reproducir nada no se crea el motor ni se enseña la barra")
    func lazyEngine() {
        #expect(box.created == 0)
        #expect(bar.nowPlaying == nil)
        #expect(bar.actions.togglePlayPause == nil)
    }

    @Test("Al pulsar una fila, la barra y la cola cambian en la misma llamada")
    func playRow() async {
        play("C", in: "ABCDE")
        #expect(box.created == 1)
        #expect(bar.nowPlaying?.title == "C")
        #expect(bar.nowPlaying?.isPlaying == true)
        #expect(bar.nowPlaying?.isLoading == true)
        #expect(bar.nowPlaying?.position == 0)
        #expect(bar.nowPlaying?.duration == 200)
        #expect(bar.nowPlaying?.trackIDs == ["C"])
        #expect(bar.nowPlaying?.artwork?.urlTemplate == "https://example.com/{w}x{h}.jpg")
        #expect(queueText == "AB|C|DE")
        #expect(bar.queue.sourceTitle == "Álbum de prueba")
        #expect(bar.nowPlaying?.id == bar.queue.current?.id)
        #expect(bar.actions.togglePlayPause != nil && bar.actions.playEntry != nil)

        await settle()
        #expect(bar.nowPlaying?.isPlaying == true)
        #expect(bar.nowPlaying?.isLoading == false)
        #expect(backend.text == "B[C]DE")
        #expect(box.created == 1)
    }

    @Test("Una fila que no se puede reproducir no cambia nada")
    func unplayableRow() {
        let row = TrackRow(id: "X", title: "X", artist: "", isPlayable: false)
        coordinator.play(row, in: .tracks(title: "Lista", [row]), routeName: "songs")
        #expect(bar.nowPlaying == nil)
        #expect(box.created == 0)
    }

    @Test("El nombre de lo que suena cambia con cada canción, aunque sea la misma repetida")
    func entryIdentity() async {
        play("A", in: "AAA")
        let first = bar.nowPlaying?.id
        await settle()
        bar.actions.next?()
        #expect(bar.nowPlaying?.id != first)
        #expect(bar.nowPlaying?.trackIDs == ["A"])
    }

    @Test("Reproducir todo: en orden desde la primera, o barajado")
    func playAll() async {
        #expect(coordinator.playAll(in: album("ABCD"), shuffled: false, routeName: "album"))
        #expect(queueText == "|A|BCD")
        #expect(bar.nowPlaying?.isShuffled == false)
        await settle()

        #expect(coordinator.playAll(in: album("ABCD"), shuffled: true, routeName: "album"))
        #expect(bar.nowPlaying?.isShuffled == true)
        #expect(bar.nowPlaying?.isLoading == true)
        let all = [bar.queue.current].compactMap(\.self) + bar.queue.upcoming
        #expect(Set(all.map(\.title)) == ["A", "B", "C", "D"])
        #expect(bar.queue.history.isEmpty)
    }

    @Test("Una página sin canciones no se reproduce")
    func playAllEmpty() {
        #expect(!coordinator.playAll(in: .placeholder(title: "Nada", message: ""), shuffled: false, routeName: "x"))
        #expect(!coordinator.playAll(in: nil, shuffled: false, routeName: "x"))
        #expect(bar.nowPlaying == nil)
    }

    // MARK: Transporte

    @Test("Pausar y reanudar se ven en el acto y la posición no se pierde")
    func pauseAndResume() async throws {
        play("A", in: "ABC")
        await settle()
        backend.clearLog()
        let before = try #require(bar.nowPlaying)
        bar.actions.togglePlayPause?()
        let paused = try #require(bar.nowPlaying)
        #expect(!paused.isPlaying && !paused.isLoading)
        #expect(paused.position >= before.position)
        #expect(paused.position < before.position + 2)
        #expect(backend.log.contains("pausa"))
        // Parada, la posición no avanza.
        #expect(paused.elapsed(at: clock.date.addingTimeInterval(30)) == paused.position)

        bar.actions.togglePlayPause?()
        #expect(bar.nowPlaying?.isPlaying == true)
        // En la misma canción no se enseña «cargando»: solo parpadearía.
        #expect(bar.nowPlaying?.isLoading == false)
        await settle()
        #expect(bar.nowPlaying?.isPlaying == true)
        #expect(backend.isPlaying)
    }

    @Test("Siguiente: la barra enseña la canción nueva, cargando, sin esperar al sistema")
    func next() async {
        play("A", in: "ABC")
        await settle()
        bar.actions.next?()
        #expect(bar.nowPlaying?.title == "B")
        #expect(bar.nowPlaying?.isLoading == true)
        #expect(bar.nowPlaying?.position == 0)
        #expect(queueText == "A|B|C")
        await settle()
        #expect(bar.nowPlaying?.isLoading == false)
        #expect(backend.text == "A[B]C")
    }

    @Test("Siguiente en la última canción no hace nada")
    func nextAtEnd() async {
        play("B", in: "AB")
        await settle()
        let before = bar.nowPlaying
        bar.actions.next?()
        #expect(bar.nowPlaying == before)
    }

    @Test("Anterior al poco de empezar va a la canción anterior")
    func previousTrack() async {
        play("B", in: "ABC")
        await settle(200)
        bar.actions.previous?()
        #expect(bar.nowPlaying?.title == "A")
        #expect(bar.nowPlaying?.isLoading == true)
        #expect(queueText == "|A|BC")
    }

    @Test("Anterior con la canción avanzada vuelve a su principio")
    func previousRestarts() async throws {
        play("B", in: "ABC")
        await settle()
        backend.setTime(40)
        let id = bar.nowPlaying?.id
        backend.clearLog()
        bar.actions.previous?()
        let shown = try #require(bar.nowPlaying)
        #expect(shown.id == id)
        #expect(shown.position == 0)
        #expect(shown.isPlaying && !shown.isLoading)
        await settle()
        #expect(backend.log.contains("posición 0"))
        #expect(bar.nowPlaying?.title == "B")
    }

    @Test("Aleatorio y repetir cambian en el acto; repetir pasa por todo, una y apagado")
    func shuffleAndRepeat() async throws {
        play("A", in: "ABCDEFGH")
        await settle()
        let date = try #require(bar.nowPlaying?.positionDate)
        bar.actions.toggleShuffle?()
        #expect(bar.nowPlaying?.isShuffled == true)
        #expect(engine.isShuffled)
        // No es un cambio de posición: no se reescribe.
        #expect(bar.nowPlaying?.positionDate == date)
        #expect(Set(bar.queue.upcoming.map(\.title)) == ["B", "C", "D", "E", "F", "G", "H"])
        bar.actions.toggleShuffle?()
        #expect(bar.nowPlaying?.isShuffled == false)
        #expect(queueText == "|A|BCDEFGH")

        bar.actions.cycleRepeat?()
        #expect(bar.nowPlaying?.repeatMode == .all)
        bar.actions.cycleRepeat?()
        #expect(bar.nowPlaying?.repeatMode == .one)
        #expect(backend.repeatsCurrent)
        bar.actions.cycleRepeat?()
        #expect(bar.nowPlaying?.repeatMode == .off)
        #expect(!backend.repeatsCurrent)
    }

    @Test("Con una tarjeta cargando, aleatorio y repetir enseñan los del motor y dejan lo que se elige", arguments: [NowPlaying.RepeatDisplay.off, .all, .one], [NowPlaying.RepeatDisplay.off, .all, .one])
    func orderWhileACardLoads(from: NowPlaying.RepeatDisplay, to: NowPlaying.RepeatDisplay) async {
        play("A", in: "ABC")
        await settle()
        bar.setRepeatMode(from)
        bar.actions.toggleShuffle?()
        coordinator.showLoading(MediaCard(id: "1", title: "Tarjeta", route: .album(id: "1", library: false)))
        #expect(bar.nowPlaying?.title == "Tarjeta" && bar.nowPlaying?.repeatMode == from && bar.nowPlaying?.isShuffled == true)
        // Seguidas: cada una cuenta desde donde ha quedado la anterior.
        for mode in [to, from, to] {
            bar.setRepeatMode(mode)
            #expect(bar.nowPlaying?.title == "Tarjeta" && bar.nowPlaying?.isLoading == true && bar.nowPlaying?.repeatMode == mode)
        }
        bar.actions.toggleShuffle?()
        #expect(bar.nowPlaying?.isShuffled == false)
        coordinator.cancelLoading()
        #expect(bar.nowPlaying?.title == "A" && bar.nowPlaying?.repeatMode == to && bar.nowPlaying?.isShuffled == false)
    }

    @Test("Saltar dentro de la canción: la interfaz ya ha movido la posición y el motor la sigue")
    func seek() async throws {
        play("A", in: "ABC")
        await settle()
        backend.clearLog()
        // Lo que hace la interfaz al soltar la barra de progreso.
        bar.nowPlaying?.position = 100
        bar.nowPlaying?.positionDate = clock.date
        bar.actions.seek?(0.5)
        #expect(bar.nowPlaying?.position == 100)
        #expect(bar.nowPlaying?.isLoading == false)
        await settle()
        #expect(backend.log.contains("posición 100"))
        let shown = try #require(bar.nowPlaying)
        #expect(shown.isPlaying)
        #expect(abs(shown.elapsed(at: clock.date) - backend.time) < 0.02)
    }

    @Test("Mover la barra con la lista acabada: vuelve al principio, que es por donde se empezará")
    func seekingAFinishedList() async {
        play("B", in: "AB")
        await settle()
        backend.reachEnd()
        await settle()
        // Lo que hace la interfaz al soltar la barra de progreso.
        bar.nowPlaying?.position = 100
        bar.nowPlaying?.positionDate = clock.date
        bar.actions.seek?(0.5)
        #expect(bar.nowPlaying?.position == 0)

        bar.actions.togglePlayPause?()
        #expect(bar.nowPlaying?.elapsed(at: clock.date) == 0)
    }

    // MARK: Volumen

    @Test("El volumen llega al motor agrupado, acaba en el último valor y se recuerda")
    func volume() async {
        play("A", in: "AB")
        #expect(bar.volume == 1)
        await settle()
        let before = backend.volumes.count
        for step in 1...40 {
            bar.volume = 1 - Double(step) / 100
            bar.actions.setVolume?(1 - Double(step) / 100)
        }
        await clock.advance(milliseconds: 150)
        #expect(backend.volumes.last == 0.6)
        #expect(backend.volumes.count - before < 10)
        #expect(store.state.value(for: .playerVolume) == 0.6)

        // Otro arranque con los mismos datos.
        let secondBackend = FakeBackend(clock: clock)
        let second = Self.makeCoordinator(backend: secondBackend, store: store, box: Box(), clock: clock)
        #expect(second.bar.volume == 0.6)
        second.play(rows("A")[0], in: album("A"), routeName: "album")
        #expect(second.bar.volume == 0.6)
        #expect(secondBackend.volumes.contains(0.6))
    }

    @Test("Antes de que suene nada el volumen ya se puede cambiar, sin arrancar el motor, y vale para la primera canción")
    func volumeBeforePlaying() async {
        let backend = FakeBackend(clock: clock), box = Box()
        let coordinator = Self.makeCoordinator(backend: backend, store: store, box: box, clock: clock)
        #expect(coordinator.bar.volume == 1)
        coordinator.bar.volume = 0.3
        coordinator.bar.actions.setVolume?(0.3)
        await clock.advance(milliseconds: 80)
        #expect(box.created == 0 && store.state.value(for: .playerVolume) == 0.3)
        coordinator.play(rows("A")[0], in: album("A"), routeName: "album")
        #expect(box.created == 1 && coordinator.bar.volume == 0.3 && backend.volumes.last == 0.3)
    }

    @Test("Un volumen fuera de rango se recorta")
    func volumeClamped() async {
        play("A", in: "A")
        bar.actions.setVolume?(7)
        await clock.advance(milliseconds: 100)
        #expect(backend.volumes.last == 1)
        #expect(store.state.value(for: .playerVolume) == 1)
    }

    @Test("Sin control de volumen en el sistema, la barra no lo enseña")
    func volumeUnavailable() {
        backend.isVolumeControlAvailable = false
        play("A", in: "A")
        #expect(bar.volume == nil)
        #expect(bar.actions.setVolume == nil)
    }

    // MARK: Cola

    @Test("Pulsar una entrada pendiente o una ya pasada la reproduce")
    func playEntry() async throws {
        play("B", in: "ABCDE")
        await settle()
        let target = try #require(bar.queue.upcoming.last)
        bar.actions.playEntry?(target.id)
        #expect(bar.nowPlaying?.title == "E")
        #expect(bar.nowPlaying?.id == target.id)
        #expect(bar.nowPlaying?.isLoading == true)
        #expect(queueText == "ABCD|E|")
        await settle()
        #expect(bar.nowPlaying?.isLoading == false)

        let past = try #require(bar.queue.history.first)
        bar.actions.playEntry?(past.id)
        #expect(bar.nowPlaying?.title == "A")
        #expect(queueText == "|A|BCDE")
    }

    @Test("Quitar una entrada: la interfaz ya la ha quitado y el motor la sigue")
    func removeEntry() async throws {
        play("A", in: "ABCD")
        await settle()
        let target = try #require(bar.queue.upcoming.first { $0.title == "C" })
        _ = bar.queue.remove(target.id)
        bar.actions.removeEntry?(target.id)
        #expect(queueText == "|A|BD")
        #expect(engine.queue.upcoming.map(\.track.id) == ["B", "D"])
        await settle()
        #expect(queueText == "|A|BD")
        #expect(bar.nowPlaying?.title == "A")
    }

    @Test("Si la interfaz pide algo sobre una entrada que el motor no tiene, se corrige la interfaz")
    func unknownEntry() async throws {
        play("A", in: "ABC")
        await settle()
        let gone = try #require(bar.queue.upcoming.last)
        // La interfaz se ha adelantado quitando otra cosa.
        _ = bar.queue.remove(gone.id)
        bar.actions.removeEntry?("no existe")
        #expect(queueText == "|A|BC")
        bar.actions.playEntry?("tampoco")
        #expect(bar.nowPlaying?.title == "A")
    }

    @Test("Mover una entrada delante de otra o al final")
    func moveEntry() async throws {
        play("A", in: "ABCDE")
        await settle()
        func id(_ title: String) throws -> String { try #require(bar.queue.upcoming.first { $0.title == title }).id }
        let e = try id("E"), b = try id("B"), c = try id("C")
        _ = bar.queue.move(e, before: b)
        bar.actions.moveEntry?(e, b)
        #expect(queueText == "|A|EBCD")
        #expect(engine.queue.upcoming.map(\.track.id) == ["E", "B", "C", "D"])

        _ = bar.queue.move(b, before: nil)
        bar.actions.moveEntry?(b, nil)
        #expect(engine.queue.upcoming.map(\.track.id) == ["E", "C", "D", "B"])
        #expect(queueText == "|A|ECDB")

        // Sin que la interfaz se adelante, el resultado es el mismo.
        bar.actions.moveEntry?(c, e)
        #expect(queueText == "|A|CEDB")
        await settle()
        #expect(bar.nowPlaying?.title == "A")
        #expect(backend.isPlaying)
    }

    @Test("Vaciar lo pendiente deja sonando la actual")
    func clearUpcoming() async {
        play("B", in: "ABCD")
        await settle()
        bar.actions.clearUpcoming?()
        #expect(queueText == "A|B|")
        await settle()
        #expect(bar.nowPlaying?.title == "B")
        #expect(bar.nowPlaying?.isPlaying == true)
    }

    @Test("Detener vuelve al principio de la canción y deja la cola como estaba")
    func stop() async {
        play("B", in: "ABCD")
        await settle()
        let extra = rows("X")
        coordinator.enqueue(extra[0], in: .tracks(title: "Canciones", extra), next: true)
        bar.actions.seek?(0.5)
        await settle()
        #expect(backend.time > 10)
        bar.actions.stop?()
        #expect(bar.nowPlaying?.isPlaying == false && bar.nowPlaying?.position == 0)
        await settle()
        #expect(bar.nowPlaying?.title == "B" && !backend.isPlaying && queueText == "A|B|XCD" && backend.time == 0)
        bar.actions.togglePlayPause?()
        await settle()
        #expect(bar.nowPlaying?.title == "B" && backend.isPlaying && backend.time < 5 && queueText == "A|B|XCD")
    }

    @Test("Detener con una tarjeta cargando: ni ella suena luego ni sigue lo de antes")
    func stopWhileLoading() async {
        play("B", in: "ABCD")
        await settle()
        coordinator.showLoading(MediaCard(id: "9", title: "Disco", route: .album(id: "9", library: false)))
        let load = Task { @MainActor in _ = try? await Task.sleep(for: .seconds(60)) }
        coordinator.cardTask = load
        let extra = rows("X")
        coordinator.enqueue(extra[0], in: .tracks(title: "Canciones", extra), next: false)
        bar.actions.stop?()
        await settle()
        #expect(load.isCancelled && bar.nowPlaying?.title == "B" && bar.nowPlaying?.isPlaying == false && !backend.isPlaying)
        #expect(queueText == "A|B|CDX", "lo que esperaba a la tarjeta entra en la cola, sin sonar")
    }

    @Test("Reproducir a continuación y añadir al final, con la marca de explícita")
    func enqueue() async {
        play("A", in: "ABC")
        await settle()
        let extra = rows("XY", explicit: ["X"])
        coordinator.enqueue(extra[0], in: .tracks(title: "Canciones", extra), next: true)
        #expect(queueText == "|A|XBC")
        #expect(bar.queue.upcoming.first?.isExplicit == true)
        coordinator.enqueue(extra[1], in: .tracks(title: "Canciones", extra), next: false)
        #expect(queueText == "|A|XBCY")
        #expect(bar.queue.upcoming.last?.isExplicit == false)
        #expect(bar.nowPlaying?.title == "A")
        #expect(bar.queue.sourceTitle == "Álbum de prueba")
    }

    @Test("Añadir a una cola vacía la reproduce")
    func enqueueOnEmpty() {
        coordinator.enqueue(rows("X")[0], in: nil, next: false)
        #expect(bar.nowPlaying?.title == "X")
        #expect(bar.nowPlaying?.isLoading == true)
    }

    @Test("Las canciones explícitas conservan su marca en la cola")
    func explicitMarks() {
        coordinator.play(rows("B")[0], in: album("ABC", explicit: ["A", "C"]), routeName: "album")
        #expect(bar.queue.history.map(\.isExplicit) == [true])
        #expect(bar.queue.current?.isExplicit == false)
        #expect(bar.queue.upcoming.map(\.isExplicit) == [true])
    }

    // MARK: Lo que pasa sin que nadie lo pida

    @Test("Al acabar una canción, la barra pasa sola a la siguiente")
    func naturalEnd() async {
        play("A", in: "ABC")
        await settle()
        backend.reachEnd()
        await settle()
        #expect(bar.nowPlaying?.title == "B")
        #expect(bar.nowPlaying?.isPlaying == true)
        #expect(bar.nowPlaying?.isLoading == false)
        #expect(queueText == "A|B|C")
    }

    @Test("Al acabar la lista, la barra se queda con la primera en pausa y se puede volver a empezar")
    func listEnd() async {
        play("B", in: "AB")
        await settle()
        backend.reachEnd()
        await settle()
        #expect(bar.nowPlaying?.title == "A")
        #expect(bar.nowPlaying?.isPlaying == false)
        #expect(bar.nowPlaying?.position == 0)
        #expect(queueText == "|A|B")

        bar.actions.togglePlayPause?()
        #expect(bar.nowPlaying?.title == "A")
        #expect(bar.nowPlaying?.isPlaying == true)
        // Hay que cargarla otra vez, y hasta que suene la posición no puede avanzar.
        #expect(bar.nowPlaying?.isLoading == true)
        await settle()
        #expect(backend.isPlaying)
        #expect(bar.nowPlaying?.isLoading == false)
    }

    /// Lo que enseña la barra desde que se reanuda hasta que suena: cargando, y en el mismo segundo.
    private func expectSilentUntilItSounds(at position: TimeInterval) async throws {
        backend.loadDelay = .milliseconds(700)
        bar.actions.togglePlayPause?()
        #expect(bar.nowPlaying?.isPlaying == true && bar.nowPlaying?.isLoading == true)
        await clock.advance(milliseconds: 600)
        #expect(!backend.isPlaying)
        #expect(try #require(bar.nowPlaying).elapsed(at: clock.date) == position)
        await settle(1500)
        #expect(backend.isPlaying)
        #expect(bar.nowPlaying?.isLoading == false)
    }

    @Test("Una lista de una sola canción, acabada: vuelve al principio y al reanudar no avanza hasta que suena")
    func singleSongEnd() async throws {
        play("A", in: "A")
        await settle(5000)
        #expect(try #require(bar.nowPlaying).elapsed(at: clock.date) > 4)
        backend.reachEnd()
        await settle()
        #expect(bar.nowPlaying?.isPlaying == false)
        #expect(bar.nowPlaying?.position == 0)
        try await expectSilentUntilItSounds(at: 0)
    }

    @Test("Si macOS cierra el servicio de audio en pausa, no avisa y al reanudar tampoco avanza hasta que suena")
    func serviceClosedWhilePaused() async throws {
        play("A", in: "AB")
        await settle(5000)
        bar.actions.togglePlayPause?()
        await settle()
        let shown = try #require(bar.nowPlaying)
        #expect(!shown.isPlaying && shown.position > 4)
        backend.crash()
        await settle()
        #expect(engine.lastError == nil)
        try await expectSilentUntilItSounds(at: shown.position)
    }

    @Test("Si se cae el servicio de audio a media canción, al reanudar no avanza hasta que suena")
    func serviceCrash() async throws {
        play("A", in: "AB")
        await settle(5000)
        backend.crash()
        await settle()
        let shown = try #require(bar.nowPlaying)
        #expect(!shown.isPlaying && shown.position > 4)
        try await expectSilentUntilItSounds(at: shown.position)
    }

    @Test("Una pausa desde fuera de la app (teclas multimedia) se refleja en la barra")
    func externalPause() async throws {
        play("A", in: "AB")
        await settle()
        backend.pause()
        await settle()
        let shown = try #require(bar.nowPlaying)
        #expect(!shown.isPlaying)
        #expect(shown.position > 0)
    }

    @Test("Si no se puede reproducir, la barra no se queda cargando")
    func playbackError() async {
        backend.playError = CocoaError(.fileNoSuchFile)
        play("A", in: "AB")
        #expect(bar.nowPlaying?.isLoading == true)
        await settle(1500)
        #expect(bar.nowPlaying?.isPlaying == false)
        #expect(bar.nowPlaying?.isLoading == false)
    }

    // MARK: Tarjetas y emisoras

    @Test("Una tarjeta enseña su nombre cargando hasta que llegan sus canciones")
    func cardLoading() async {
        let card = MediaCard(id: "c1", title: "Álbum de la tarjeta", subtitle: "Artista", artwork: ArtworkSpec(urlTemplate: "https://example.com/c/{w}x{h}.jpg"), route: .album(id: "1", library: false))
        coordinator.showLoading(card)
        #expect(bar.nowPlaying?.title == "Álbum de la tarjeta")
        #expect(bar.nowPlaying?.artist == "Artista")
        #expect(bar.nowPlaying?.isLoading == true)
        #expect(bar.actions.togglePlayPause != nil)

        #expect(coordinator.playAll(in: album("ABC"), shuffled: false, routeName: "album"))
        #expect(bar.nowPlaying?.title == "A")
        await settle()
        #expect(bar.nowPlaying?.isLoading == false)
    }

    @Test("Si la tarjeta no trae nada, la barra vuelve a lo que sonaba")
    func cardCancelled() async {
        coordinator.showLoading(MediaCard(id: "c0", title: "Vacía", route: .album(id: "0", library: false)))
        coordinator.cancelLoading()
        #expect(bar.nowPlaying == nil)

        play("A", in: "AB")
        await settle()
        coordinator.showLoading(MediaCard(id: "c1", title: "Tarjeta", route: .album(id: "1", library: false)))
        #expect(bar.nowPlaying?.title == "Tarjeta")
        // Lo que suena sigue su curso sin pisar el aviso de carga.
        backend.reachEnd()
        await settle()
        #expect(bar.nowPlaying?.title == "Tarjeta")
        #expect(queueText == "A|B|")
        coordinator.cancelLoading()
        #expect(bar.nowPlaying?.title == "B")
        #expect(bar.nowPlaying?.isPlaying == true)
        #expect(bar.nowPlaying?.isLoading == false)
    }

    @Test("Una emisora suena en directo: sin duración ni cola")
    func station() async {
        coordinator.playStation(MediaCard(id: "s", title: "Radio de prueba", subtitle: "Emisora", playable: .station(id: "ra.1", isLive: true)))
        #expect(bar.nowPlaying?.title == "Radio de prueba")
        #expect(bar.nowPlaying?.isLive == true && !bar.canGoNext)
        #expect(bar.nowPlaying?.duration == nil)
        #expect(bar.nowPlaying?.isLoading == true)
        #expect(bar.queue.upcoming.isEmpty)
        #expect(bar.queue.sourceTitle == nil)
        await settle()
        #expect(bar.nowPlaying?.isPlaying == true)
        // Una tarjeta que no es de emisora no hace nada aquí.
        coordinator.playStation(MediaCard(id: "a", title: "Álbum", route: .album(id: "1", library: false)))
        #expect(bar.nowPlaying?.title == "Radio de prueba")
    }

    private func playSongStation(_ songs: [StationEntry] = radioSongs("ABC")) async {
        backend.radioSongs = songs
        coordinator.playStation(MediaCard(id: "s", title: "Radio de prueba", playable: .station(id: "ra.1", isLive: false)))
        #expect(bar.nowPlaying?.title == "Radio de prueba" && bar.nowPlaying?.isLive == false && bar.nowPlaying?.isLoading == true && !bar.canGoNext)
        await settle()
    }

    @Test("Una emisora de canciones enseña la que suena y deja pasar a la siguiente y moverse, pero no barajar ni repetir")
    func songStation() async throws {
        await playSongStation()
        let first = try #require(bar.nowPlaying)
        #expect(first.title == "A" && first.artist == "Artista" && first.duration == 200 && first.artwork?.urlTemplate == "carátula A" && !first.isLive && first.hasSong)
        #expect(first.trackIDs.first == "A" && first.trackIDs.last == "card:s", "se marca la canción, y la tarjeta de la que salió")
        #expect(bar.canGoNext && bar.canGoPrevious && bar.canSkip && bar.summary.hasSong && bar.summary.mayHaveLyrics && !bar.canToggleShuffle && !bar.canCycleRepeat)
        #expect(bar.queue.current?.title == "A" && bar.queue.upcoming.isEmpty && bar.queue.sourceTitle == "Radio de prueba")

        await clock.advance(by: .seconds(10))
        bar.next()
        #expect(bar.nowPlaying?.title == "B" && bar.nowPlaying?.artwork?.urlTemplate == "carátula B" && bar.nowPlaying?.position == 0 && bar.nowPlaying?.id != first.id)
        await settle(1500)
        #expect(bar.nowPlaying?.isPlaying == true && abs(drift) < 0.2)
        bar.nowPlaying?.position = 100
        bar.nowPlaying?.positionDate = clock.date
        bar.actions.seek?(0.5)
        await settle(1500)
        #expect(backend.time > 100 && abs(drift) < 0.2)
        #expect(backend.log.filter { $0.hasPrefix("cola") }.count == 1 && !backend.log.contains("editar"))

        // Con las teclas multimedia, igual.
        backend.moveRadio(by: 1)
        await settle(1500)
        #expect(bar.nowPlaying?.title == "C" && abs(drift) < 0.2)
    }

    @Test("Si la emisora no deja pasar, se dice y la barra vuelve a la que suena")
    func refusedStationSkip() async {
        var errors: [PlayerError] = []
        coordinator.onError = { errors.append($0) }
        await playSongStation()
        backend.onOrder = { [clock] _ in try? await clock.sleep(for: .milliseconds(300)) }
        backend.radioRefusal = Refused()
        bar.next()
        #expect(bar.nowPlaying?.title == "B")
        await settle(1500)
        #expect(errors == [.notSkipped] && bar.nowPlaying?.title == "A" && bar.nowPlaying?.isPlaying == true && abs(drift) < 0.2)
        #expect(ErrorText.key(for: PlayerError.notSkipped) == "error.stationSkip" && Strings.text("error.stationSkip") != "error.stationSkip")
    }

    @Test("Si el sistema no da la carátula se busca una vez, y mientras se ve la de la emisora")
    func stationArtwork() async {
        var songs = radioSongs("AB"), asked: [String] = []
        songs[0].song?.artworkTemplate = nil
        coordinator.findSong = { [clock] id in
            asked.append(id)
            try? await clock.sleep(for: .seconds(1))
            return TrackRow(id: id, title: id, artist: "", artwork: ArtworkSpec(urlTemplate: "del catálogo"))
        }
        backend.radioSongs = songs
        coordinator.playStation(MediaCard(id: "s", title: "Radio", artwork: ArtworkSpec(urlTemplate: "de la emisora"), playable: .station(id: "ra.1", isLive: false)))
        await settle()
        #expect(bar.nowPlaying?.title == "A" && bar.nowPlaying?.artwork?.urlTemplate == "de la emisora")
        await settle(2000)
        #expect(bar.nowPlaying?.artwork?.urlTemplate == "del catálogo" && asked == ["A"])
    }

    @Test("Sin el dato del catálogo, es en directo si al sonar no hay ninguna canción")
    func unknownStation() async {
        coordinator.playStation(radio)
        await settle()
        #expect(bar.nowPlaying?.isLive == true && !bar.canGoNext)
        backend.radioSongs = radioSongs("A")
        coordinator.playStation(radio)
        await settle(3000)
        #expect(bar.nowPlaying?.isLive == false && bar.canGoNext && bar.nowPlaying?.title == "A")
    }
}

/// La posición que se enseña la calcula la interfaz con el reloj: estas son las veces que deja de valer.
extension PlayerCoordinatorTests {
    /// Lo que enseña la barra ahora mismo frente a lo que dice el sistema.
    private var drift: Double { (bar.nowPlaying?.elapsed(at: clock.date) ?? -1) - backend.time }

    @Test("Con «repetir una», cada vuelta empieza de cero en la barra aunque el sistema no diga nada", arguments: [true, false])
    func repeatOneRestartsTheClock(notifies: Bool) async {
        play("A", in: "AB")
        await settle()
        bar.actions.cycleRepeat?()
        bar.actions.cycleRepeat?()
        for _ in 0..<2 {
            await clock.advance(by: .seconds(200 - backend.time))
            if notifies { backend.reachEnd() } else { backend.setTime(0) }
            await clock.advance(by: .seconds(1))
            #expect(abs(drift) < 0.1)
            #expect((bar.nowPlaying?.elapsed(at: clock.date) ?? 200) < 2)
            #expect(bar.nowPlaying?.isPlaying == true)
        }
    }

    @Test("«Repetir todo» con una sola canción también empieza de cero")
    func repeatAllWithOneSong() async {
        play("A", in: "A")
        await settle()
        bar.actions.cycleRepeat?()
        await settle()
        await clock.advance(by: .seconds(200 - backend.time))
        backend.reachEnd()
        await clock.advance(milliseconds: 200)
        #expect(abs(drift) < 0.1)
        #expect((bar.nowPlaying?.elapsed(at: clock.date) ?? 200) < 2)
    }

    @Test("Si el sistema rebobina el reloj que había adelantado, la barra lo sigue al darse por buena la canción")
    func falseStart() async {
        play("A", in: "AB")
        await clock.advance(milliseconds: 450)
        #expect(bar.nowPlaying?.isLoading == false)
        backend.setTime(0)
        await settle()
        #expect(abs(drift) < 0.1)
    }

    @Test("Un salto desde el Centro de Control se ve a los pocos segundos, y en pausa al volver a la app")
    func externalSeek() async {
        play("A", in: "AB")
        await settle()
        backend.setTime(120)
        await clock.advance(by: .seconds(6))
        #expect(abs(drift) < 0.1)
        bar.actions.togglePlayPause?()
        await settle()
        backend.setTime(30)
        await clock.advance(by: .seconds(60))
        #expect(bar.nowPlaying?.position != 30, "en pausa no se vigila nada")
        presence.app.changed()
        await settle()
        #expect(bar.nowPlaying?.position == 30)
    }

    /// El aviso de la pausa puede llegar al despertar, con el reloj ya muy por delante.
    @Test("Una pausa de fuera que se sabe tarde enseña la posición de verdad")
    func lateExternalPause() async {
        presence.isVisible = false
        play("A", in: "AB")
        await settle()
        let onChange = backend.onChange
        backend.onChange = nil
        backend.pause()
        let real = backend.time
        await clock.advance(by: .seconds(100))
        onChange?()
        await settle()
        #expect(bar.nowPlaying?.isPlaying == false)
        #expect(abs((bar.nowPlaying?.position ?? 0) - real) < 0.1)
    }

    @Test("Tapada, en pausa o sin nada, no queda nada en marcha; y la posición no se reescribe si es la buena")
    func positionWatchCostsNothing() async throws {
        play("A", in: "AB")
        await clock.advance(by: .seconds(3))
        let shown = try #require(bar.nowPlaying)
        #expect(clock.pendingSleeps == 1)
        await clock.advance(by: .seconds(60))
        #expect(bar.nowPlaying == shown, "sin repintar la barra")
        presence.isVisible = false
        presence.app.changed()
        await settle()
        #expect(clock.pendingSleeps == 0)
        presence.isVisible = true
        presence.app.changed()
        await settle()
        #expect(clock.pendingSleeps == 1)
        bar.actions.togglePlayPause?()
        await clock.advance(by: .seconds(3))
        #expect(clock.pendingSleeps == 0)
    }

    // MARK: Pausar con una tarjeta cargando

    private var card: MediaCard { MediaCard(id: "c1", title: "Tarjeta", route: .album(id: "1", library: false)) }

    @Test("Con una tarjeta cargando, pausar la cancela y para lo que sonaba", arguments: [true, false])
    func pauseWhileACardLoads(fromOutside: Bool) async throws {
        play("A", in: "AB")
        await settle(3000)
        let arrived = Shared(false)
        coordinator.showLoading(card)
        coordinator.cardTask = Task {
            try? await clock.sleep(for: .seconds(5))
            if !Task.isCancelled { arrived.withLock { $0 = true } }
        }
        await settle()
        #expect(bar.nowPlaying?.title == "Tarjeta")
        if fromOutside { backend.pause() } else { bar.actions.togglePlayPause?() }
        if !fromOutside { #expect(bar.nowPlaying?.isPlaying == false, "en la misma llamada") }
        await settle()
        let shown = try #require(bar.nowPlaying)
        #expect(shown.title == "A")
        #expect(!shown.isPlaying && !shown.isLoading)
        #expect(abs(shown.position - backend.time) < 0.1)
        #expect(!backend.isPlaying)
        await clock.advance(by: .seconds(10))
        #expect(!arrived.withLock { $0 })
        #expect(coordinator.cardTask == nil)
        bar.actions.togglePlayPause?()
        await settle()
        #expect(backend.isPlaying && backend.currentTitle?.title == "A")
    }

    @Test("Si no sonaba nada, pausar la tarjeta la quita sin poner a sonar lo que había")
    func pauseACardWithNothingPlaying() async {
        coordinator.showLoading(card)
        bar.actions.togglePlayPause?()
        #expect(bar.nowPlaying == nil)
        play("A", in: "AB")
        await settle()
        bar.actions.togglePlayPause?()
        coordinator.showLoading(card)
        bar.actions.togglePlayPause?()
        await settle()
        #expect(bar.nowPlaying?.title == "A")
        #expect(bar.nowPlaying?.isPlaying == false)
        #expect(!backend.isPlaying)
    }

    // MARK: Avisos

    @Test("De cada fallo se avisa una vez, aunque después se toque la cola; y al irse la cuenta, ninguna")
    func failuresAreReportedOnce() async {
        var errors: [PlayerError] = []
        coordinator.onError = { errors.append($0) }
        backend.playError = NSError(domain: PlayerError.playerDomain, code: 6)
        play("A", in: "ABC")
        await settle()
        #expect(errors == [.notLoaded(title: "A")])
        bar.actions.toggleShuffle?()
        await settle()
        bar.actions.cycleRepeat?()
        coordinator.enqueue(rows("X")[0], in: nil, next: true)
        await settle()
        #expect(errors.count == 1)
        bar.actions.togglePlayPause?()
        await settle()
        #expect(errors.count == 2, "el mismo fallo otra vez sí es otro aviso")
        coordinator.forgetAccount()
        await settle()
        #expect(errors.count == 2)
        #expect(engine.lastError == nil)
    }

    @Test("Si lo primero no suena se prueba con lo demás. Si puede ser la cuenta sonando en otro sitio, con una más; si lo es, con nada", arguments: [
        (PlayerError.notPlayable(title: ""), [false]), (.notPrepared(title: ""), [false]), (.notLoaded(title: ""), [true]), (.timedOut(title: ""), [true]),
        (.deviceLimit, []), (.offline, []), (.noSubscription, []), (.notAuthorized, [])
    ])
    func whatStopsTheSecondTry(error: PlayerError, tries: [Bool]) async {
        var errors: [PlayerError] = [], asked: [Bool] = []
        coordinator.onError = { errors.append($0) }
        backend.playError = error
        play("A", in: "ABC")
        coordinator.fallback = { asked.append($0); return true }
        await settle(2000)
        #expect(asked == tries && errors == (tries.isEmpty ? [error] : []))
    }

    // MARK: Cola

    @Test("Con una emisora, añadir a la cola pone la canción en su lugar: detrás no sonaría nunca", arguments: [true, false])
    func enqueueWhileAStationPlays(next: Bool) async {
        coordinator.playStation(MediaCard(id: "s", title: "Radio", route: .station(id: "ra.1")))
        await settle()
        if next { coordinator.enqueue(rows("X")[0], in: nil, next: true) } else { coordinator.enqueueAll(in: album("XY"), at: .last) }
        #expect(bar.nowPlaying?.title == "X")
        #expect(bar.nowPlaying?.isLive == false)
        await settle()
        #expect(backend.currentTitle?.title == "X" && backend.isPlaying)
    }

    private var radio: MediaCard { MediaCard(id: "s", title: "Radio", route: .station(id: "ra.1")) }
    /// La tarjeta se pulsa ahora y sus canciones llegan a los 2 segundos.
    private func playSlowCard(_ ids: String) {
        coordinator.showLoading(card)
        coordinator.cardTask = Task {
            try? await clock.sleep(for: .seconds(2))
            if !Task.isCancelled { coordinator.playAll(in: album(ids), shuffled: false, from: card, routeName: "album") }
        }
    }

    @Test("Con una emisora, lo que se añade mientras carga una tarjeta también va detrás de sus canciones")
    func enqueueWhileACardLoadsOverAStation() async {
        coordinator.playStation(radio)
        await settle()
        playSlowCard("ABC")
        await clock.advance(milliseconds: 200)
        coordinator.enqueue(rows("X")[0], in: nil, next: false)
        #expect(bar.nowPlaying?.title == "Tarjeta" && coordinator.cardTask != nil)
        await settle(3000)
        #expect(queueText == "|A|BCX" && backend.currentTitle?.title == "A" && backend.isPlaying)

        // Y si la tarjeta se descarta pausando, queda lista en el sitio de la emisora, sin sonar.
        coordinator.playStation(radio)
        await settle()
        playSlowCard("ABC")
        coordinator.enqueue(rows("X")[0], in: nil, next: false)
        bar.actions.togglePlayPause?()
        await settle(3000)
        #expect(bar.nowPlaying?.title == "X" && bar.nowPlaying?.isPlaying == false && !backend.isPlaying)
    }

    enum Meanwhile: CaseIterable { case nothing, pauses, pausesAndResumes, choosesAnotherStation }

    /// Detrás de una emisora se vería como lo siguiente, pero no sonaría nunca.
    @Test("Lo que llega tarde con una emisora ocupa su sitio, en pausa si está en pausa; y no quita la que se elige después", arguments: Meanwhile.allCases)
    func lateAdditionOverAStation(meanwhile: Meanwhile) async {
        coordinator.playStation(radio)
        await settle()
        coordinator.enqueueAll(at: .next) {
            try? await clock.sleep(for: .seconds(2))
            return album("XY")
        }
        await clock.advance(milliseconds: 200)
        switch meanwhile {
        case .nothing: break
        case .pauses: bar.actions.togglePlayPause?()
        case .pausesAndResumes:
            bar.actions.togglePlayPause?()
            await settle(100)
            bar.actions.togglePlayPause?()
        case .choosesAnotherStation: coordinator.playStation(MediaCard(id: "t", title: "Otra", route: .station(id: "ra.2")))
        }
        await settle(3000)
        guard meanwhile != .choosesAnotherStation else {
            #expect(queueText == "|Otra|" && backend.isPlaying)
            return
        }
        #expect(queueText.hasSuffix("|X|Y") && bar.queue.sourceTitle == "Álbum de prueba")
        #expect(bar.nowPlaying?.isLive == false && bar.nowPlaying?.isPlaying == (meanwhile != .pauses))
        #expect(backend.isPlaying == (meanwhile != .pauses))
        if meanwhile == .pauses { bar.actions.togglePlayPause?() }
        await settle()
        #expect(backend.currentTitle?.title == "X" && backend.isPlaying)
    }

    // Lo que se arrastra a la cola.

    private func entry(_ title: String) throws -> QueueEntry.ID { try #require((bar.queue.upcoming + bar.queue.history).first { $0.title == title }).id }

    @Test("Lo que se suelta en medio de la cola entra ahí, en su orden, y así suena", arguments: ["B": "|A|XYZBCD", "C": "|A|BXYZCD", "D": "|A|BCXYZD"])
    func droppedInTheMiddle(target: String, expected: String) async throws {
        play("A", in: "ABCD")
        await settle()
        #expect(coordinator.enqueueAll(in: album("XYZ"), at: .before(try entry(target))))
        #expect(queueText == expected)
        await settle()
        for title in expected.dropFirst(3) {
            bar.actions.next?()
            await settle()
            #expect(backend.currentTitle?.title == String(title))
        }
    }

    @Test("De lo que se suelta en medio no se dice que va a continuación ni al final")
    func droppedInTheMiddleIsNotAnnounced() async throws {
        var told: [String] = []
        coordinator.onEnqueue = { told.append("\($0) \($1)") }
        play("A", in: "ABC")
        await settle()
        coordinator.enqueueAll(in: album("XY"), at: .before(try entry("C")))
        #expect(told.isEmpty)
        for place in [QueuePlace.next, .last, .bottom] { coordinator.enqueueAll(in: album("X"), at: place) }
        #expect(told == ["1 true", "1 false", "1 false"])
    }

    @Test("Con la lista acabada también entra donde se suelta")
    func droppedInAFinishedList() async throws {
        play("D", in: "ABCD")
        await settle()
        backend.reachEnd()
        await settle()
        #expect(queueText == "|A|BCD")
        coordinator.enqueueAll(in: album("XY"), at: .before(try entry("C")))
        #expect(queueText == "|A|BXYCD")
    }

    @Test("Con la lista acabada, lo soltado debajo de la última va detrás, y «Añadir a la cola» sigue por lo nuevo", arguments: ["ABCD": "|A|BCDXY", "A": "|A|XY"])
    func droppedBelowAFinishedList(list: String, expected: String) async throws {
        for (place, text) in [(QueuePlace.bottom, expected), (.last, "\(list)|X|Y")] {
            play(list.last!, in: list)
            await settle()
            backend.reachEnd()
            await settle()
            coordinator.enqueueAll(in: album("XY"), at: place)
            #expect(queueText == text)
            // Suena lo que se enseña como actual.
            bar.actions.togglePlayPause?()
            await settle()
            #expect(queueText == text && backend.currentTitle?.title == bar.queue.current?.title && backend.isPlaying)
        }
    }

    /// Mientras llegan las canciones de un álbum, la lista se acaba y se vuelve a enseñar desde el principio.
    @Test("Si la canción delante de la que iba es ahora la primera de la lista acabada, entra detrás de ella")
    func theTargetIsFirstAgain() async throws {
        play("A", in: "AB")
        await settle()
        let b = try entry("B")
        bar.actions.next?()
        await settle()
        let a = try entry("A")
        backend.reachEnd()
        await settle()
        #expect(queueText == "|A|B")
        coordinator.enqueueAll(in: album("X"), at: .before(a))
        #expect(queueText == "|A|XB")
        coordinator.enqueueAll(in: album("Y"), at: .before(b))
        #expect(queueText == "|A|XYB")
    }

    enum Target: CaseIterable { case plays, hasPlayed, isRemoved }

    /// Las canciones de un álbum pueden tardar, y mientras tanto la cola sigue.
    @Test("Si la canción delante de la que iba ya no está pendiente, entra en primer lugar o, si se ha quitado, al final", arguments: Target.allCases)
    func theTargetIsGone(target: Target) async throws {
        play("A", in: "ABCD")
        await settle()
        let b = try entry("B")
        coordinator.enqueueAll(at: .before(b)) {
            try? await clock.sleep(for: .seconds(2))
            return album("XY")
        }
        await clock.advance(milliseconds: 200)
        switch target {
        case .plays: bar.actions.next?()
        case .hasPlayed:
            bar.actions.next?()
            bar.actions.next?()
        case .isRemoved: bar.actions.removeEntry?(b)
        }
        await settle(3000)
        #expect(queueText == ["A|B|XYCD", "AB|C|XYD", "|A|CDXY"][Target.allCases.firstIndex(of: target)!])
    }

    @Test("Con la lista acabada, mover y vaciar hacen lo que se ve, y «siguiente» va a la segunda")
    func finishedList() async throws {
        play("D", in: "ABCD")
        await settle()
        backend.reachEnd()
        await settle()
        #expect(queueText == "|A|BCD")
        let d = try #require(bar.queue.upcoming.last), b = try #require(bar.queue.upcoming.first)
        _ = bar.queue.move(d.id, before: b.id)
        bar.actions.moveEntry?(d.id, b.id)
        #expect(queueText == "|A|DBC")
        bar.actions.moveEntry?(d.id, nil)
        #expect(queueText == "|A|BCD")
        bar.actions.next?()
        #expect(queueText == "A|B|CD")
        #expect(bar.nowPlaying?.isPlaying == false)
        await settle()
        bar.actions.playEntry?(try #require(bar.queue.upcoming.last).id)
        await settle()
        backend.reachEnd()
        await settle()
        #expect(queueText == "|A|BCD")
        bar.actions.clearUpcoming?()
        #expect(queueText == "|A|")
        bar.actions.togglePlayPause?()
        await settle()
        #expect(backend.currentTitle?.title == "A" && backend.isPlaying)
    }

    /// Con 3.000 canciones, traducirla otra vez en cada pausa es trabajo para nada.
    @Test("Pausar, reanudar o saltar dentro de la canción no vuelve a traducir la cola")
    func queueIsNotTranslatedForNothing() async throws {
        play("A", in: "ABC")
        await settle()
        let marker = try #require(bar.queue.upcoming.last)
        _ = bar.queue.remove(marker.id)
        bar.actions.togglePlayPause?()
        bar.actions.togglePlayPause?()
        bar.actions.seek?(0.5)
        await settle()
        #expect(queueText == "|A|B", "se habría corregido al traducirla")
        bar.actions.toggleShuffle?()
        #expect(bar.queue.upcoming.count == 2)
    }
}

/// Preparar una canción con el ratón encima.
@MainActor
@Suite("Coordinador: preparar por adelantado")
struct PlayerCoordinatorPreparationTests {
    let clock = ManualClock()
    let backend: FakeBackend
    let store = LocalStore.inMemory()
    let box = PlayerCoordinatorTests.Box()
    let coordinator: PlayerCoordinator

    init() {
        backend = FakeBackend(clock: clock)
        coordinator = PlayerCoordinatorTests.makeCoordinator(backend: backend, store: store, box: box, clock: clock)
    }

    private func rows(_ ids: String) -> [TrackRow] {
        ids.map { TrackRow(id: String($0), title: String($0), artist: "Artista", album: "Álbum", durationMs: 200_000) }
    }

    private func settle(_ ms: Int = 500) async {
        if let engine = box.engine { await clock.finishOrder(of: engine) }
        await clock.advance(milliseconds: ms)
    }

    /// Espera a que la preparación llegue al reproductor del sistema.
    private func prepared() async { await settle(300) }

    @Test("El ratón sobre «Reproducir» deja lista la primera que se pueda reproducir")
    func preparesTheFirstOfAPage() async {
        coordinator.prepareFirst(of: .tracks(title: "Lista", rows("XYZ")), for: "page")
        await prepared()
        #expect(backend.log == ["cola X", "preparar"])
        coordinator.prepareFirst(of: nil, for: "otra")
        #expect(backend.log == ["cola X", "preparar"])
    }

    @Test func elRatonEncimaPreparaSinCambiarLaBarraNiLaCola() async {
        coordinator.prepare(rows("X")[0])
        await prepared()
        #expect(backend.log == ["cola X", "preparar"])
        #expect(coordinator.bar.nowPlaying == nil)
        #expect(coordinator.bar.queue.current == nil)
        #expect(coordinator.engineStatus == .stopped)
    }

    @Test func pulsarLaPreparadaNoVuelveACargarLaCola() async {
        let page = PageContent.tracks(title: "Canciones", rows("WXYZ"))
        coordinator.prepare(rows("X")[0])
        await prepared()
        backend.clearLog()
        coordinator.play(rows("X")[0], in: page, routeName: "prueba")
        await settle()
        #expect(!backend.log.contains { $0.hasPrefix("cola") }, "aprovecha la preparada: \(backend.log)")
        #expect(coordinator.bar.nowPlaying?.title == "X")
        #expect(coordinator.bar.queue.upcoming.map(\.title) == ["Y", "Z"])
    }

    @Test func unaTarjetaDeCancionPreparadaSuenaSinVolverACargar() async {
        let row = rows("X")[0]
        coordinator.prepare(row)
        await prepared()
        backend.clearLog()
        // Así la reproduce una tarjeta: ella sola, sin página.
        coordinator.play(row, in: nil, routeName: "card")
        await settle()
        #expect(!backend.log.contains { $0.hasPrefix("cola") }, "aprovecha la preparada: \(backend.log)")
        #expect(coordinator.bar.nowPlaying?.title == "X")
    }

    @Test func pasarPorVariasFilasSoloPreparaLaUltima() async {
        for row in rows("MNOP") {
            coordinator.prepare(row)
            await clock.advance(milliseconds: 20)
        }
        await prepared()
        #expect(backend.log == ["cola P", "preparar"])
    }

    @Test func salirDeUnaFilaCuandoYaSeEstaEnOtraNoCancela() async {
        let all = rows("AB")
        // El aviso de entrar en B llega antes que el de salir de A.
        coordinator.prepare(all[0])
        coordinator.prepare(all[1])
        coordinator.cancelPreparation(of: all[0])
        await prepared()
        #expect(backend.log == ["cola B", "preparar"])
    }

    @Test func salirAntesDeTiempoNoPreparaNada() async {
        let row = rows("A")[0]
        coordinator.prepare(row)
        coordinator.cancelPreparation(of: row)
        await settle()
        #expect(backend.log.isEmpty)
    }

    @Test func prepararMientrasSuenaNoCambiaLoQueSeVe() async {
        let page = PageContent.tracks(title: "Canciones", rows("ABC"))
        coordinator.play(rows("A")[0], in: page, routeName: "prueba")
        await settle()
        let before = coordinator.bar.queue
        coordinator.prepare(rows("X")[0])
        await settle()
        #expect(coordinator.bar.nowPlaying?.title == "A")
        #expect(coordinator.bar.queue == before)
    }

    @Test func unaFilaQueNoSePuedeReproducirNoArrancaElMotor() {
        let row = TrackRow(id: "v", title: "Vídeo", artist: "Artista", album: "", durationMs: 1000, isPlayable: false)
        coordinator.prepare(row)
        #expect(box.created == 0)
    }
}

/// La conexión de la letra con el reproductor: aparte, para no tocar las pruebas de arriba.
extension PlayerCoordinatorTests {
    @Test("Sin servicio de letra el botón queda desactivado; con él, hay abrir y cerrar")
    func lyricsActions() {
        play("A", in: "AB")
        #expect(bar.actions.showLyrics == nil && bar.actions.hideLyrics == nil)

        let other = Box()
        let connected = Self.makeCoordinator(backend: FakeBackend(clock: clock), store: store, box: other, clock: clock)
        let server = StubServer { _, _ in .offline }
        let access = APIAccess(state: store.state) { makeClient(server, context: $0) }
        connected.lyrics = LyricsService(bar: connected.bar, repository: LyricsRepository(access: access, cache: store.responses))
        connected.play(TrackRow(id: "A", title: "A", artist: "a"), in: nil, routeName: "album")
        #expect(connected.bar.actions.showLyrics != nil && connected.bar.actions.hideLyrics != nil)
        #expect(server.received.isEmpty)
    }

    @Test("Lo que dice el catálogo de la letra llega a la barra, y si luego resulta que no hay, no se olvida al pausar")
    func hasLyrics() {
        for known in [true, false, nil] as [Bool?] {
            let connected = Self.makeCoordinator(backend: FakeBackend(clock: clock), store: store, box: Box(), clock: clock)
            connected.play(TrackRow(id: "A", title: "A", artist: "a", hasLyrics: known), in: nil, routeName: "album")
            #expect(connected.bar.nowPlaying?.hasLyrics == known)
            connected.bar.nowPlaying?.hasLyrics = false
            connected.bar.actions.togglePlayPause?()
            #expect(connected.bar.nowPlaying?.hasLyrics == false, "el catálogo decía \(String(describing: known))")
        }
    }
}
