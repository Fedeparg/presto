import Testing
@testable import VideoEngine

@Suite("Estados de un vídeo")
struct VideoStatusTests {
    private func after(_ messages: [VideoMessage], from status: VideoStatus = VideoStatus()) -> VideoStatus {
        messages.reduce(status) { $0.applying($1) }
    }

    @Test("Cargar, sonar, pausar y acabar")
    func normalLife() {
        #expect(after([.state(1)]).phase == .loading)
        #expect(after([.state(1), .state(2)]).phase == .playing)
        #expect(after([.state(2), .time(position: 4, duration: 100), .state(3)]).phase == .paused)
        #expect(after([.state(2), .state(5)]).phase == .ended)
        #expect(after([.state(2), .state(10)]).phase == .ended)
    }

    @Test("La pausa de paso que hay al cargar no es una pausa")
    func pauseWhileLoading() {
        #expect(after([.state(1), .state(3)]).phase == .loading)
    }

    @Test("Quedarse sin datos vuelve a «cargando» y saltar no cambia nada")
    func stalling() {
        let playing = after([.state(2), .time(position: 4, duration: 100)])
        #expect(after([.state(8)], from: playing).phase == .loading)
        #expect(after([.state(9)], from: playing).phase == .loading)
        #expect(after([.state(6)], from: playing).phase == .playing)
    }

    @Test("La posición no pasa del final y la duración no se pierde")
    func times() {
        let status = after([.time(position: 5, duration: 100), .time(position: 120, duration: 100), .time(position: 7, duration: nil)])
        #expect(status.duration == 100)
        #expect(status.position == 7)
        #expect(after([.time(position: 120, duration: 100)]).position == 100)
    }

    @Test("Un fallo se queda aunque lleguen avisos después")
    func failureStays() {
        let failed = after([.state(2), .failure(.network), .state(2), .time(position: 3, duration: 9)])
        #expect(failed.phase == .failed(.network))
    }

    @Test("Los códigos de MusicKit JS", arguments: [
        ("NOT_FOUND", VideoError.notFound), ("CONTENT_EQUIVALENT", .needsEquivalent), ("TOKEN_EXPIRED", .unauthorized),
        ("SUBSCRIPTION_ERROR", .subscriptionRequired), ("PREVIEW_ONLY", .subscriptionRequired), ("GEO_BLOCK", .restricted),
        ("SCRIPT", .network), ("TIMEOUT", .timeout), ("ALGO_NUEVO", .other("ALGO_NUEVO")),
    ])
    func reasons(reason: String, error: VideoError) {
        #expect(VideoError(reason: reason) == error)
    }

    @Test("De la página solo se acepta lo que se entiende")
    func messages() {
        #expect(VideoMessage(["kind": "state", "value": 2]) == .state(2))
        #expect(VideoMessage(["kind": "time", "position": 1.5, "duration": 9.0]) == .time(position: 1.5, duration: 9))
        #expect(VideoMessage(["kind": "time", "position": 1.5, "duration": 0.0]) == .time(position: 1.5, duration: nil))
        #expect(VideoMessage(["kind": "time", "position": Double.nan]) == nil)
        #expect(VideoMessage(["kind": "time", "position": -1.0]) == nil)
        #expect(VideoMessage(["kind": "otra cosa"]) == nil)
        #expect(VideoMessage("texto") == nil)
        #expect(VideoMessage(["kind": "state", "value": "2"]) == nil)
        #expect(VideoMessage(["kind": "error"]) == .failure(.other("")))
    }
}
