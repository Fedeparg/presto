import Foundation
import Testing

@testable import AppCore
@testable import Engine
@testable import EngineTestSupport
@testable import PrestoUI
import Store

/// Cuánto sigue diciendo la barra «cargando» con la canción ya sonando. Con el servicio de mentira que tarda en decir la
/// posición, como el de verdad, y un reloj que va de milisegundo en milisegundo.
@MainActor
@Suite("Del sonido al fin de la carga")
struct LoadingEndTests {
    enum Way: CaseIterable { case click, next, manyNext, previous, queueRow, card, seekWhileLoading, pauseWhileLoading }

    let clock = ManualClock()
    let service: FakeService
    let coordinator: PlayerCoordinator
    private var bar: PlayerBarModel { coordinator.bar }

    init() {
        service = FakeService(clock: clock)
        coordinator = PlayerCoordinatorTests.makeCoordinator(backend: service, store: .inMemory(), box: .init(), clock: clock)
    }

    private func page(_ ids: String) -> PageContent {
        .detail(DetailHeader(title: "Álbum"), tracks: ids.map { TrackRow(id: String($0), title: String($0), artist: "Artista", durationMs: 200_000) }, more: [])
    }

    private func play(_ index: Int, of ids: String) {
        let page = page(ids)
        coordinator.play(TrackRow(id: String(Array(ids)[index]), title: "", artist: ""), in: page, routeName: "album")
    }

    @Test("Con la canción sonando, la carga se acaba enseguida, y antes la posición no avanza", arguments: Way.allCases)
    func endsWithTheSound(_ way: Way) async throws {
        if way != .click, way != .card, way != .seekWhileLoading, way != .pauseWhileLoading {
            play(1, of: "ABCDEFGH")
            await clock.advance(by: .seconds(3))
            service.clearLog()
        }
        switch way {
        case .click: play(1, of: "ABCDE")
        case .next: bar.actions.next?()
        case .manyNext:
            for _ in 0..<4 {
                bar.actions.next?()
                await clock.advance(milliseconds: 300)
            }
            bar.actions.next?()
        case .previous: bar.actions.previous?()
        case .queueRow: bar.actions.playEntry?(bar.queue.upcoming[2].id)
        case .card:
            coordinator.showLoading(MediaCard(id: "c", title: "Tarjeta", route: .album(id: "1", library: false)))
            await clock.advance(milliseconds: 700)
            #expect(coordinator.playAll(in: page("ABC"), shuffled: false, routeName: "album"))
        case .seekWhileLoading:
            play(1, of: "ABCDE")
            await clock.advance(milliseconds: 400)
            bar.actions.seek?(0.5)
        case .pauseWhileLoading:
            play(1, of: "ABCDE")
            await clock.advance(milliseconds: 400)
            bar.actions.togglePlayPause?()
            await clock.advance(milliseconds: 100)
            bar.actions.togglePlayPause?()
        }
        let asked = try #require(bar.nowPlaying)
        let start = clock.now
        var sounds: Double?, ends: Double?, moved = 0.0
        for _ in 0..<6000 where ends == nil || sounds == nil {
            let now = try #require(bar.nowPlaying)
            let elapsed = (clock.now - start).seconds
            // Al saltar, el servicio puede seguir con la de antes: cuenta la pedida.
            if sounds == nil, service.isSounding, service.currentTitle?.title == asked.title, way != .seekWhileLoading || service.elapsed >= 100 { sounds = elapsed }
            if sounds == nil { moved = max(moved, now.elapsed(at: clock.date) - asked.position) }
            if ends == nil, !now.isLoading { ends = elapsed }
            await clock.advance(milliseconds: 1)
        }
        let late = try #require(ends) - #require(sounds)
        // Lo que tarda el servicio en mandar la posición (88 ms al cambiar de canción) y el motor en leerla dos veces.
        // Con otra orden mientras carga, este servicio carga otra vez y la orden no vuelve hasta que acaba, aunque ya suene
        // por las anteriores: entre las dos van 400 y 500 ms, y con cinco «siguiente» 620. No se sabe si el de verdad lo hace.
        let limit = switch way { case .seekWhileLoading: 0.45; case .pauseWhileLoading: 0.55; case .manyNext: 0.65; default: 0.15 }
        #expect(late < limit, "tarde: \(late) s")
        #expect(late >= 0, "aún no sonaba")
        #expect(moved < 0.05, "la posición ha avanzado \(moved) s sin sonar")
    }
}
