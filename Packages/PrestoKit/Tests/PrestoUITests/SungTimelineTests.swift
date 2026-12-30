import Foundation
import Lyrics
import Testing

@testable import PrestoUI

/// Una línea inventada. Cada trozo lleva su texto y sus milisegundos; sin espacio detrás, el
/// siguiente es de la misma palabra.
func lyricPart(_ pieces: [(String, Range<Int>)]) -> Lyrics.Part { timedLyrics(pieces).lines[0].main }

func timedLyrics(_ pieces: [(String, Range<Int>)]) -> Lyrics {
    func time(_ ms: Int) -> String { String(format: "%d.%03d", ms / 1000, ms % 1000) }
    let spans = pieces.map { "<span begin=\"\(time($1.lowerBound))\" end=\"\(time($1.upperBound))\">\($0.trimmingCharacters(in: .whitespaces))</span>\($0.hasSuffix(" ") ? " " : "")" }.joined()
    let ttml = """
    <tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal" itunes:timing="Word">\
    <body><div><p begin="\(time(pieces[0].1.lowerBound))" end="\(time(pieces.last!.1.upperBound))">\(spans)</p></div></body></tt>
    """
    return try! LyricsParser.parse(ttml: Data(ttml.utf8))
}

private let epoch = Date(timeIntervalSinceReferenceDate: 0)

@Suite("Tiempos del relleno")
struct SungTimelineTests {
    /// «cantar sol»: dos sílabas pegadas, un silencio de 100 ms y otra palabra.
    private let timeline = SungTimeline(lyricPart([("can", 1000..<1200), ("tar ", 1200..<2200), ("sol ", 2300..<2700)]))

    @Test("Cada sílaba avanza con su propia duración")
    func progress() {
        #expect(timeline.progress(of: 0, at: 900) == 0)
        #expect(timeline.progress(of: 0, at: 1100) == 0.5)
        #expect(timeline.progress(of: 0, at: 1200) == 1)
        #expect(timeline.progress(of: 1, at: 1700) == 0.5)
        #expect(timeline.progress(of: 2, at: 2250) == 0)
        #expect(timeline.end == 2700)
    }

    @Test("Las sílabas pegadas son la misma palabra; los espacios no son de ninguna")
    func words() {
        #expect(timeline.syllables.map(\.word) == [0, 0, 1])
        #expect(timeline.syllables.map(\.textStart) == [0, 3, 7])
        #expect(timeline.wordCount == 2)
        #expect((0..<10).map { timeline.syllable(at: $0) } == [0, 0, 0, 1, 1, 1, nil, 2, 2, 2])
    }

    @Test("Las posiciones van en UTF-16, como las de los glifos")
    func utf16() {
        let timeline = SungTimeline(lyricPart([("ñu🎸 ", 0..<100), ("día ", 100..<200)]))
        #expect(timeline.syllables.map(\.textStart) == [0, 5])
        #expect(timeline.syllable(at: 3) == 0 && timeline.syllable(at: 4) == nil && timeline.syllable(at: 5) == 1)
    }

    @Test("Entre dos sílabas la posición no cambia, y dentro va a saltos de un sesentavo")
    func steps() {
        #expect(timeline.visible(500) == 0)
        #expect(timeline.visible(1200) == 1200)
        #expect(timeline.visible(2200) == 2200 && timeline.visible(2299) == 2200)
        #expect(timeline.visible(5000) == 2700)
        #expect(timeline.visible(1216) == 1200 && timeline.visible(1217) > 1216)
        // Nunca adelanta a la canción ni retrocede.
        var last = 0.0
        for position in stride(from: 900.0, through: 2800, by: 3) {
            let visible = timeline.visible(position)
            #expect(visible <= position && visible >= last)
            last = visible
        }
    }

    @Test("Una sílaba sin duración se enciende de golpe, y una línea sin sílabas no tiene nada que rellenar")
    func degenerate() {
        let instant = SungTimeline(lyricPart([("ya ", 1000..<1000), ("sí ", 1000..<1500)]))
        #expect(instant.progress(of: 0, at: 999) == 0 && instant.progress(of: 0, at: 1000) == 1)
        let lineTimed = try! LyricsParser.parse(ttml: Data("""
        <tt xmlns="http://www.w3.org/ns/ttml"><body><div><p begin="1.000" end="2.000">una línea</p></div></body></tt>
        """.utf8))
        let empty = SungTimeline(lineTimed.lines[0].main)
        #expect(empty.syllables.isEmpty && empty.end == 0 && empty.syllable(at: 0) == nil && empty.visible(1500) == 0)
    }
}

@Suite("Trayecto del corte")
struct SungRunTests {
    private func clock(_ position: TimeInterval, at date: Date = epoch, running: Bool = true, duration: TimeInterval? = 200) -> PlaybackClock {
        PlaybackClock(position: position, date: date, duration: duration, isRunning: running)
    }

    private func run(_ position: TimeInterval) -> SungRun { .next(after: nil, clock: clock(position), end: 15_000, now: epoch) }

    @Test("Va de donde está la canción al final de la línea, a su ritmo")
    func plays() {
        let run = run(10)
        #expect(run == SungRun(from: 10_000, to: 15_000, start: epoch, duration: 5))
        #expect(run.position(at: epoch + 2) == 12_000 && run.remaining(at: epoch + 2) == 3)
        #expect(run.position(at: epoch + 9) == 15_000 && run.remaining(at: epoch + 9) == 0)
    }

    @Test("Al pausar se queda donde está y al reanudar sigue desde ahí")
    func pauses() {
        let paused = SungRun.next(after: run(10), clock: clock(12, at: epoch + 2, running: false), end: 15_000, now: epoch + 2)
        #expect(paused.from == 12_000 && paused.duration == 0)
        #expect(paused.position(at: epoch + 60) == 12_000)
        // Otro aviso en pausa no lo toca.
        #expect(SungRun.next(after: paused, clock: clock(12, at: epoch + 30, running: false), end: 15_000, now: epoch + 30) == paused)
        let resumed = SungRun.next(after: paused, clock: clock(12, at: epoch + 60), end: 15_000, now: epoch + 60)
        #expect(resumed == SungRun(from: 12_000, to: 15_000, start: epoch + 60, duration: 3))
    }

    @Test("Un salto se recoloca de golpe, adelante o atrás, sonando o en pausa")
    func jumps() {
        for target in [10.5, 14.0] {
            let jumped = SungRun.next(after: run(10), clock: clock(target, at: epoch + 2), end: 15_000, now: epoch + 2)
            #expect(jumped.from == target * 1000 && jumped.duration == 15 - target)
            let paused = SungRun.next(after: run(10), clock: clock(target, at: epoch + 2, running: false), end: 15_000, now: epoch + 2)
            #expect(paused.from == target * 1000 && paused.duration == 0)
        }
    }

    @Test("Un desfase pequeño se corrige sin que el corte salte: llega a la vez que la canción")
    func drift() {
        for error in [-0.2, -0.05, 0.05, 0.2] {
            let fixed = SungRun.next(after: run(10), clock: clock(12 + error, at: epoch + 2), end: 15_000, now: epoch + 2)
            #expect(fixed.from == 12_000, "sigue desde donde se veía")
            #expect(abs(fixed.duration - (3 - error)) < 1e-9 && fixed.to == 15_000)
        }
        // Menos de un fotograma no merece nada: es el mismo trayecto.
        #expect(SungRun.next(after: run(10), clock: clock(12.005, at: epoch + 2), end: 15_000, now: epoch + 2) == run(10))
    }

    @Test("Después del final no hay animación, y tampoco pasa del final de la canción")
    func ends() {
        #expect(run(16).duration == 0)
        let late = SungRun.next(after: run(10), clock: clock(15.1, at: epoch + 4.9), end: 15_000, now: epoch + 4.9)
        #expect(late.duration == 0 && late.from >= 15_000, "no deja la última letra a medias")
        #expect(SungRun.next(after: nil, clock: clock(10, duration: 12), end: 15_000, now: epoch).to == 12_000)
    }
}

@Suite("Corte sobre los glifos")
struct SungLayoutTests {
    /// Glifos de 10 puntos, uno por carácter, en renglones de `perLine` caracteres.
    private func glyphs(_ count: Int, perLine: Int = .max, rightToLeft: Bool = false) -> [SungLayout.Glyph] {
        let row = min(perLine, count)
        let glyphs = (0..<count).map { index in
            let column = rightToLeft ? row - 1 - index % row : index % row
            return SungLayout.Glyph(character: index, line: index / row, run: 0, minX: CGFloat(column) * 10, maxX: CGFloat(column) * 10 + 10, isRightToLeft: rightToLeft)
        }
        // `Text.Layout` los da siempre de izquierda a derecha.
        return glyphs.sorted { ($0.line, $0.minX) < ($1.line, $1.minX) }
    }

    /// Lo encendido que está el centro de cada carácter, de 0 a 1.
    private func lit(_ layout: SungLayout, _ glyphs: [SungLayout.Glyph], at position: Double) -> [Int: CGFloat] {
        let fronts = layout.fronts(at: position)
        var result: [Int: CGFloat] = [:]
        for glyph in glyphs {
            let center = (glyph.minX + glyph.maxX) / 2
            guard let span = layout.spans.first(where: { $0.line == glyph.line && $0.minX <= center && center <= $0.maxX }) else { continue }
            let distance = span.lower + (span.isRightToLeft ? span.maxX - center : center - span.minX)
            result[glyph.character] = layout.lit(at: distance, front: fronts[span.word])
        }
        return result
    }

    @Test("El corte cae dentro de la palabra, y cada sílaba lleva su ritmo")
    func insideTheWord() {
        // «cantar»: la primera sílaba en 200 ms, la segunda en un segundo.
        let layout = SungLayout(glyphs: glyphs(6), timeline: SungTimeline(lyricPart([("can", 1000..<1200), ("tar ", 1200..<2200)])), softness: 0.001)
        #expect(abs(layout.fronts(at: 1100)[0] - 15) < 0.01)
        #expect(abs(layout.fronts(at: 1200)[0] - 30) < 0.01)
        #expect(abs(layout.fronts(at: 1700)[0] - 45) < 0.01)
        let letters = lit(layout, glyphs(6), at: 1690)
        #expect((0..<6).map { letters[$0]! } == [1, 1, 1, 1, 0, 0])
    }

    @Test("Con el borde suave empieza apagada, acaba encendida y nunca retrocede")
    func softEdge() {
        let layout = SungLayout(glyphs: glyphs(10), timeline: SungTimeline(lyricPart([("can", 1000..<1200), ("tar ", 1200..<2200), ("sol ", 2300..<2700)])), softness: 11)
        #expect(lit(layout, glyphs(10), at: 1000).values.allSatisfy { $0 == 0 })
        #expect(lit(layout, glyphs(10), at: 2700).values.allSatisfy { $0 == 1 })
        #expect(layout.spans.map { layout.fill(of: $0, front: layout.fronts(at: 2250)[$0.word]) } == [.sung, .pending])
        #expect(layout.spans.map { layout.fill(of: $0, front: layout.fronts(at: 1150)[$0.word]) } == [.partial, .pending])
        var last: [CGFloat] = [0, 0]
        for position in stride(from: 900.0, through: 2800, by: 5) {
            let fronts = layout.fronts(at: position)
            #expect(zip(last, fronts).allSatisfy { $0 <= $1 })
            // Un paso de 5 ms no puede dar un salto: ni entre sílabas.
            #expect(zip(last, fronts).allSatisfy { $1 - $0 < 1.5 })
            last = fronts
        }
    }

    @Test("De derecha a izquierda se enciende antes lo de la derecha")
    func rightToLeft() {
        let line = glyphs(8, rightToLeft: true)
        let layout = SungLayout(glyphs: line, timeline: SungTimeline(lyricPart([("מילה ", 0..<400), ("אחת ", 400..<700)])), softness: 0.001)
        let letters = lit(layout, line, at: 210)
        #expect((0..<4).map { letters[$0]! } == [1, 1, 0, 0])
        #expect(layout.spans.map(\.minX) == [40, 0] && layout.spans.map(\.maxX) == [80, 30])
        #expect(layout.spans[0].x(at: 0) == 80 && layout.spans[0].x(at: 10) == 70)
    }

    @Test("Una palabra partida en dos renglones sigue en el de abajo donde lo dejó arriba")
    func wraps() {
        let line = glyphs(8, perLine: 5)
        let layout = SungLayout(glyphs: line, timeline: SungTimeline(lyricPart([("cantaras ", 0..<800)])), softness: 0.001)
        #expect(layout.spans.map(\.line) == [0, 1])
        #expect(layout.spans.map(\.lower) == [0, 50] && layout.spans.map(\.upper) == [50, 80])
        let middle = layout.fronts(at: 410)[0], later = layout.fronts(at: 610)[0]
        #expect(layout.spans.map { layout.fill(of: $0, front: middle) } == [.partial, .pending])
        #expect(layout.spans.map { layout.fill(of: $0, front: later) } == [.sung, .partial])
        #expect(abs(layout.spans[1].x(at: later) - 11) < 0.01)
    }

    @Test("Sin espacios, la línea entera es una palabra y el corte la recorre sin escalones")
    func noSpaces() {
        let text = "一二三四".enumerated().map { (String($1), $0 * 200..<$0 * 200 + 200) }
        let layout = SungLayout(glyphs: glyphs(4), timeline: SungTimeline(lyricPart(text)), softness: 4)
        #expect(layout.wordWidths == [40] && layout.spans.count == 1)
        #expect(abs(layout.fronts(at: 500)[0] - 27.5) < 0.001)
    }
}
