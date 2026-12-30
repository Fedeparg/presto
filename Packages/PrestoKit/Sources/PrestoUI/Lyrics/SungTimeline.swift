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

    /// Pasos por segundo de canción en los que avanza el corte. En una pantalla de 120 Hz, pintar
    /// 60 cuesta un tercio menos que pintar 120, y con el borde suave no se distinguen.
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

    /// La posición, redondeada a la última en la que cambia algo a la vista: en pasos dentro de una
    /// sílaba, y quieta entre dos sílabas. SwiftUI no repinta si el renderizador no cambia, así que
    /// esto es lo que evita pintar fotogramas iguales.
    func visible(_ position: Double) -> Double {
        var latest = 0.0
        for syllable in syllables where syllable.start <= position {
            if position < syllable.end {
                let step = 1000 / Self.stepsPerSecond
                return syllable.start + ((position - syllable.start) / step).rounded(.down) * step
            }
            latest = max(latest, syllable.end)
        }
        return latest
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

    private(set) var spans: [Span] = []
    private(set) var wordWidths: [CGFloat]
    private var syllableWidths: [CGFloat]
    private let timeline: SungTimeline
    /// Ancho del borde suave.
    let softness: CGFloat

    init(glyphs: [Glyph], timeline: SungTimeline, softness: CGFloat) {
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

    enum Fill: Equatable { case pending, partial, sung }

    func fill(of span: Span, front: CGFloat) -> Fill {
        if front <= span.lower { return .pending }
        return front >= span.upper + softness - 0.001 ? .sung : .partial
    }

    /// Cuánto se ha encendido, de 0 a 1, un punto a esa distancia del principio de su palabra.
    func lit(at distance: CGFloat, front: CGFloat) -> CGFloat { min(max((front - distance) / softness, 0), 1) }
}
