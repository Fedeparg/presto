import Foundation
import Lyrics
import Testing

@testable import PrestoUI

/// Una línea inventada. Cada trozo lleva su texto y sus milisegundos; sin espacio detrás, el
/// siguiente es de la misma palabra.
func lyricPart(_ pieces: [(String, Range<Int>)]) throws -> Lyrics.Part { try #require(try timedLyrics(pieces).lines.first).main }

func timedLyrics(_ pieces: [(String, Range<Int>)]) throws -> Lyrics {
    func time(_ ms: Int) -> String { String(format: "%d.%03d", ms / 1000, ms % 1000) }
    let spans = pieces.map { "<span begin=\"\(time($1.lowerBound))\" end=\"\(time($1.upperBound))\">\($0.trimmingCharacters(in: .whitespaces))</span>\($0.hasSuffix(" ") ? " " : "")" }.joined()
    let ttml = """
    <tt xmlns="http://www.w3.org/ns/ttml" xmlns:itunes="http://music.apple.com/lyric-ttml-internal" itunes:timing="Word">\
    <body><div><p begin="\(time(pieces[0].1.lowerBound))" end="\(time(pieces.last!.1.upperBound))">\(spans)</p></div></body></tt>
    """
    return try LyricsParser.parse(ttml: Data(ttml.utf8))
}

private let epoch = Date(timeIntervalSinceReferenceDate: 0)

@Suite("Tiempos del relleno")
struct SungTimelineTests {
    /// «cantar sol»: dos sílabas pegadas, un silencio de 100 ms y otra palabra.
    private let timeline: SungTimeline

    init() throws { timeline = SungTimeline(try lyricPart([("can", 1000..<1200), ("tar ", 1200..<2200), ("sol ", 2300..<2700)])) }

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
    func utf16() throws {
        let timeline = SungTimeline(try lyricPart([("ñu🎸 ", 0..<100), ("día ", 100..<200)]))
        #expect(timeline.syllables.map(\.textStart) == [0, 5])
        #expect(timeline.syllable(at: 3) == 0 && timeline.syllable(at: 4) == nil && timeline.syllable(at: 5) == 1)
    }

    @Test("Una sílaba sin duración se enciende de golpe, y una línea sin sílabas no tiene nada que rellenar")
    func degenerate() throws {
        let instant = SungTimeline(try lyricPart([("ya ", 1000..<1000), ("sí ", 1000..<1500)]))
        #expect(instant.progress(of: 0, at: 999) == 0 && instant.progress(of: 0, at: 1000) == 1)
        let lineTimed = try LyricsParser.parse(ttml: Data("""
        <tt xmlns="http://www.w3.org/ns/ttml"><body><div><p begin="1.000" end="2.000">una línea</p></div></body></tt>
        """.utf8))
        let empty = SungTimeline(try #require(lineTimed.lines.first).main)
        #expect(empty.syllables.isEmpty && empty.end == 0 && empty.syllable(at: 0) == nil)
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
    func insideTheWord() throws {
        // «cantar»: la primera sílaba en 200 ms, la segunda en un segundo.
        let layout = SungLayout(glyphs: glyphs(6), timeline: SungTimeline(try lyricPart([("can", 1000..<1200), ("tar ", 1200..<2200)])), softness: 0.001)
        try #require(layout.fronts(at: 1100).count == 1)
        #expect(abs(layout.fronts(at: 1100)[0] - 15) < 0.01)
        #expect(abs(layout.fronts(at: 1200)[0] - 30) < 0.01)
        #expect(abs(layout.fronts(at: 1700)[0] - 45) < 0.01)
        let letters = lit(layout, glyphs(6), at: 1690)
        #expect((0..<6).map { letters[$0]! } == [1, 1, 1, 1, 0, 0])
    }

    @Test("Con el borde suave empieza apagada, acaba encendida y nunca retrocede")
    func softEdge() throws {
        let layout = SungLayout(glyphs: glyphs(10), timeline: SungTimeline(try lyricPart([("can", 1000..<1200), ("tar ", 1200..<2200), ("sol ", 2300..<2700)])), softness: 11)
        #expect(lit(layout, glyphs(10), at: 1000).values.allSatisfy { $0 == 0 })
        #expect(lit(layout, glyphs(10), at: 2700).values.allSatisfy { $0 == 1 })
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
    func rightToLeft() throws {
        let line = glyphs(8, rightToLeft: true)
        let layout = SungLayout(glyphs: line, timeline: SungTimeline(try lyricPart([("מילה ", 0..<400), ("אחת ", 400..<700)])), softness: 0.001)
        let letters = lit(layout, line, at: 210)
        #expect((0..<4).map { letters[$0]! } == [1, 1, 0, 0])
        try #require(layout.spans.map(\.minX) == [40, 0] && layout.spans.map(\.maxX) == [80, 30])
        #expect(layout.spans[0].x(at: 0) == 80 && layout.spans[0].x(at: 10) == 70)
    }

    @Test("Una palabra partida en dos renglones sigue en el de abajo donde lo dejó arriba")
    func wraps() throws {
        let line = glyphs(8, perLine: 5)
        let layout = SungLayout(glyphs: line, timeline: SungTimeline(try lyricPart([("cantaras ", 0..<800)])), softness: 0.001)
        #expect(layout.spans.map(\.line) == [0, 1])
        try #require(layout.spans.map(\.lower) == [0, 50] && layout.spans.map(\.upper) == [50, 80])
        let later = try #require(layout.fronts(at: 610).first)
        #expect(abs(layout.spans[1].x(at: later) - 11) < 0.01)
    }

    @Test("Sin espacios, la línea entera es una palabra y el corte la recorre sin escalones")
    func noSpaces() throws {
        let text = "一二三四".enumerated().map { (String($1), $0 * 200..<$0 * 200 + 200) }
        let layout = SungLayout(glyphs: glyphs(4), timeline: SungTimeline(try lyricPart(text)), softness: 4)
        try #require(layout.wordWidths == [40] && layout.spans.count == 1)
        #expect(abs(layout.fronts(at: 500)[0] - 27.5) < 0.001)
    }

    // MARK: Máscaras

    private func layout(_ pieces: [(String, Range<Int>)], count: Int, perLine: Int = .max, rightToLeft: Bool = false, softness: CGFloat = 11) throws -> SungLayout {
        let glyphs = glyphs(count, perLine: perLine, rightToLeft: rightToLeft)
        let lines = (0...(glyphs.map(\.line).max() ?? 0)).map { line in
            let row = glyphs.filter { $0.line == line }
            return SungLayout.Line(bounds: CGRect(x: 0, y: CGFloat(line) * 30, width: row.map(\.maxX).max()!, height: 26), baseline: CGFloat(line) * 30 + 20, isRightToLeft: rightToLeft)
        }
        return SungLayout(glyphs: glyphs, lines: lines, timeline: SungTimeline(try lyricPart(pieces)), softness: softness)
    }

    /// Lo que deja ver la cortina de una palabra en un punto: 1 detrás del degradado y 0 delante.
    private func shown(_ layout: SungLayout, _ span: SungLayout.Span, x: CGFloat, at position: Double) -> CGFloat {
        let area = layout.area(of: span, margin: 2, height: 22)
        let shift = layout.curtain(of: span, in: area, margin: 2).value(at: position)
        let start = area.minX + shift, end = start + area.width + layout.softness
        guard start <= x, x <= end else { return 0 }
        let tip = span.isRightToLeft ? start : end
        return min(max((span.isRightToLeft ? x - tip : tip - x) / layout.softness, 0), 1)
    }

    @Test("La cortina deja ver en cada punto lo mismo que dice el corte", arguments: [(false, Int.max), (true, Int.max), (false, 5)])
    func curtains(rightToLeft: Bool, perLine: Int) throws {
        let layout = try layout([("can", 1000..<1200), ("tar ", 1200..<2200), ("sol ", 2300..<2700)], count: 10, perLine: perLine, rightToLeft: rightToLeft)
        #expect(layout.spans.count == (perLine == 5 ? 3 : 2))
        for position in stride(from: 900.0, through: 2900, by: 7) {
            let fronts = layout.fronts(at: position)
            for span in layout.spans {
                for x in stride(from: span.minX, through: span.maxX, by: 3) {
                    let distance = span.lower + (span.isRightToLeft ? span.maxX - x : x - span.minX)
                    let front = fronts[span.word]
                    #expect(abs(shown(layout, span, x: x, at: position) - layout.lit(at: distance, front: front)) < 0.001)
                }
            }
        }
    }

    @Test("Sin empezar no asoma por el margen, y acabada lo cubre")
    func curtainEnds() throws {
        let layout = try layout([("sol ", 1000..<1500), ("mar ", 1500..<2000)], count: 8)
        let span = try #require(layout.spans.first)
        #expect(shown(layout, span, x: span.minX - 2, at: 900) == 0)
        #expect(shown(layout, span, x: span.maxX + 2, at: 1500) == 1)
    }

    @Test("Cada máscara solo se mueve mientras le toca, y lo que se manda al servidor es su recorrido")
    func animation() throws {
        let layout = try layout([("sol ", 1000..<1500), ("mar ", 1700..<2000)], count: 8)
        let paths = layout.spans.map { layout.curtain(of: $0, in: layout.area(of: $0, margin: 2, height: 22), margin: 2) }
        try #require(paths.count == 2)
        #expect(paths[0].animation(from: 0, to: 999, duration: 1) == nil && paths[1].animation(from: 0, to: 1699, duration: 1) == nil, "ninguna antes de su palabra")
        #expect(paths[0].animation(from: 1500, to: 5000, duration: 1) == nil, "ni después")
        #expect(paths[0].animation(from: 1200, to: 1200, duration: 0) == nil)
        // De media sílaba al final de la línea: en cada instante cae donde dice el recorrido.
        for path in paths {
            let animation = try #require(path.animation(from: 1250, to: 2250, duration: 0.5))
            let values = try #require(animation.values as? [CGFloat]), times = try #require(animation.keyTimes?.map(\.doubleValue))
            #expect(values.count == times.count && times.first == 0 && times.last == 1 && animation.duration == 0.5)
            #expect(zip(times, times.dropFirst()).allSatisfy { $0 <= $1 } && zip(values, values.dropFirst()).allSatisfy { $0 <= $1 })
            // A mitad de cada tramo: donde el recorrido salta hay dos valores en el mismo instante.
            for index in times.indices.dropLast() where times[index + 1] > times[index] {
                let middle = (times[index] + times[index + 1]) / 2
                #expect(abs((values[index] + values[index + 1]) / 2 - path.value(at: 1250 + middle * 1000)) < 0.001)
            }
        }
    }

    @Test("El brillo va con el corte, no retrocede entre palabras y pasa de un renglón a otro")
    func halo() throws {
        let layout = try layout([("sol ", 1000..<1500), ("mar ", 1500..<2000)], count: 7, perLine: 4)
        let paths = layout.lines.indices.map { layout.halo(ofLine: $0, stripWidth: 200, margin: 15) }
        try #require(paths.count == 2 && layout.fronts(at: 1250).count == 2)
        /// Dónde cae la punta.
        func tip(_ line: Int, _ position: Double) -> CGFloat { paths[line].value(at: position) + 200 }
        #expect(tip(0, 1000) <= -15 && tip(1, 1500) <= -15, "escondida hasta que le toca")
        #expect(abs(tip(0, 1250) - layout.fronts(at: 1250)[0]) < 0.001 && abs(tip(0, 1500) - 41) < 0.001, "pegada al corte")
        #expect(tip(1, 2000) > 30)
        for path in paths {
            let values = stride(from: 900.0, through: 2100, by: 5).map(path.value)
            #expect(zip(values, values.dropFirst()).allSatisfy { $0 <= $1 })
        }
    }

    @Test("Una sílaba sin duración mueve la cortina de golpe")
    func instant() throws {
        let layout = try layout([("sol ", 1000..<1000), ("mar ", 1000..<1500)], count: 8)
        let span = try #require(layout.spans.first)
        let path = layout.curtain(of: span, in: layout.area(of: span, margin: 2, height: 22), margin: 2)
        #expect(path.progress(at: 999) == 0 && path.progress(at: 1000) == 1)
        #expect(SungPath(stops: []).value(at: 5) == 0)
    }
}
