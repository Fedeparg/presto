import Lyrics
import SwiftUI

/// Una voz de la línea que suena, con lo ya cantado encendido.
///
/// El color avanza de forma continua por dentro de cada palabra, moviendo máscaras: el texto se pinta una vez, y de
/// la posición actual al final de la línea lo lleva el servidor de ventanas (`SungPicture`).
///
/// Con «Reducir movimiento» no hay barrido: se enciende palabra a palabra, de golpe.
struct SungText: View {
    let part: Lyrics.Part
    let follower: LyricsFollower
    let line: Int
    let isBackground: Bool
    let size: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiatesWithoutColor
    @Environment(\.colorSchemeContrast) private var contrast
    @LyricsEffectsReader private var effects

    var body: some View {
        let _ = BodyCount.add("SungText")
        let look = SungLook(
            dimmed: effects.dimmed, size: size,
            isUnderlined: differentiatesWithoutColor || contrast == .increased, isGlowing: effects.isGlowing
        )
        if reduceMotion {
            SungWords(part: part, follower: follower, line: line, isBackground: isBackground, look: look)
        } else {
            SungSweep(part: part, follower: follower, look: look)
        }
    }
}

/// Cómo se distingue lo cantado de lo que falta.
struct SungLook: Hashable {
    /// Opacidad de lo que falta por cantar.
    var dimmed: Double
    var size: CGFloat
    /// Lo cantado va además subrayado: con «Diferenciar sin color» y con «Aumentar contraste», que
    /// acerca los dos tonos. No cambia el ancho de las letras, así que la línea no se recoloca.
    var isUnderlined: Bool
    /// Lo cantado brilla, sobre todo junto al corte. Solo en el barrido.
    var isGlowing = false

    var glowRadius: CGFloat { isGlowing ? size * LyricsTuning.glowRadius : 0 }
    var softness: CGFloat { size * 0.5 }
}

// MARK: - Palabra a palabra

private struct SungWords: View {
    let part: Lyrics.Part
    let follower: LyricsFollower
    let line: Int
    let isBackground: Bool
    let look: SungLook

    var body: some View {
        let sung = follower.sung[line]
        Text(Self.attributed(part, through: (isBackground ? sung?.background : sung?.main) ?? -1, look: look))
    }

    /// `syllable` es la última que ha empezado: se enciende su palabra entera. En chino, japonés o tailandés,
    /// que no separan las palabras, sería la línea entera: va sílaba a sílaba.
    static func attributed(_ part: Lyrics.Part, through syllable: Int, look: SungLook) -> AttributedString {
        let text = part.text
        let syllables = part.syllables
        var last = min(syllable, syllables.count - 1)
        while last >= 0, last < syllables.count - 1, syllables[last].isJoinedToNext, !text[..<syllables[last].range(in: text).upperBound].endsWithoutWordSpaces { last += 1 }
        let end = last < 0 ? text.startIndex : last == syllables.count - 1 ? text.endIndex : syllables[last].range(in: text).upperBound
        var result = AttributedString(text[..<end])
        result.foregroundColor = .primary
        if look.isUnderlined { result.underlineStyle = .single }
        var rest = AttributedString(text[end...])
        rest.foregroundColor = .primary.opacity(look.dimmed)
        result.append(rest)
        return result
    }
}

extension Substring {
    /// Acaba en una escritura que no separa las palabras con espacios: han, kana, bopomofo, tailandés, lao,
    /// birmano o jemer. El coreano sí las separa.
    var endsWithoutWordSpaces: Bool {
        guard let scalar = unicodeScalars.last(where: { !$0.properties.isWhitespace }) else { return false }
        return switch scalar.value {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3000...0x312F, 0x31F0...0x31FF, 0xFF66...0xFF9F: true
        default: scalar.properties.isIdeographic
        }
    }
}

extension SungText {
    static func attributed(_ part: Lyrics.Part, through syllable: Int, look: SungLook) -> AttributedString {
        SungWords.attributed(part, through: syllable, look: look)
    }
}

// MARK: - Barrido

/// Elige el trayecto del corte. Solo cambia al reproducir, pausar o saltar.
private struct SungSweep: View {
    let part: Lyrics.Part
    let follower: LyricsFollower
    let look: SungLook

    @State private var timeline: SungTimeline
    @State private var run: SungRun

    init(part: Lyrics.Part, follower: LyricsFollower, look: SungLook) {
        self.part = part
        self.follower = follower
        self.look = look
        let timeline = SungTimeline(part)
        _timeline = State(initialValue: timeline)
        _run = State(initialValue: .next(after: nil, clock: follower.playhead, end: timeline.end, now: follower.now()))
    }

    var body: some View {
        SungLine(text: part.text, timeline: timeline, run: run, look: look, now: follower.now)
            .onChange(of: follower.playhead) { _, clock in
                run = .next(after: run, clock: clock, end: timeline.end, now: follower.now())
            }
    }
}

private struct SungLine: View {
    let text: String
    let timeline: SungTimeline
    let run: SungRun
    let look: SungLook
    let now: () -> Date

    var body: some View {
        // El mismo texto que en una línea apagada, sin trocear: no cambia de sitio al encenderse, y
        // se conservan las ligaduras y las uniones del árabe. Este solo sirve para saber dónde cae
        // cada letra.
        Text(verbatim: text)
            .hidden()
            .overlayPreferenceValue(Text.LayoutKey.self, alignment: .topLeading) { layouts in
                GeometryReader { proxy in
                    if let value = layouts.first {
                        SungPicture(
                            text: text, layout: SungLayout(value.layout, origin: proxy[value.origin], timeline: timeline, softness: look.softness),
                            run: run, look: look, now: now
                        )
                    }
                }
            }
    }
}

extension SungLayout {
    init(_ layout: Text.Layout, origin: CGPoint, timeline: SungTimeline, softness: CGFloat) {
        var glyphs: [Glyph] = []
        var lines: [Line] = []
        // Las posiciones son opacas: solo se puede medir la distancia entre dos. La menor es la del
        // primer carácter del texto.
        let first = layout.lazy.flatMap { $0 }.flatMap(\.characterIndices).min()
        for (lineIndex, line) in layout.enumerated() {
            lines.append(Line(bounds: line.typographicBounds.rect.offsetBy(dx: origin.x, dy: origin.y), baseline: line.origin.y + origin.y, isRightToLeft: line.first?.layoutDirection == .rightToLeft))
            for (runIndex, run) in line.enumerated() {
                let isRightToLeft = run.layoutDirection == .rightToLeft
                let characters = run.characterIndices
                for (index, slice) in run.enumerated() where index < characters.count {
                    let rect = slice.typographicBounds.rect
                    glyphs.append(Glyph(character: first?.distance(to: characters[index]) ?? 0, line: lineIndex, run: runIndex, minX: rect.minX + origin.x, maxX: rect.maxX + origin.x, isRightToLeft: isRightToLeft))
                }
            }
        }
        self.init(glyphs: glyphs, lines: lines, timeline: timeline, softness: softness)
    }
}
