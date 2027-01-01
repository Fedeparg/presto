import Foundation
import Lyrics
import SwiftUI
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

/// Un reloj que solo avanza cuando se le dice. Quien duerme despierta al llegar su hora, o al cancelarse.
@MainActor
private final class FakeTime {
    private(set) var now = epoch
    private var waiting: [UUID: (until: Date, wake: CheckedContinuation<Void, Never>)] = [:]

    var sleepers: Int { waiting.count }

    func sleep(_ milliseconds: Int) async {
        let id = UUID(), until = now + TimeInterval(milliseconds) / 1000
        await withTaskCancellationHandler {
            await withCheckedContinuation { wake in
                if Task.isCancelled { wake.resume() } else { waiting[id] = (until, wake) }
            }
        } onCancel: {
            Task { @MainActor in self.waiting.removeValue(forKey: id)?.wake.resume() }
        }
    }

    /// Deja que acabe lo que está ya en marcha en el hilo principal. No depende de cuánto tarde.
    func settle() async { for _ in 0..<50 { await Task.yield() } }

    func advance(by seconds: TimeInterval) async {
        now += seconds
        for (id, sleeper) in waiting where sleeper.until <= now { waiting.removeValue(forKey: id)?.wake.resume() }
        await settle()
    }

    /// Hasta esos segundos desde el principio.
    func advance(until seconds: TimeInterval) async { await advance(by: seconds - now.timeIntervalSince(epoch)) }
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
        #expect(follower.interludes == [0: 0..<8000, 3: 15_000..<30_000])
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

    @Test("Tras desplazar a mano vuelve en el siguiente cambio de línea, y solo si lleva dos segundos quieta")
    func manualScroll() {
        var date = epoch
        let follower = LyricsFollower(lyrics: sample(), clock: clock(8), now: { date })
        follower.appeared()
        let number = follower.scrollRequest?.number
        follower.userScrollBegan()
        date += 60
        move(follower, to: 10)
        #expect(!follower.isFollowing && follower.scrollRequest?.number == number, "mientras la mueve, nunca")
        #expect(follower.highlighted == [1], "lo resaltado sigue a la canción aunque el scroll no")

        follower.scrollEnded()
        date += 1.9
        move(follower, to: 13)
        #expect(!follower.isFollowing && follower.scrollRequest?.number == number, "aún no lleva dos segundos")
        date += 5
        move(follower, to: 13.6)
        #expect(!follower.isFollowing && follower.scrollRequest?.number == number, "ya los lleva, pero sigue la misma línea")
        move(follower, to: 30)
        #expect(follower.isFollowing && follower.scrollRequest?.line == 3 && follower.scrollRequest?.isAnimated == true)
    }

    @Test("Volver a desplazar pone la espera a cero")
    func scrollAgain() {
        var date = epoch
        let follower = LyricsFollower(lyrics: sample(), clock: clock(8), now: { date })
        follower.userScrollBegan()
        follower.scrollEnded()
        date += 3
        follower.userScrollBegan()
        move(follower, to: 10)
        #expect(!follower.isFollowing)
        follower.scrollEnded()
        date += 1
        move(follower, to: 13)
        #expect(!follower.isFollowing)
    }

    @Test("Pulsar una línea vuelve a seguir desde ella en el acto")
    func jump() {
        let follower = LyricsFollower(lyrics: sample(), clock: clock(8), now: { epoch })
        follower.userScrollBegan()
        follower.jump(to: 2)
        // Al pararse la lista ya está siguiendo: no hay nada que reanudar.
        let number = follower.scrollRequest?.number
        follower.scrollEnded()
        #expect(follower.isFollowing && follower.scrollRequest?.line == 2)
        #expect(follower.scrollRequest?.number == number, "pararse no pide otro desplazamiento")
        #expect(follower.start(ofLine: 2) == 13)
        follower.stop()
    }

    private func distances(_ follower: LyricsFollower) -> [Int] { follower.states.map(\.look.distance) }

    @Test("Cada línea sabe a cuántas está de la actual; al desplazar a mano, todas nítidas")
    func lineDistances() throws {
        let follower = follower(at: 10)
        try #require(distances(follower) == [1, 0, 1, 2])
        #expect(follower.states.map(\.look.isHighlighted) == [false, true, false, false])
        follower.userScrollBegan()
        #expect(distances(follower) == [0, 0, 0, 0] && follower.states[3].look.isManual)
        // Con la letra nítida, avanzar de línea no la vuelve a difuminar.
        move(follower, to: 13)
        #expect(distances(follower) == [0, 0, 0, 0] && follower.states[2].look.isHighlighted)
        follower.jump(to: 2)
        #expect(distances(follower) == [2, 1, 0, 1] && !follower.states[0].look.isManual)
        // En una pausa instrumental la nítida es la que viene.
        move(follower, to: 20)
        #expect(distances(follower) == [3, 2, 1, 0])
    }

    @Test("En un respiro sigue la que acaba de callarse, aunque otra haya empezado después")
    func overlappingVoices() {
        // Dos voces: la segunda empieza después y acaba antes.
        let follower = follower(at: 13, lyrics: lines((10, 20), (12, 14), (21, 23), (22, 23), (24, 25)))
        #expect(follower.highlighted == [0, 1])
        move(follower, to: 15)
        #expect(follower.highlighted == [0] && follower.scrollRequest?.line == 0)
        move(follower, to: 20.5)
        #expect(follower.highlighted == [0] && follower.sung[0]?.main == .max && follower.scrollRequest?.line == 0)
        move(follower, to: 23.5)
        #expect(follower.highlighted == [2, 3], "si acabaron a la vez, las dos")
        move(follower, to: 40)
        #expect(follower.highlighted == [4])
    }

    @Test("Al acabar la canción sigue la última en callarse")
    func overlappingEnd() {
        let follower = follower(at: 30, lyrics: lines((10, 20), (12, 14)))
        #expect(follower.highlighted == [0] && follower.scrollRequest?.line == 0)
    }

    /// Letra por líneas, con sus inicios y sus finales en segundos.
    private func lines(_ times: (Int, Int)...) -> Lyrics {
        let lines = times.map { "<p begin=\"\($0.0).000\" end=\"\($0.1).000\">x</p>" }.joined()
        return try! LyricsParser.parse(ttml: Data("<tt xmlns=\"http://www.w3.org/ns/ttml\"><body><div>\(lines)</div></body></tt>".utf8))
    }

    @Test("Al acabar una pausa instrumental también se vuelve a seguir")
    func resumesAfterAnInterlude() {
        var date = epoch
        let follower = LyricsFollower(lyrics: sample(), clock: clock(20), now: { date })
        #expect(follower.interlude == 3)
        follower.userScrollBegan()
        follower.scrollEnded()
        date += 1
        move(follower, to: 21)
        #expect(!follower.isFollowing, "siguen los puntos: no ha cambiado nada")
        date += 5
        let number = follower.scrollRequest?.number
        move(follower, to: 30)
        #expect(follower.isFollowing && follower.scrollRequest?.line == 3 && follower.scrollRequest?.number != number)
        // Si ya se estaba siguiendo, la línea está en su sitio y no se mueve nada.
        let other = self.follower(at: 20)
        let still = other.scrollRequest?.number
        move(other, to: 30)
        #expect(other.highlighted == [3] && other.scrollRequest?.number == still)
    }

    @Test("Si la línea que suena cambia de sitio, el scroll la sigue sin animación y sin esperar a la siguiente")
    func realigns() {
        let follower = follower(at: 10)
        func rows(_ height: CGFloat) -> [CGRect] { (0..<4).map { CGRect(x: 0, y: CGFloat($0) * height, width: 100, height: height - 10) } }
        follower.viewport = (100, 0.2)
        follower.place(rows(50))
        follower.appeared()
        let number = follower.scrollRequest!.number
        // Colocar otra vez lo mismo no pide nada.
        follower.place(rows(50))
        #expect(!follower.isMisplaced)
        follower.realign()
        #expect(follower.scrollRequest?.number == number)
        // La ventana se estrecha y las líneas crecen.
        follower.place(rows(80))
        #expect(follower.isMisplaced)
        follower.realign()
        #expect(follower.scrollRequest?.number == number + 1 && follower.scrollRequest?.line == 1 && follower.scrollRequest?.isAnimated == false)
        #expect(!follower.isMisplaced)
        // También si lo que cambia es el alto.
        follower.viewport = (60, 0.2)
        #expect(follower.scrollRequest?.number == number + 2)
        // A quien está leyendo no se le mueve la letra.
        follower.userScrollBegan()
        follower.place(rows(50))
        #expect(!follower.isMisplaced)
    }

    @Test("Las líneas lejanas llevan el desenfoque máximo, y al avanzar solo cambian las que están cerca")
    func farLines() {
        let lines = (0..<60).map { "<p begin=\"\($0 + 1).000\" end=\"\($0 + 2).000\">x</p>" }.joined()
        let lyrics = try! LyricsParser.parse(ttml: Data("<tt xmlns=\"http://www.w3.org/ns/ttml\"><body><div>\(lines)</div></body></tt>".utf8))
        let follower = LyricsFollower(lyrics: lyrics, clock: clock(21.5, duration: 90), now: { epoch })
        #expect(follower.highlighted == [20])
        #expect(distances(follower) == (0..<60).map { min(abs($0 - 20), LyricsTuning.farthest) })
        let effects = LyricsEffects(reduceMotion: false, reduceTransparency: false, contrast: .standard, colorScheme: .dark)
        #expect(effects.blur(distance: LyricsTuning.farthest, style: .fullScreen) == LyricsTuning.blurLimit * LyricsStyle.fullScreen.fontSize, "de la última en adelante ya no crece")
        let before = follower.states.map(\.look)
        move(follower, to: 22.5)
        let changed = follower.states.indices.filter { follower.states[$0].look != before[$0] }
        #expect(changed.first == 21 - LyricsTuning.farthest && changed.last == 20 + LyricsTuning.farthest, "\(changed)")
    }

    @Test("En cascada solo al pasar a la línea siguiente")
    func cascade() {
        let follower = follower(at: 8)
        move(follower, to: 10)
        #expect(follower.scrollRequest?.isCascading == true)
        move(follower, to: 8)
        #expect(follower.scrollRequest?.line == 0 && follower.scrollRequest?.isCascading == false, "un salto mueve la letra entera")
        follower.userScrollBegan()
        move(follower, to: 10)
        #expect(follower.scrollRequest?.line == 0, "mientras el usuario desplaza, nada")
        follower.jump(to: 1)
        #expect(follower.scrollRequest?.line == 1 && follower.scrollRequest?.isCascading == false)
    }

    @Test("Solo se mueven las filas que se ven en el camino, y las de debajo, una detrás de otra")
    func glides() throws {
        var date = epoch
        let follower = LyricsFollower(lyrics: sample(), clock: clock(8), now: { date })
        follower.viewport = (100, 0.2)
        // Cuatro líneas y los autores, a 50 puntos una de otra.
        follower.place((0..<5).map { CGRect(x: 0, y: CGFloat($0) * 50, width: 100, height: 40) })
        func travels() -> [CGFloat] { follower.glides.map(\.travel.distance) }
        // La fila 1 queda a 50 + (40 − 100) × 0,2 = 38: se ve hasta 138.
        follower.glide(to: follower.offset(of: 1)!, line: 1, isCascading: true)
        follower.contentOffset = 38
        try #require(travels() == [38, 38, 38, 0, 0] && follower.glides.map(\.travel.rank) == [0, 0, 1, 0, 0])
        // Enseguida, a la siguiente: la primera sigue a la vista, porque la lista aún viene de camino.
        follower.glide(to: 88, line: 2, isCascading: true)
        follower.contentOffset = 88
        #expect(travels() == [88, 88, 88, 50, 0])
        // Más tarde y sin cascada. La primera acaba en 40 y ya no se ve.
        date += 5
        follower.glide(to: 138, line: 3, isCascading: false)
        follower.contentOffset = 138
        #expect(travels() == [88, 138, 138, 100, 50] && follower.glides.allSatisfy { $0.travel.rank == 0 || $0 === follower.glides[0] })
        // Un salto largo mueve también las que quedan en medio.
        date += 5
        follower.glide(to: 0, line: 0, isCascading: false)
        #expect(travels() == [-50, 0, 0, -38, -88])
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
    func wakeups() async throws {
        let time = FakeTime()
        let follower = LyricsFollower(lyrics: sample(), now: { time.now }, sleep: { await time.sleep($0) })
        // En marcha desde justo antes de la segunda sílaba de la primera línea.
        follower.update(clock: clock(8.85, running: true), isVisible: true)
        #expect(follower.sung[0]?.main == 0 && follower.refreshCount == 1)
        await time.settle()
        // Un despertar por cambio, justo pasado su momento, y nada entre medias. En 10,5 acaba una sílaba.
        for (count, position) in [(2, 9.0), (3, 10.0), (4, 10.5), (5, 11.0), (6, 12.0)] {
            #expect(time.sleepers == 1)
            await time.advance(until: position - 8.85 - 0.01)
            #expect(follower.refreshCount == count - 1, "aún no toca: \(position)")
            await time.advance(until: position - 8.85 + 0.01)
            #expect(follower.refreshCount == count, "\(position)")
        }
        #expect(follower.highlighted == [1] && follower.sung[1]?.main == .max)
        // En pausa, con la ventana tapada o ya sin vista, el sueño que hubiera se corta y no hay otro.
        for (running, visible, stops) in [(false, true, false), (true, false, false), (true, true, true)] {
            follower.update(clock: PlaybackClock(position: 8.85, date: time.now, duration: 40, isRunning: true), isVisible: true)
            await time.settle()
            #expect(time.sleepers == 1)
            if stops { follower.stop() } else {
                follower.update(clock: PlaybackClock(position: 8.85, date: time.now, duration: 40, isRunning: running), isVisible: visible)
            }
            let count = follower.refreshCount
            await time.settle()
            #expect(time.sleepers == 0)
            await time.advance(by: 60)
            #expect(follower.refreshCount == count)
        }
    }

    @Test("Lo que se lee de derecha a izquierda va a la derecha, y su segunda voz a la izquierda")
    func sides() throws {
        func line(_ text: String, agent: String = "v1") throws -> Lyrics.Line {
            let ttml = "<tt xmlns=\"http://www.w3.org/ns/ttml\" xmlns:ttm=\"http://www.w3.org/ns/ttml#metadata\"><head><metadata><ttm:agent type=\"person\" xml:id=\"v1\"/><ttm:agent type=\"person\" xml:id=\"v2\"/></metadata></head><body><div><p ttm:agent=\"\(agent)\">\(text)</p></div></body></tt>"
            return try #require(LyricsParser.parse(ttml: Data(ttml.utf8)).lines.first)
        }
        for text in ["una línea", "一二三", "12 (uno)", "Hey מילה"] {
            #expect(try !line(text).isTrailing && line(text, agent: "v2").isTrailing, "\(text)")
        }
        for text in ["מילה ועוד", "كلمة أخرى", "«מילה» uno", "12 كلمة"] {
            #expect(try line(text).isTrailing && !line(text, agent: "v2").isTrailing, "\(text)")
        }
    }

    /// Aquí solo importa que ocurra, no cuándo: con el Mac ocupado puede llegar tarde.
    @Test("Con el reloj de verdad también se despierta")
    func wakesUpForReal() async {
        let follower = LyricsFollower(lyrics: sample())
        follower.update(clock: PlaybackClock(position: 8.95, date: .now, duration: 40, isRunning: true), isVisible: true)
        let count = follower.refreshCount, start = ContinuousClock.now
        while follower.refreshCount == count, start.duration(to: .now) < .seconds(30) { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(follower.refreshCount > count)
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
        #expect(try LyricsParser.parse(ttml: Data(ttml.utf8)).lines.first?.spokenText == "cantar, (sol)")
        #expect(sample().lines.first?.spokenText == "uno dos")
    }

    @Test("Pasado el final de la canción no se sigue despertando")
    func pastTheEnd() {
        let lyrics = sample()
        #expect(LyricsFollower.delay(until: lyrics.moment(at: 8000), duration: 40) == 501)
        #expect(LyricsFollower.delay(until: lyrics.moment(at: 9000), duration: 9) == nil)
        #expect(LyricsFollower.delay(until: lyrics.moment(at: 39_000), duration: 40) == nil)
    }

    @Test("El texto de una línea se parte por la última sílaba cantada")
    func attributed() throws {
        let part = try #require(sample().lines.first).main
        #expect(LyricsColumnText.sung(part, -1) == "")
        #expect(LyricsColumnText.sung(part, 0) == "uno")
        #expect(LyricsColumnText.sung(part, 1) == "uno dos")
        #expect(LyricsColumnText.sung(part, .max) == "uno dos")
    }

    @Test("Con «Reducir movimiento», palabra a palabra; donde no se separan, sílaba a sílaba")
    func attributedWithoutSpaces() throws {
        func part(_ syllables: String...) throws -> Lyrics.Part {
            let spans = syllables.enumerated().map { "<span begin=\"\($0 + 1).000\" end=\"\($0 + 2).000\">\($1)</span>" }.joined()
            let ttml = "<tt xmlns=\"http://www.w3.org/ns/ttml\" xmlns:itunes=\"http://music.apple.com/lyric-ttml-internal\" itunes:timing=\"Word\"><body><div><p begin=\"1.000\" end=\"9.000\">\(spans)</p></div></body></tt>"
            return try #require(LyricsParser.parse(ttml: Data(ttml.utf8)).lines.first).main
        }
        let spanish = try part("can", "tar", "ía"), korean = try part("하", "나"), mixed = try part("Hel", "lo", "一", "二")
        #expect(LyricsColumnText.sung(spanish, 0) == "cantaría")
        #expect(LyricsColumnText.sung(korean, 0) == "하나", "el coreano separa las palabras")
        for syllables in [["一", "二", "三"], ["ひ", "らー", "が"], ["カ", "タ", "ナ"], ["หนึ่ง", "สอง", "สาม"]] {
            let part = try part(syllables[0], syllables[1], syllables[2])
            #expect(part.syllables.dropLast().allSatisfy { $0.isJoinedToNext })
            #expect(LyricsColumnText.sung(part, 0) == syllables[0] && LyricsColumnText.sung(part, 1) == syllables[0] + syllables[1])
        }
        #expect(LyricsColumnText.sung(mixed, 0) == "Hello一")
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
@Suite("Efectos de la letra")
struct LyricsEffectsTests {
    private func effects(reduceMotion: Bool = false, reduceTransparency: Bool = false, contrast: ColorSchemeContrast = .standard, scheme: ColorScheme = .dark) -> LyricsEffects {
        LyricsEffects(reduceMotion: reduceMotion, reduceTransparency: reduceTransparency, contrast: contrast, colorScheme: scheme)
    }

    @Test("El desenfoque crece con la distancia hasta un tope y con el tamaño de la letra")
    func blur() {
        let style = LyricsStyle(fontSize: 20, spacing: 0, margin: 0, anchor: 0)
        let radii = (0...20).map { effects().blur(distance: $0, style: style) }
        #expect(radii[0] == 0 && radii[1] == LyricsTuning.blurPerLine * 20)
        #expect(zip(radii, radii.dropFirst()).allSatisfy { $0 <= $1 } && radii[20] == LyricsTuning.blurLimit * 20)
        #expect(effects().blur(distance: 3, style: style.scaled(by: 2)) == 2 * radii[3])
        // En el minirreproductor, más suave, pero sigue estando. En el panel no hay, como en Música.
        let mini = effects().blur(distance: 20, style: .mini)
        #expect(mini > 0.5 && mini < 1.2, "\(mini)")
        #expect(effects().blur(distance: 20, style: .panel) == 0)
        #expect(effects().blur(distance: 20, style: .fullScreen) > 4)
    }

    /// Medido en Música, a la altura de cada renglón (de 0 a 1): lo que queda de lo que se ve arriba.
    @Test("La letra se apaga desde la mitad hacia abajo como en Música, y sin desvanecido se ve entera")
    func fade() {
        func seen(_ height: Double, _ stops: [Gradient.Stop]) -> Double {
            let next = stops.firstIndex { $0.location >= height } ?? stops.count - 1, before = max(0, next - 1)
            func alpha(_ index: Int) -> Double { Double(stops[index].color.resolve(in: EnvironmentValues()).opacity) }
            let span = stops[next].location - stops[before].location
            return span == 0 ? alpha(next) : alpha(before) + (alpha(next) - alpha(before)) * (height - stops[before].location) / span
        }
        let fade = LyricsTuning.fade(from: 1)
        for (height, music) in [(0.17, 1), (0.46, 1), (0.53, 0.94), (0.56, 0.9), (0.63, 0.76), (0.66, 0.71), (0.72, 0.6), (0.75, 0.55), (0.82, 0.39), (0.85, 0.34), (0.91, 0.23), (0.97, 0.11)] {
            #expect(abs(seen(height, fade) - music) < 0.06, "\(height): \(seen(height, fade))")
        }
        #expect(LyricsTuning.fade(from: nil).allSatisfy { $0.color.resolve(in: EnvironmentValues()).opacity == 1 })
        #expect(LyricsStyle.panel.isPanel && !LyricsStyle.mini.isPanel && !LyricsStyle.fullScreen.isPanel)
    }

    @Test("En el panel se ve lo mismo que en Música en los dos modos, y con más contraste deja de atenuarse tanto")
    func panel() {
        for scheme in [ColorScheme.light, .dark] {
            func panel(reduceTransparency: Bool = false, contrast: ColorSchemeContrast = .standard) -> LyricsEffects {
                LyricsEffects(reduceMotion: false, reduceTransparency: reduceTransparency, contrast: contrast, colorScheme: scheme, isPanel: true)
            }
            #expect(abs(panel().dimmed * LyricsTuning.brightest(scheme) - 0.435) < 1e-9)
            #expect(abs(panel().unlit * LyricsTuning.brightest(scheme) - 0.09) < 1e-9)
            #expect(panel(contrast: .increased).dimmed == 0.65 && panel(contrast: .increased).unlit == 0.65)
            #expect(panel(reduceTransparency: true).dimmed == 0.5 && panel(reduceTransparency: true).unlit == 0.5)
        }
    }

    @Test("Sin desenfoque, al avanzar solo cambian la línea que acaba y la que empieza")
    func stillLines() {
        let lines = (0..<30).map { "<p begin=\"\($0 + 1).000\" end=\"\($0 + 2).000\">x</p>" }.joined()
        let lyrics = try! LyricsParser.parse(ttml: Data("<tt xmlns=\"http://www.w3.org/ns/ttml\"><body><div>\(lines)</div></body></tt>".utf8))
        let date = Date(timeIntervalSinceReferenceDate: 0)
        func clock(_ position: TimeInterval) -> PlaybackClock { PlaybackClock(position: position, date: date, duration: 90, isRunning: false) }
        let follower = LyricsFollower(lyrics: lyrics, clock: clock(11.5), now: { date }, farthest: 0)
        let before = follower.states.map(\.look)
        follower.update(clock: clock(12.5), isVisible: true)
        #expect(follower.states.indices.filter { follower.states[$0].look != before[$0] } == [10, 11])
    }

    @Test("Cada ajuste de accesibilidad quita lo suyo")
    func accessibility() {
        #expect(effects().isAnimated && effects().isBlurred && effects().isGlowing && effects().scroll != nil)
        let still = effects(reduceMotion: true)
        #expect(still.scroll == nil && still.isBlurred)
        for plain in [effects(reduceTransparency: true), effects(contrast: .increased)] {
            #expect(!plain.isBlurred && !plain.isFaded && !plain.isGlowing && plain.blur(distance: 5, style: .fullScreen) == 0 && plain.isAnimated)
        }
        #expect(!effects(scheme: .light).isGlowing && effects(scheme: .light).isBlurred)
        for scheme in [ColorScheme.light, .dark] {
            #expect(effects(contrast: .increased, scheme: scheme).dimmed > effects(reduceTransparency: true, scheme: scheme).dimmed)
            #expect(effects(reduceTransparency: true, scheme: scheme).dimmed > effects(scheme: scheme).dimmed)
        }
    }

    @Test("Una letra sin tiempos se recorre con las teclas de cualquier texto")
    func keys() {
        func target(_ key: KeyEquivalent, from offset: CGFloat = 100) -> CGFloat? {
            LyricsKeys.target(key, from: offset, height: 500)
        }
        #expect(target(.downArrow) == 160 && target(.upArrow) == 40 && target(.upArrow, from: 20) == 0)
        #expect(target(.pageDown) == 540 && target(.pageUp, from: 600) == 160)
        #expect(!LyricsKeys.all.contains(.space) && target(.space) == nil, "el espacio pausa, como en toda la app")
        #expect(target(.home) == 0 && target(.end) == .infinity && target(.return) == nil)
    }

    @Test("Las líneas salen una detrás de otra, hasta un tope")
    func cascade() {
        func wait(_ rank: Int) -> Double { RowMotionView.spring(rank: rank).beginTime }
        #expect(wait(0) == 0 && wait(2) == 2 * LyricsTuning.cascadeStep)
        #expect(wait(50) == wait(LyricsTuning.cascadeLimit))
        // Como el de SwiftUI con `bounce: 0`: no rebota.
        let spring = RowMotionView.spring(rank: 0)
        #expect(abs(spring.damping * spring.damping - 4 * spring.stiffness * spring.mass) < 0.001 && spring.isAdditive)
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
        #expect(root.isPanelVisible, "sigue debajo: cerrarla recolocaría la página")
        root.closePanel()
        #expect(root.isLyricsVisible, "a pantalla completa no se olvida la letra")
        root.toggleLyricsFullScreen()
        #expect(root.isPanelVisible)
        root.closePanel()
        #expect(!root.isPanelVisible && root.player?.lyrics.isPresented == false)
    }
}
