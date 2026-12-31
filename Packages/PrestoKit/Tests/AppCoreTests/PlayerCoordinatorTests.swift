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

    let backend = FakeBackend()
    let store = LocalStore.inMemory()
    let box = Box()
    let coordinator: PlayerCoordinator

    init() {
        coordinator = Self.makeCoordinator(backend: backend, store: store, box: box)
    }

    static func makeCoordinator(backend: FakeBackend, store: LocalStore, box: Box) -> PlayerCoordinator {
        PlayerCoordinator(state: store.state) {
            let engine = PlayerEngine(backend: backend)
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
        await box.engine?.waitForPendingOrder()
        try? await Task.sleep(for: .milliseconds(ms))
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
        #expect(paused.elapsed(at: .now.addingTimeInterval(30)) == paused.position)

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

    @Test("Con una tarjeta cargando, aleatorio y repetir enseñan los del motor y dejan lo que se elige", arguments: [NowPlaying.RepeatMode.off, .all, .one], [NowPlaying.RepeatMode.off, .all, .one])
    func orderWhileACardLoads(from: NowPlaying.RepeatMode, to: NowPlaying.RepeatMode) async {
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
        bar.nowPlaying?.positionDate = .now
        bar.actions.seek?(0.5)
        #expect(bar.nowPlaying?.position == 100)
        #expect(bar.nowPlaying?.isLoading == false)
        await settle()
        #expect(backend.log.contains("posición 100"))
        let shown = try #require(bar.nowPlaying)
        #expect(shown.isPlaying)
        #expect(abs(shown.elapsed(at: .now) - backend.time) < 0.5)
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
        try? await Task.sleep(for: .milliseconds(150))
        #expect(backend.volumes.last == 0.6)
        #expect(backend.volumes.count - before < 10)
        #expect(store.state.value(for: .playerVolume) == 0.6)

        // Otro arranque con los mismos datos.
        let secondBackend = FakeBackend()
        let second = Self.makeCoordinator(backend: secondBackend, store: store, box: Box())
        #expect(second.bar.volume == 0.6)
        second.play(rows("A")[0], in: album("A"), routeName: "album")
        #expect(second.bar.volume == 0.6)
        #expect(secondBackend.volumes.contains(0.6))
    }

    @Test("Antes de que suene nada el volumen ya se puede cambiar, sin arrancar el motor, y vale para la primera canción")
    func volumeBeforePlaying() async {
        let backend = FakeBackend()
        var engines = 0
        let coordinator = PlayerCoordinator(state: store.state) {
            engines += 1
            return PlayerEngine(backend: backend)
        }
        #expect(coordinator.bar.volume == 1)
        coordinator.bar.volume = 0.3
        coordinator.bar.actions.setVolume?(0.3)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(engines == 0 && store.state.value(for: .playerVolume) == 0.3)
        coordinator.play(rows("A")[0], in: album("A"), routeName: "album")
        #expect(engines == 1 && coordinator.bar.volume == 0.3 && backend.volumes.last == 0.3)
    }

    @Test("Un volumen fuera de rango se recorta")
    func volumeClamped() async {
        play("A", in: "A")
        bar.actions.setVolume?(7)
        try? await Task.sleep(for: .milliseconds(100))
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
        await settle()
        #expect(backend.isPlaying)
        #expect(bar.nowPlaying?.isLoading == false)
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
        coordinator.playStation(MediaCard(id: "s", title: "Radio de prueba", subtitle: "Emisora", route: .station(id: "ra.1")))
        #expect(bar.nowPlaying?.title == "Radio de prueba")
        #expect(bar.nowPlaying?.isLive == true)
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
}

/// Preparar una canción con el ratón encima.
@MainActor
@Suite("Coordinador: preparar por adelantado")
struct PlayerCoordinatorPreparationTests {
    let backend = FakeBackend()
    let store = LocalStore.inMemory()
    let box = PlayerCoordinatorTests.Box()
    let coordinator: PlayerCoordinator

    init() {
        coordinator = PlayerCoordinatorTests.makeCoordinator(backend: backend, store: store, box: box)
    }

    private func rows(_ ids: String) -> [TrackRow] {
        ids.map { TrackRow(id: String($0), title: String($0), artist: "Artista", album: "Álbum", durationMs: 200_000) }
    }

    private func settle(_ ms: Int = 500) async {
        await box.engine?.waitForPendingOrder()
        try? await Task.sleep(for: .milliseconds(ms))
    }

    /// Espera a que la preparación llegue al reproductor del sistema. Con todas las pruebas a la
    /// vez el hilo principal va cargado y un tiempo fijo no basta.
    private func prepared(timeout: Duration = .seconds(10)) async {
        let deadline = ContinuousClock.now + timeout
        while !backend.log.contains("preparar"), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        await settle(100)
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
            try? await Task.sleep(for: .milliseconds(20))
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
        let connected = Self.makeCoordinator(backend: FakeBackend(), store: store, box: other)
        let server = StubServer { _, _ in .offline }
        let access = APIAccess(state: store.state) { makeClient(server, context: $0) }
        connected.lyrics = LyricsService(bar: connected.bar, repository: LyricsRepository(access: access, cache: store.responses))
        connected.play(TrackRow(id: "A", title: "A", artist: "a"), in: nil, routeName: "album")
        #expect(connected.bar.actions.showLyrics != nil && connected.bar.actions.hideLyrics != nil)
        #expect(server.received.isEmpty)
    }
}
