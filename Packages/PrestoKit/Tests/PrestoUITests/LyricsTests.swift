import Foundation
import Lyrics
import Testing

@testable import PrestoUI

/// Letra inventada: introducción de 8 s, dos líneas seguidas, un respiro, una tercera y una
/// cuarta tras una pausa instrumental.
private func sample(_ timing: String = "Word") -> Lyrics {
    func line(_ start: Int, _ end: Int, _ a: String, _ b: String) -> String {
        if timing == "None" { return "<p>\(a) \(b)</p>" }
        let spans = "<span begin=\"\(start).000\" end=\"\(start).500\">\(a)</span> <span begin=\"\(start + 1).000\" end=\"\(end).000\">\(b)</span>"
        return "<p begin=\"\(start).000\" end=\"\(end).000\">\(timing == "Line" ? "\(a) \(b)" : spans)</p>"
    }
    let ttml = """
    <tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal" itunes:timing="\(timing)">\
    <body><div>\(line(8, 10, "uno", "dos"))\(line(10, 12, "tres", "cuatro"))\(line(13, 15, "cinco", "seis"))</div>\
    <div>\(line(30, 32, "siete", "ocho"))</div></body></tt>
    """
    return try! LyricsParser.parse(ttml: Data(ttml.utf8))
}

private let epoch = Date(timeIntervalSinceReferenceDate: 0)

private func clock(_ position: TimeInterval, running: Bool = false, duration: TimeInterval? = 40) -> PlaybackClock {
    PlaybackClock(position: position, date: epoch, duration: duration, isRunning: running)
}

@MainActor
@Suite("Seguimiento de la letra")
struct LyricsFollowerTests {
    private func follower(at position: TimeInterval, lyrics: Lyrics = sample()) -> LyricsFollower {
        LyricsFollower(lyrics: lyrics, clock: clock(position), now: { epoch })
    }

    private func move(_ follower: LyricsFollower, to position: TimeInterval) {
        follower.update(clock: clock(position), isVisible: true)
    }

    @Test("Línea activa y sílabas cantadas en cada momento")
    func highlight() {
        let follower = follower(at: 8)
        #expect(follower.highlighted == [0])
        #expect(follower.sung[0]?.main == 0)
        move(follower, to: 9.2)
        #expect(follower.sung[0]?.main == 1)
        move(follower, to: 10)
        #expect(follower.highlighted == [1] && follower.sung[1]?.main == 0)
    }

    @Test("En un respiro sigue la línea anterior entera; en una pausa larga, los puntos")
    func gaps() {
        let follower = follower(at: 2)
        #expect(follower.interludes == [0, 3])
        #expect(follower.highlighted.isEmpty && follower.interlude == 0)
        #expect(follower.scrollRequest?.line == 0)
        move(follower, to: 12.5)
        #expect(follower.highlighted == [1] && follower.sung[1]?.main == .max && follower.interlude == nil)
        move(follower, to: 20)
        #expect(follower.highlighted.isEmpty && follower.interlude == 3)
        #expect(follower.scrollRequest?.line == 3)
        move(follower, to: 39)
        #expect(follower.highlighted == [3] && follower.interlude == nil)
    }

    @Test("El scroll solo se mueve al cambiar de línea")
    func scroll() {
        let follower = follower(at: 8)
        follower.appeared()
        #expect(follower.scrollRequest?.line == 0 && follower.scrollRequest?.isAnimated == false)
        let number = follower.scrollRequest?.number
        move(follower, to: 9.2)
        #expect(follower.scrollRequest?.number == number)
        move(follower, to: 10)
        #expect(follower.scrollRequest?.line == 1 && follower.scrollRequest?.isAnimated == true)
    }

    @Test("Mientras el usuario desplaza no se mueve; pasado un rato, vuelve a la línea")
    func manualScroll() async {
        let follower = LyricsFollower(lyrics: sample(), clock: clock(8), resumeDelay: .milliseconds(80), now: { epoch })
        follower.appeared()
        let number = follower.scrollRequest?.number
        follower.userScrollBegan()
        move(follower, to: 13)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(!follower.isFollowing && follower.scrollRequest?.number == number, "la espera no empieza hasta que suelta")
        follower.scrollEnded()
        #expect(!follower.isFollowing)
        #expect(follower.highlighted == [2], "lo resaltado sigue a la canción aunque el scroll no")
        for _ in 0..<100 where !follower.isFollowing { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(follower.isFollowing && follower.scrollRequest?.line == 2)
    }

    @Test("Pulsar una línea vuelve a seguir desde ella en el acto")
    func jump() async {
        let follower = LyricsFollower(lyrics: sample(), clock: clock(8), resumeDelay: .milliseconds(80), now: { epoch })
        follower.userScrollBegan()
        follower.jump(to: 2)
        // Al pararse la lista ya está siguiendo: no hay nada que reanudar, ni ahora ni después.
        let number = follower.scrollRequest?.number
        follower.scrollEnded()
        #expect(follower.isFollowing && follower.scrollRequest?.line == 2)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(follower.scrollRequest?.number == number, "pararse no pide otro desplazamiento")
        #expect(follower.start(ofLine: 2) == 13)
        follower.stop()
    }

    @Test("Una letra estática no resalta, no mueve el scroll ni salta")
    func unsynced() {
        let follower = follower(at: 20, lyrics: sample("None"))
        move(follower, to: 21)
        follower.appeared()
        #expect(follower.highlighted.isEmpty && follower.interludes.isEmpty && follower.scrollRequest == nil)
        #expect(follower.start(ofLine: 0) == nil)
        #expect(follower.refreshCount == 1)
    }

    @Test("Se despierta solo en los cambios, y nunca en pausa ni con la ventana tapada")
    func wakeups() async {
        // En marcha desde justo antes de la segunda sílaba de la primera línea.
        let start = Date.now
        let follower = LyricsFollower(lyrics: sample())
        follower.update(clock: PlaybackClock(position: 8.85, date: start, duration: 40, isRunning: true), isVisible: true)
        #expect(follower.sung[0]?.main == 0)
        for _ in 0..<200 where follower.sung[0]?.main != 1 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(follower.sung[0]?.main == 1)
        let count = follower.refreshCount
        try? await Task.sleep(for: .milliseconds(300))
        // El siguiente cambio está a casi un segundo: nada entre medias.
        #expect(follower.refreshCount == count)
        for (running, visible) in [(false, true), (true, false)] {
            follower.update(clock: PlaybackClock(position: 9.45, date: .now, duration: 40, isRunning: running), isVisible: visible)
            let count = follower.refreshCount
            try? await Task.sleep(for: .milliseconds(700))
            #expect(follower.refreshCount == count)
        }
        follower.stop()
    }

    @Test("El reloj del relleno solo cambia al reproducir, pausar o saltar, y se para con la ventana tapada")
    func playhead() {
        var date = epoch
        let follower = LyricsFollower(lyrics: sample(), clock: clock(8, running: true), now: { date })
        #expect(!follower.playhead.isRunning, "sin saber aún si se ve, quieto")
        follower.update(clock: clock(8, running: true), isVisible: true)
        #expect(follower.playhead == clock(8, running: true))
        date += 1.5
        follower.update(clock: clock(8, running: true), isVisible: false)
        #expect(!follower.playhead.isRunning && follower.playhead.position == 9.5)
        date += 0.5
        follower.update(clock: clock(8, running: true), isVisible: true)
        #expect(follower.playhead == clock(8, running: true), "al volver a verse va por donde va la canción")
        // En pausa es el mismo reloj, se vea o no: taparla y destaparla no cambia nada.
        for isVisible in [true, false, true] {
            follower.update(clock: clock(10), isVisible: isVisible)
            #expect(follower.playhead == clock(10))
        }
        follower.stop()
    }

    @Test("VoiceOver lee la línea entera, con la voz de fondo detrás")
    func spokenText() throws {
        let ttml = """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><body><div>\
        <p begin="1.000" end="3.000"><span begin="1.000" end="1.500">can</span><span begin="1.500" end="2.000">tar</span>\
        <span ttm:role="x-bg"><span begin="2.000" end="3.000">(sol)</span></span></p></div></body></tt>
        """
        #expect(try LyricsParser.parse(ttml: Data(ttml.utf8)).lines[0].spokenText == "cantar, (sol)")
        #expect(sample().lines[0].spokenText == "uno dos")
    }

    @Test("Pasado el final de la canción no se sigue despertando")
    func pastTheEnd() {
        let lyrics = sample()
        #expect(LyricsFollower.delay(until: lyrics.moment(at: 8000), duration: 40) == 501)
        #expect(LyricsFollower.delay(until: lyrics.moment(at: 9000), duration: 9) == nil)
        #expect(LyricsFollower.delay(until: lyrics.moment(at: 39_000), duration: 40) == nil)
    }

    @Test("El texto de una línea se parte por la última sílaba cantada")
    func attributed() {
        let part = sample().lines[0].main
        #expect(LyricsColumnText.sung(part, -1) == "")
        #expect(LyricsColumnText.sung(part, 0) == "uno")
        #expect(LyricsColumnText.sung(part, 1) == "uno dos")
        #expect(LyricsColumnText.sung(part, .max) == "uno dos")
    }
}

/// Lo resaltado de un texto, leído de sus atributos.
@MainActor
private enum LyricsColumnText {
    static func sung(_ part: Lyrics.Part, _ syllable: Int) -> String {
        let text = SungText.attributed(part, through: syllable, look: SungLook(dimmed: 0.3, size: 20, isUnderlined: false))
        return text.runs.filter { $0.foregroundColor == .primary }.map { String(text[$0.range].characters) }.joined()
    }
}

@MainActor
@Suite("La letra en el modelo del reproductor")
struct LyricsPresentationTests {
    @MainActor final class Log {
        var entries: [String] = []
    }

    private func model(_ log: Log) -> PlayerBarModel {
        let model = PlayerBarModel(nowPlaying: NowPlaying(id: "1", trackIDs: ["11"], title: "a", artist: "a", isPlaying: true, duration: 100))
        model.actions.showLyrics = { log.entries.append("pedir \(model.nowPlaying?.id ?? "-")") }
        model.actions.hideLyrics = { log.entries.append("cerrar") }
        model.actions.seek = { log.entries.append("saltar \($0)") }
        return model
    }

    @Test("Solo pide con la letra a la vista, y una vez por canción")
    func presentation() {
        let log = Log()
        let model = model(log)
        model.nowPlaying?.id = "2"
        model.lyrics.show(.unavailable, for: "2")
        #expect(log.entries.isEmpty && model.lyrics.entryID == nil)
        model.setLyricsPresented(true)
        model.setLyricsPresented(true)
        model.nowPlaying?.position = 30
        model.nowPlaying?.id = "3"
        model.lyrics.show(.unavailable, for: "3")
        model.setLyricsPresented(false)
        model.nowPlaying?.id = "4"
        #expect(log.entries == ["pedir 2", "pedir 3", "cerrar"])
        #expect(model.lyrics.entryID == nil)
    }

    @Test("El panel de la letra y el de la cola se excluyen; la pantalla completa la mantiene")
    func exclusive() {
        let log = Log()
        let root = RootModel(source: EmptySource(), initialRoute: .home, player: model(log), isDebugPanelVisible: false)
        root.toggleQueue()
        root.toggleLyrics()
        #expect(root.isLyricsVisible && !root.isQueueVisible)
        root.toggleQueue()
        #expect(!root.isLyricsVisible && root.isQueueVisible)
        root.toggleLyricsFullScreen()
        root.toggleLyrics()
        root.toggleLyrics()
        #expect(root.isLyricsFullScreen && root.player?.lyrics.isPresented == true)
        root.toggleLyricsFullScreen()
        #expect(root.player?.lyrics.isPresented == false)
        #expect(log.entries == ["pedir 1", "cerrar", "pedir 1", "cerrar"])
    }

    @Test("La columna lateral se abre con cualquiera de los dos paneles y cerrarla los cierra")
    func sidePanel() {
        let root = RootModel(source: EmptySource(), initialRoute: .home, player: model(Log()), isDebugPanelVisible: false)
        #expect(!root.isPanelVisible)
        root.toggleQueue()
        #expect(root.isPanelVisible)
        root.closePanel()
        #expect(!root.isPanelVisible && !root.isQueueVisible)
        root.toggleLyrics()
        root.toggleLyricsFullScreen()
        #expect(!root.isPanelVisible, "a pantalla completa la letra ya se ve")
        root.closePanel()
        #expect(root.isLyricsVisible, "retirar la columna por la pantalla completa no olvida la letra")
        root.toggleLyricsFullScreen()
        #expect(root.isPanelVisible)
        root.closePanel()
        #expect(!root.isPanelVisible && root.player?.lyrics.isPresented == false)
    }
}

@MainActor
private final class EmptySource: PageSource {
    func cachedState(for route: Route) -> PageState? { nil }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
}
