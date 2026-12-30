import Foundation
import Lyrics

/// Los tiempos de una voz de una línea, preparados para rellenarla: qué parte de cada sílaba está
/// cantada en un instante. Todo en milisegundos de canción.
struct SungTimeline: Hashable, Sendable {
    struct Syllable: Hashable, Sendable {
        var start: Double
        var end: Double
        /// Dónde empieza en el texto de la línea, en unidades UTF-16: es lo que da `Text.Layout`.
        var textStart: Int
        /// Palabra a la que pertenece. Las sílabas pegadas entre sí comparten palabra; en las
        /// escrituras sin espacios, la línea entera es una.
        var word: Int
    }

    let syllables: [Syllable]
    let wordCount: Int
    /// Posiciones UTF-16 en blanco: no se ven, así que el corte no gasta tiempo en ellas.
    private let blanks: Set<Int>

    /// Pasos por segundo de canción en los que avanza el corte. En una pantalla de 120 Hz, mover la
    /// máscara 60 veces cuesta menos que 120, y con el borde suave no se distinguen.
    static let stepsPerSecond = 60.0

    init(_ part: Lyrics.Part) {
        let text = part.text
        var syllables: [Syllable] = []
        var word = 0
        var utf16 = 0
        var index = text.startIndex
        for syllable in part.syllables {
            let range = syllable.range(in: text)
            utf16 += text.utf16.distance(from: index, to: range.lowerBound)
            index = range.lowerBound
            syllables.append(Syllable(start: Double(syllable.start), end: Double(max(syllable.start, syllable.end)), textStart: utf16, word: word))
            if !syllable.isJoinedToNext { word += 1 }
        }
        self.syllables = syllables
        wordCount = (syllables.last?.word ?? -1) + 1
        blanks = Set(text.utf16.enumerated().lazy.filter { Unicode.Scalar($0.element)?.properties.isWhitespace == true }.map(\.offset))
    }

    /// Cuándo queda cantada del todo.
    var end: Double { syllables.reduce(0) { max($0, $1.end) } }

    /// La sílaba de un carácter, o `nil` si es un espacio. Lo que va suelto (un signo entre dos
    /// sílabas) cuenta con la anterior.
    func syllable(at character: Int) -> Int? {
        guard !syllables.isEmpty, !blanks.contains(character) else { return nil }
        return max(0, (syllables.firstIndex { $0.textStart > character } ?? syllables.count) - 1)
    }

    /// De 0, sin empezar, a 1, cantada.
    func progress(of syllable: Int, at position: Double) -> Double {
        let syllable = syllables[syllable]
        if position >= syllable.end { return 1 }
        return position <= syllable.start ? 0 : (position - syllable.start) / (syllable.end - syllable.start)
    }
}

/// Un trayecto del corte sin interrupciones, de una posición de la canción a otra a ritmo constante.
/// Es lo único que se anima. Con la canción en pausa no dura nada.
struct SungRun: Hashable, Sendable {
    var from: Double
    var to: Double
    var start: Date
    var duration: TimeInterval

    /// Por debajo de esto no se toca nada: es menos que un fotograma.
    static let ignoredDrift = 8.0
    /// Hasta aquí, el corte alcanza a la canción poco a poco; más es un salto y se recoloca.
    static let smoothedDrift = 250.0

    func position(at date: Date) -> Double {
        guard duration > 0 else { return from }
        return from + (to - from) * min(max(date.timeIntervalSince(start) / duration, 0), 1)
    }

    func remaining(at date: Date) -> TimeInterval { max(0, duration - max(0, date.timeIntervalSince(start))) }

    /// El trayecto que toca según el reloj de la canción, a partir del que se está viendo.
    static func next(after previous: SungRun?, clock: PlaybackClock, end: Double, now: Date) -> SungRun {
        let last = clock.duration.map { min(end, $0 * 1000) } ?? end
        let position = clock.elapsed(at: now) * 1000
        let duration = clock.isRunning ? max(0, last - position) / 1000 : 0
        guard let previous else { return SungRun(from: position, to: duration > 0 ? last : position, start: now, duration: duration) }

        let shown = previous.position(at: now)
        let drift = abs(position - shown)
        let isMoving = previous.remaining(at: now) > 0
        if isMoving == (duration > 0), drift <= ignoredDrift { return previous }
        // Pasado el final da igual por dónde vaya: ya está todo cantado.
        if !isMoving, duration == 0, min(shown, position) >= end { return previous }
        let isFinished = clock.isRunning && duration == 0
        let from = drift <= smoothedDrift && !isFinished ? shown : position
        return SungRun(from: from, to: duration > 0 ? last : from, start: now, duration: duration)
    }
}

/// Dónde cae cada palabra en los renglones de una línea y por dónde va el corte. Sale de los glifos
/// ya colocados, y no de contar letras: el corte avanza con su ancho.
struct SungLayout {
    struct Glyph {
        /// Posición del carácter en el texto, en unidades UTF-16.
        var character: Int
        var line: Int
        /// Tramo del renglón: dentro de uno, todo se lee en el mismo sentido.
        var run: Int
        var minX: CGFloat
        var maxX: CGFloat
        var isRightToLeft: Bool
    }

    /// Una palabra, o el trozo que cabe en un renglón. `lower` y `upper` son la distancia desde el
    /// principio de la palabra en el sentido de lectura.
    struct Span: Equatable {
        var word: Int
        var line: Int
        var run: Int
        var minX: CGFloat
        var maxX: CGFloat
        var lower: CGFloat
        var upper: CGFloat
        var isRightToLeft: Bool

        /// La `x` que está a esa distancia del principio de la palabra.
        func x(at distance: CGFloat) -> CGFloat { isRightToLeft ? maxX - (distance - lower) : minX + (distance - lower) }
    }

    struct Line: Equatable {
        var bounds: CGRect
        var baseline: CGFloat
        var isRightToLeft: Bool
    }

    private(set) var spans: [Span] = []
    let lines: [Line]
    private(set) var wordWidths: [CGFloat]
    private var syllableWidths: [CGFloat]
    private let timeline: SungTimeline
    /// Ancho del borde suave.
    let softness: CGFloat

    init(glyphs: [Glyph], lines: [Line] = [], timeline: SungTimeline, softness: CGFloat) {
        self.lines = lines
        self.timeline = timeline
        self.softness = softness
        wordWidths = Array(repeating: 0, count: timeline.wordCount)
        syllableWidths = Array(repeating: 0, count: timeline.syllables.count)
        // En orden de lectura: los renglones los dan de izquierda a derecha, también en árabe.
        for glyph in glyphs.sorted(by: { $0.character < $1.character }) {
            guard let syllable = timeline.syllable(at: glyph.character) else { continue }
            let word = timeline.syllables[syllable].word
            let width = glyph.maxX - glyph.minX
            let lower = wordWidths[word]
            syllableWidths[syllable] += width
            wordWidths[word] += width
            if let last = spans.last, last.word == word, last.line == glyph.line, last.run == glyph.run {
                spans[spans.count - 1].minX = min(last.minX, glyph.minX)
                spans[spans.count - 1].maxX = max(last.maxX, glyph.maxX)
                spans[spans.count - 1].upper = lower + width
            } else {
                spans.append(Span(word: word, line: glyph.line, run: glyph.run, minX: glyph.minX, maxX: glyph.maxX, lower: lower, upper: lower + width, isRightToLeft: glyph.isRightToLeft))
            }
        }
    }

    /// Hasta dónde llega el corte en cada palabra. Recorre su ancho más el del borde suave: así al
    /// empezar no hay nada encendido y al acabar está encendida entera, y entre dos sílabas de la
    /// misma palabra no hay ningún escalón.
    func fronts(at position: Double) -> [CGFloat] {
        var sung = Array(repeating: CGFloat(0), count: wordWidths.count)
        for (index, syllable) in timeline.syllables.enumerated() {
            sung[syllable.word] += syllableWidths[index] * timeline.progress(of: index, at: position)
        }
        return zip(sung, wordWidths).map { $1 > 0 ? $0 * ($1 + softness) / $1 : 0 }
    }

    /// Cuánto se ha encendido, de 0 a 1, un punto a esa distancia del principio de su palabra.
    func lit(at distance: CGFloat, front: CGFloat) -> CGFloat { min(max((front - distance) / softness, 0), 1) }

    // MARK: Máscaras

    /// El hueco de una palabra, con margen para lo que las letras se salen de su caja. A los lados,
    /// solo en los extremos de la palabra, donde hay un espacio; por arriba y por abajo, hasta la mitad
    /// de lo que la separa del renglón vecino.
    func area(of span: Span, margin: CGFloat, height: CGFloat) -> CGRect {
        let bounds = lines[span.line].bounds
        let atStart = span.lower <= 0 ? margin : 0, atEnd = span.upper >= wordWidths[span.word] - 0.001 ? margin : 0
        let left = span.isRightToLeft ? atEnd : atStart, right = span.isRightToLeft ? atStart : atEnd
        let top = span.line > 0 ? (lines[span.line - 1].bounds.maxY + bounds.minY) / 2 : bounds.minY - height / 2
        let bottom = span.line + 1 < lines.count ? (bounds.maxY + lines[span.line + 1].bounds.minY) / 2 : bounds.maxY + height / 2
        return CGRect(x: span.minX - left, y: top, width: span.maxX - span.minX + left + right, height: bottom - top)
    }

    /// Recorrido de la cortina de una palabra dentro de `area`. Mide `area.width + softness`, con el
    /// degradado en la punta, y empieza pegada a la izquierda.
    func curtain(of span: Span, in area: CGRect, margin: CGFloat) -> SungPath {
        let syllables = timeline.syllables.filter { $0.word == span.word }
        func shift(_ front: CGFloat) -> CGFloat {
            let edge = span.x(at: front) - area.minX
            return span.isRightToLeft ? edge : edge - area.width - softness
        }
        var stops = Self.times(of: syllables).map { SungPath.Stop(time: $0, value: shift(fronts(at: $0)[span.word])) }
        // Sin empezar no asoma por el margen, y acabada lo cubre entero.
        if let first = stops.first, let last = stops.last {
            stops.insert(.init(time: first.time, value: shift(-margin)), at: 0)
            stops.append(.init(time: last.time, value: shift(wordWidths[span.word] + softness + margin)))
        }
        // Una palabra puede ir en varios trozos: cada uno espera, avanza mientras le toca y se para.
        return SungPath(stops: stops).limited(to: span.isRightToLeft ? -softness...area.width : -area.width - softness...0)
    }

    /// Recorrido del brillo de un renglón: escondido hasta que empieza, su punta va con el corte y, al
    /// acabar, sigue de largo con lo que avanza en los siguientes. Es una tira de `stripWidth` que
    /// empieza pegada a la izquierda.
    func halo(ofLine index: Int, stripWidth: CGFloat, margin: CGFloat) -> SungPath {
        let line = lines[index]
        guard let first = spans.first(where: { $0.line == index }), let start = time(at: first) else { return SungPath(stops: []) }
        // Lo leído en los renglones de encima, como si fueran uno detrás de otro.
        let above = lines.indices.map { lines[..<$0].reduce(0) { $0 + $1.bounds.width } }
        func along(_ time: Double) -> CGFloat {
            let fronts = fronts(at: time)
            return spans.filter { fronts[$0.word] > $0.lower }.map { span in
                let bounds = lines[span.line].bounds, x = span.x(at: fronts[span.word])
                return above[span.line] - above[index] + (lines[span.line].isRightToLeft ? bounds.maxX - x : x - bounds.minX)
            }.max() ?? 0
        }
        let hidden = -margin - softness, entered = start + Self.haloEntrance
        let times = [entered] + Self.times(of: timeline.syllables).filter { $0 > entered }
        let path = SungPath(stops: [.init(time: start, value: hidden)] + times.map { .init(time: $0, value: along($0)) })
        return SungPath(stops: path.limited(to: hidden...stripWidth - margin).stops.map {
            .init(time: $0.time, value: line.isRightToLeft ? line.bounds.maxX - $0.value : line.bounds.minX + $0.value - stripWidth)
        })
    }

    /// Milisegundos en los que asoma el brillo al empezar un renglón, para que no salga de golpe.
    private static let haloEntrance = 80.0

    /// Cuándo llega el corte a un trozo de palabra.
    private func time(at span: Span) -> Double? {
        let times = Self.times(of: timeline.syllables.filter { $0.word == span.word })
        for (from, to) in zip(times, times.dropFirst()) {
            let start = fronts(at: from)[span.word], end = fronts(at: to)[span.word]
            if start <= span.lower, span.lower < end { return from + (to - from) * Double((span.lower - start) / (end - start)) }
        }
        return times.first
    }

    /// Los instantes en los que cambia el ritmo. Una sílaba sin duración se enciende de golpe.
    private static func times(of syllables: [SungTimeline.Syllable]) -> [Double] {
        Set(syllables.flatMap { [$0.start, $0.end > $0.start ? $0.end : $0.start - 0.01] }).sorted()
    }
}

/// Por dónde va una máscara en cada instante de la canción, a tramos rectos.
struct SungPath: Hashable, Sendable {
    struct Stop: Hashable, Sendable {
        var time: Double
        var value: CGFloat
    }

    /// Por orden. Dos seguidos con el mismo instante son un salto.
    let stops: [Stop]

    /// Lo mismo sin salirse de unos topes: mientras se saldría, está quieta.
    func limited(to range: ClosedRange<CGFloat>) -> SungPath {
        var result: [Stop] = []
        for (index, stop) in stops.enumerated() {
            if index > 0 {
                let from = stops[index - 1]
                let crossings = [range.lowerBound, range.upperBound].filter { min(from.value, stop.value) < $0 && $0 < max(from.value, stop.value) }
                for limit in from.value < stop.value ? crossings : crossings.reversed() {
                    result.append(Stop(time: from.time + (stop.time - from.time) * Double((limit - from.value) / (stop.value - from.value)), value: limit))
                }
            }
            result.append(Stop(time: stop.time, value: min(max(stop.value, range.lowerBound), range.upperBound)))
        }
        return SungPath(stops: result)
    }

    func value(at position: Double) -> CGFloat {
        guard let next = stops.firstIndex(where: { $0.time > position }) else { return stops.last?.value ?? 0 }
        guard next > 0 else { return stops[0].value }
        let from = stops[next - 1], to = stops[next]
        return from.value + (to.value - from.value) * (position - from.time) / (to.time - from.time)
    }

    /// La posición, redondeada a la última en la que esta máscara se mueve: a pasos en los tramos en
    /// que avanza y quieta en los demás. Si no cambia, SwiftUI no toca nada.
    func visible(_ position: Double) -> Double {
        guard let next = stops.firstIndex(where: { $0.time > position }) else { return stops.last?.time ?? 0 }
        guard next > 0 else { return stops[0].time - 1 }
        let from = stops[next - 1]
        if from.value == stops[next].value { return from.time }
        let step = 1000 / SungTimeline.stepsPerSecond
        return from.time + ((position - from.time) / step).rounded(.down) * step
    }

    /// De 0 a 1, qué parte del recorrido lleva.
    func progress(at position: Double) -> Double {
        guard let first = stops.first?.value, let last = stops.last?.value, first != last else { return 1 }
        return Double((value(at: position) - first) / (last - first))
    }
}
