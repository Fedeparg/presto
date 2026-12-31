import Foundation
import PrestoUI
import Store
import Testing

@testable import AppCore
@testable import Engine
@testable import EngineTestSupport

/// Seguir con una emisora al acabarse la cola, con el motor de verdad y un reproductor del sistema de mentira.
@MainActor
@Suite("Reproducción automática")
struct AutoplayTests {
    /// Da las emisoras cuando la prueba quiere.
    @MainActor final class Stations {
        var asked: [String] = []
        /// Con `true`, la respuesta se queda esperando a `answer`.
        var holds = false
        var fails = false
        var isMissing = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func station(for track: PlayableTrack) async throws -> PlayableTrack? {
            asked.append(track.id)
            if holds { await withCheckedContinuation { waiting.append($0) } }
            if fails { throw URLError(.notConnectedToInternet) }
            return isMissing ? nil : PlayableTrack(id: "ra.\(track.id)", kind: .station, playParams: .init(id: "ra.\(track.id)", kind: "radioStation"), title: "Emisora de \(track.id)")
        }

        func answer() {
            holds = false
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    let clock = ManualClock()
    let backend: FakeBackend
    let store = LocalStore.inMemory()
    let box = PlayerCoordinatorTests.Box()
    let stations = Stations()
    let coordinator: PlayerCoordinator

    init() {
        backend = FakeBackend(clock: clock)
        coordinator = PlayerCoordinatorTests.makeCoordinator(backend: backend, store: store, box: box, clock: clock)
        coordinator.connectAutoplay(stations.station)
    }

    private var bar: PlayerBarModel { coordinator.bar }

    private func play(_ ids: String, from card: MediaCard? = nil) async {
        let rows = ids.map { TrackRow(id: String($0), title: String($0), artist: "Ana", durationMs: 200_000) }
        coordinator.playAll(in: .detail(DetailHeader(title: "Disco"), tracks: rows, more: []), shuffled: false, from: card, routeName: "album")
        await settle()
    }

    private func settle(_ ms: Int = 500) async {
        if let engine = box.engine { await clock.finishOrder(of: engine) }
        await clock.advance(milliseconds: ms)
    }

    /// La canción que suena llega a su final.
    private func reachEnd() async {
        backend.reachEnd()
        await settle()
    }

    private var isStopped: Bool { bar.nowPlaying?.isPlaying == false && !backend.isPlaying && box.engine?.status == .stopped }

    @Test("Apagada de fábrica: ni se pide nada ni sigue nada")
    func offByDefault() async {
        #expect(!bar.isAutoplayOn && bar.actions.toggleAutoplay != nil, "se puede encender antes de que suene nada")
        await play("A")
        await reachEnd()
        #expect(isStopped && stations.asked.isEmpty)
    }

    @Test("Encendida, la emisora de la última canción se pide mientras suena y entra al acabar")
    func followsWithTheStation() async throws {
        bar.actions.toggleAutoplay?()
        #expect(bar.isAutoplayOn)
        let card = MediaCard(id: "c", title: "Disco", route: .album(id: "1", library: false))
        await play("AB", from: card)
        #expect(stations.asked.isEmpty, "la que suena no es la última")
        #expect(bar.queue.sourceTitle == "Disco")
        await reachEnd()
        #expect(stations.asked == ["B"] && bar.nowPlaying?.title == "B")
        await clock.advance(milliseconds: 30_000)
        #expect(stations.asked == ["B"], "una sola vez")

        await reachEnd()
        #expect(bar.nowPlaying?.title == "Emisora de B" && bar.nowPlaying?.isPlaying == true && bar.nowPlaying?.isLoading == false)
        #expect(backend.text == "[ra.B]" && backend.isPlaying)
        #expect(bar.queue.sourceTitle == nil && bar.queue.history.map(\.title) == ["A", "B"])
        #expect(bar.nowPlaying?.trackIDs.contains(card.markID) == false, "la tarjeta del disco ya no es lo que suena")

        // «Anterior» vuelve al disco, y al acabar otra vez, a la emisora.
        bar.actions.previous?()
        await settle()
        #expect(bar.nowPlaying?.title == "B" && bar.queue.sourceTitle == "Disco" && bar.queue.upcoming.isEmpty)
        await reachEnd()
        #expect(bar.nowPlaying?.title == "Emisora de B" && stations.asked == ["B"])
    }

    @Test("Se recuerda entre arranques, y se puede apagar con la última canción sonando")
    func remembered() async {
        bar.actions.toggleAutoplay?()
        let other = PlayerCoordinatorTests.makeCoordinator(backend: backend, store: store, box: box, clock: clock)
        other.connectAutoplay(stations.station)
        #expect(other.bar.isAutoplayOn)

        await play("A")
        #expect(stations.asked == ["A"])
        bar.actions.toggleAutoplay?()
        await reachEnd()
        #expect(isStopped)
        #expect(store.state.value(for: .playerAutoplay) == false)
    }

    @Test("Encenderla con la última ya sonando también vale")
    func turnedOnLate() async {
        await play("A")
        bar.actions.toggleAutoplay?()
        await clock.advance(milliseconds: 100)
        #expect(stations.asked == ["A"])
        await reachEnd()
        #expect(bar.nowPlaying?.title == "Emisora de A" && backend.isPlaying)
    }

    @Test("Con algo detrás o repitiendo, la cola no se acaba: no se pide")
    func nothingToFollow() async {
        bar.actions.toggleAutoplay?()
        await play("AB")
        bar.actions.cycleRepeat?()
        await reachEnd()
        #expect(bar.nowPlaying?.title == "B" && stations.asked.isEmpty)
        await reachEnd()
        #expect(bar.nowPlaying?.title == "A" && stations.asked.isEmpty)
    }

    enum Meanwhile: CaseIterable { case nothing, plays, turnsOff, opensVideo, resumes, addsASong }

    @Test("Si la emisora tarda, entra al llegar; salvo que entretanto se haya elegido otra cosa", arguments: Meanwhile.allCases)
    func lateStation(meanwhile: Meanwhile) async {
        stations.holds = true
        bar.actions.toggleAutoplay?()
        await play("A")
        await reachEnd()
        #expect(isStopped && stations.asked == ["A"])
        switch meanwhile {
        case .nothing: break
        case .plays: await play("XY")
        case .turnsOff: bar.actions.toggleAutoplay?()
        // Lo que hace un vídeo al abrirse.
        case .opensVideo: coordinator.cancelLoading()
        case .resumes: bar.actions.togglePlayPause?()
        case .addsASong: coordinator.enqueue(TrackRow(id: "X", title: "X", artist: "Ana"), in: nil, next: false)
        }
        stations.answer()
        await settle()
        switch meanwhile {
        case .nothing: #expect(bar.nowPlaying?.title == "Emisora de A" && backend.isPlaying)
        case .plays: #expect(bar.nowPlaying?.title == "X" && backend.isPlaying)
        case .turnsOff, .opensVideo: #expect(isStopped)
        case .resumes: #expect(bar.nowPlaying?.title == "A" && backend.isPlaying)
        case .addsASong:
            #expect(isStopped && bar.nowPlaying?.title == "X", "lo siguiente es lo que se ha añadido")
            bar.actions.togglePlayPause?()
            await settle()
            #expect(backend.currentTitle?.title == "X" && backend.isPlaying)
        }
    }

    @Test("«Siguiente» en la última canción pasa a la emisora, y en pausa sigue en pausa", arguments: [true, false])
    func skipsToTheStation(isPaused: Bool) async {
        bar.actions.toggleAutoplay?()
        await play("AB")
        bar.actions.next?()
        await settle()
        #expect(bar.nowPlaying?.title == "B" && stations.asked == ["B"])
        if isPaused { bar.actions.togglePlayPause?() }
        bar.actions.next?()
        #expect(bar.nowPlaying?.title == "Emisora de B" && bar.nowPlaying?.isPlaying == !isPaused, "en la misma llamada")
        await settle()
        #expect(backend.text == "[ra.B]" && backend.isPlaying == !isPaused)
        #expect(bar.queue.history.map(\.title) == ["A", "B"])
    }

    enum AfterSkipping: CaseIterable { case nothing, endsFirst, seeks, pauses, adds, repeats }

    @Test("Si la emisora no ha llegado al pulsar «siguiente», la canción sigue y se pasa a ella al llegar; salvo que se haga otra cosa", arguments: AfterSkipping.allCases)
    func skipsToALateStation(then: AfterSkipping) async {
        stations.holds = true
        bar.actions.toggleAutoplay?()
        await play("A")
        bar.actions.next?()
        await settle()
        #expect(bar.nowPlaying?.title == "A" && backend.isPlaying)
        switch then {
        case .nothing: break
        case .endsFirst: await reachEnd()
        case .seeks: bar.actions.seek?(0.1)
        case .pauses: bar.actions.togglePlayPause?()
        case .adds: coordinator.enqueue(TrackRow(id: "X", title: "X", artist: "Ana"), in: nil, next: false)
        case .repeats: bar.actions.cycleRepeat?()
        }
        await settle()
        stations.answer()
        await settle()
        let enters = then == .nothing || then == .endsFirst
        #expect(bar.nowPlaying?.title == (enters ? "Emisora de A" : "A"))
        #expect(backend.isPlaying == (then != .pauses))
    }

    @Test("Apagada, sin emisora o repitiendo la canción, «siguiente» en la última no hace nada", arguments: [true, false])
    func skipWithNothingToFollow(isOn: Bool) async {
        if isOn { bar.actions.toggleAutoplay?() }
        stations.isMissing = true
        await play("A")
        bar.actions.next?()
        await settle()
        #expect(bar.nowPlaying?.title == "A" && backend.isPlaying)
        stations.isMissing = false
        await play("B")
        for _ in 0..<2 { bar.actions.cycleRepeat?() }
        bar.actions.next?()
        await settle()
        #expect(bar.nowPlaying?.title == "B" && backend.isPlaying)
    }

    @Test("Sin red al pedirla, se vuelve a intentar una vez al acabar; y si no hay emisora, la cola se acaba como siempre")
    func failures() async {
        var errors: [PlayerError] = []
        coordinator.onError = { errors.append($0) }
        bar.actions.toggleAutoplay?()
        stations.fails = true
        await play("A")
        await clock.advance(milliseconds: 20_000)
        #expect(stations.asked == ["A"], "no se insiste mientras suena")
        await reachEnd()
        #expect(isStopped && stations.asked == ["A", "A"])
        await clock.advance(milliseconds: 20_000)
        #expect(stations.asked.count == 2)

        stations.fails = false
        await play("B")
        stations.isMissing = true
        await play("C")
        await reachEnd()
        #expect(isStopped && stations.asked == ["A", "A", "B", "C"] && errors.isEmpty)
    }

    @Test("Con una tarjeta cargando manda la tarjeta")
    func pendingCardWins() async {
        bar.actions.toggleAutoplay?()
        await play("A")
        coordinator.showLoading(MediaCard(id: "c", title: "Lenta"))
        await reachEnd()
        #expect(bar.nowPlaying?.title == "Lenta" && !backend.isPlaying)
    }

    @Test("Al irse la cuenta no queda nada pedido")
    func accountForgotten() async {
        stations.holds = true
        bar.actions.toggleAutoplay?()
        await play("A")
        await reachEnd()
        coordinator.forgetAccount()
        stations.answer()
        await settle()
        #expect(bar.nowPlaying == nil && !backend.isPlaying)
    }

    // MARK: De dónde sale la emisora

    private func track(_ id: String, kind: PlayableTrack.Kind = .song) -> PlayableTrack {
        PlayableTrack(id: id, kind: kind, playParams: .init(id: id, kind: "song"), title: id)
    }

    @Test("Se le pide a Apple por el número de catálogo, también con una canción de la biblioteca")
    func appleStation() async throws {
        let body = try fixture("station-song-seeded")
        let server = StubServer { url, _ in
            switch url.path {
            case "/v1/me/storefront": .json(Sample.storefront)
            case "/v1/catalog/es/songs/1488408568/station": StubServer.Reply(status: 200, body: body)
            case "/v1/catalog/es/songs/500/station": StubServer.Reply(status: 500, body: Data())
            default: StubServer.Reply(status: 404, body: Data(#"{"errors":[{"status":"404","code":"40400","title":"Resource Not Found"}]}"#.utf8))
            }
        }
        let source = Autoplay.source(access: makeAccess(server, store: store)) { $0 == "i.1" ? "1488408568" : nil }

        for song in [track("1488408568"), track("i.1", kind: .librarySong)] {
            let station = try #require(try await source(song))
            #expect(station.id == "ra.1488408568" && station.kind == .station && station.title == "Blinding Lights Station")
            #expect(station.playParams?.kind == "radioStation" && station.artworkTemplate != nil && station.isPlayable)
        }
        // Una canción subida por el usuario, o una emisora: ni se pregunta.
        let before = server.received.count
        #expect(try await source(track("i.2", kind: .librarySong)) == nil)
        #expect(try await source(track("ra.1", kind: .station)) == nil)
        #expect(server.received.count == before)
        // Que no exista no es un fallo; que Apple falle, sí: se puede volver a intentar.
        #expect(try await source(track("404")) == nil)
        await #expect(throws: (any Error).self) { _ = try await source(track("500")) }
    }
}
