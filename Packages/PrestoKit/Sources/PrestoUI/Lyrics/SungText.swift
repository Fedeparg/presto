import Lyrics
import SwiftUI
import Synchronization

/// Una voz de la línea que suena, con lo ya cantado encendido.
///
/// El color avanza de forma continua por dentro de cada palabra. Es una única animación del sistema
/// por voz, de la posición actual al final de la línea, sobre un `TextRenderer`: en cada fotograma
/// SwiftUI solo le pide que pinte ese texto, sin evaluar ninguna vista ni volver a colocarlo.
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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @LyricsEffectsReader private var effects

    var body: some View {
        let _ = BodyCount.add("SungText")
        let look = SungLook(
            dimmed: LyricsStyle.dimmed(contrast, reduceTransparency: reduceTransparency), size: size,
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

    /// `syllable` es la última que ha empezado: se enciende su palabra entera.
    static func attributed(_ part: Lyrics.Part, through syllable: Int, look: SungLook) -> AttributedString {
        let text = part.text
        let syllables = part.syllables
        var last = min(syllable, syllables.count - 1)
        while last >= 0, last < syllables.count - 1, syllables[last].isJoinedToNext { last += 1 }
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
            // Cada trayecto es un texto nuevo. Escribir otro valor sin animación no corta la que está
            // en marcha: SwiftUI las suma, y el corte seguiría moviéndose en pausa (comprobado).
            .id(run)
            .transition(.identity)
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

    @State private var position: Double

    init(text: String, timeline: SungTimeline, run: SungRun, look: SungLook, now: @escaping () -> Date) {
        self.text = text
        self.timeline = timeline
        self.run = run
        self.look = look
        self.now = now
        _position = State(initialValue: run.from)
    }

    var body: some View {
        // El mismo texto que en una línea apagada, sin trocear: no cambia de sitio al encenderse, y
        // se conservan las ligaduras y las uniones del árabe.
        Text(verbatim: text)
            .textRenderer(SungRenderer(timeline: timeline, position: position, look: look))
            .onAppear {
                let remaining = run.remaining(at: now())
                guard remaining > 0 else { return }
                withAnimation(.linear(duration: remaining)) { position = run.to }
            }
    }
}

/// Pinta cada renglón de una vez, a través de una máscara: opaca en lo cantado, tenue en lo que falta y
/// con un degradado en el corte.
struct SungRenderer: TextRenderer {
    let timeline: SungTimeline
    var position: Double
    let look: SungLook

    /// SwiftUI parte del valor con el que se crea, que va sin redondear, y aquí escribe el de cada
    /// fotograma. Si redondeado es el mismo, no repinta.
    var animatableData: Double {
        get { position }
        set { position = timeline.visible(newValue) }
    }

    /// Sitio para que el brillo se salga del texto sin cortarse.
    var displayPadding: EdgeInsets {
        let margin = look.glowRadius * 3
        return EdgeInsets(top: margin, leading: margin, bottom: margin, trailing: margin)
    }

    /// Con texto alineado a la derecha, SwiftUI coloca los renglones contando `displayPadding` como
    /// ancho y los deja corridos (macOS 26 y 27). La caja se ciñe al renglón más largo, así que ese tiene
    /// que empezar en el borde: si empieza más allá del margen, sobra el margen.
    static func misplacement(minX: CGFloat, padding: EdgeInsets) -> CGFloat {
        let extra = padding.leading + padding.trailing
        return minX >= extra ? extra : 0
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let padding = displayPadding
        if padding.leading > 0, let minX = layout.lazy.map({ $0.typographicBounds.rect.minX }).min() {
            context.translateBy(x: -Self.misplacement(minX: minX, padding: padding), y: 0)
        }
        let sung = SungLayout(layout, timeline: timeline, softness: look.softness)
        let fronts = sung.fronts(at: position)
        LyricsDrawing.add(sung, fronts: fronts)
        for (index, line) in layout.enumerated() {
            let spans = sung.spans.filter { $0.line == index }
            let fills = spans.map { sung.fill(of: $0, front: fronts[$0.word]) }
            if look.isGlowing, fills.contains(where: { $0 != .pending }) { glow(line, spans, fronts: fronts, layout: sung, in: context) }
            // Un renglón entero en el mismo estado se pinta sin máscara.
            if !fills.contains(.partial), Set(fills).count <= 1 {
                var plain = context
                if fills.first != .sung { plain.opacity *= look.dimmed }
                plain.draw(line)
            } else {
                var masked = context
                masked.clipToLayer { mask in
                    let bounds = line.typographicBounds.rect.insetBy(dx: -look.size, dy: -look.size / 2)
                    mask.fill(Path(bounds), with: .color(.white.opacity(look.dimmed)))
                    mask.blendMode = .copy
                    for (span, fill) in zip(spans, fills) where fill != .pending {
                        let front = fronts[span.word]
                        mask.fill(Path(area(of: span, in: line, width: sung.wordWidths[span.word])), with: fill == .sung ? .color(.white) : .linearGradient(
                            Gradient(colors: [.white, .white.opacity(look.dimmed)]),
                            startPoint: CGPoint(x: span.x(at: front - look.softness), y: 0), endPoint: CGPoint(x: span.x(at: front), y: 0)
                        ))
                    }
                }
                masked.draw(line)
            }
            if look.isUnderlined { underline(line, spans, fronts: fronts, in: context) }
        }
    }

    /// Una copia desenfocada de lo cantado, por debajo: fuerte junto al corte y suave en lo de antes.
    /// Depende solo de la posición, así que en pausa se queda como esté.
    private func glow(_ line: Text.Layout.Line, _ spans: [SungLayout.Span], fronts: [CGFloat], layout: SungLayout, in context: GraphicsContext) {
        // Distancia de cada palabra al corte, contando las que hay en medio.
        var travelled: [CGFloat] = []
        var total: CGFloat = 0
        for front in fronts {
            travelled.append(total)
            total += front
        }
        var halo = context
        halo.addFilter(.blur(radius: look.glowRadius))
        halo.drawLayer { layer in
            layer.clipToLayer { mask in
                for span in spans where fronts[span.word] > span.lower {
                    let width = layout.wordWidths[span.word], front = fronts[span.word]
                    /// Fuerza en un punto de la palabra, contando lo que el corte lo ha dejado atrás.
                    func strength(_ distance: CGFloat) -> Double {
                        let behind = max(0, total - travelled[span.word] - distance) / (look.size * LyricsTuning.glowTrail)
                        return LyricsTuning.glowBehind + (LyricsTuning.glowAtCut - LyricsTuning.glowBehind) * Double(max(0, 1 - behind))
                    }
                    let end = min(front, span.upper)
                    guard end > span.lower else { continue }
                    let edge = max(span.lower, end - (front < width + look.softness ? look.softness : 0))
                    let length = span.upper - span.lower
                    let stops = [
                        Gradient.Stop(color: .white.opacity(strength(span.lower)), location: 0),
                        Gradient.Stop(color: .white.opacity(strength(edge)), location: (edge - span.lower) / length),
                        Gradient.Stop(color: front < width + look.softness ? .clear : .white.opacity(strength(end)), location: (end - span.lower) / length),
                    ]
                    mask.fill(Path(area(of: span, in: line, width: width)), with: .linearGradient(
                        Gradient(stops: stops), startPoint: CGPoint(x: span.x(at: span.lower), y: 0), endPoint: CGPoint(x: span.x(at: span.upper), y: 0)
                    ))
                }
            }
            layer.draw(line)
        }
    }

    private func underline(_ line: Text.Layout.Line, _ spans: [SungLayout.Span], fronts: [CGFloat], in context: GraphicsContext) {
        for span in spans {
            let end = min(fronts[span.word] - look.softness / 2, span.upper)
            guard end > span.lower else { continue }
            let from = span.x(at: span.lower), to = span.x(at: end)
            context.fill(Path(CGRect(x: min(from, to), y: line.origin.y + look.size * 0.12, width: abs(to - from), height: max(1, look.size / 16))), with: .foreground)
        }
    }

    /// El hueco de una palabra, con margen para lo que las letras se salen de su caja. A los lados,
    /// solo en los extremos de la palabra, donde hay un espacio.
    private func area(of span: SungLayout.Span, in line: Text.Layout.Line, width: CGFloat) -> CGRect {
        let bounds = line.typographicBounds.rect
        let margin = look.size * 0.1
        let atStart = span.lower <= 0 ? margin : 0, atEnd = span.upper >= width - 0.001 ? margin : 0
        let left = span.isRightToLeft ? atEnd : atStart, right = span.isRightToLeft ? atStart : atEnd
        return CGRect(x: span.minX - left, y: bounds.minY - look.size / 2, width: span.maxX - span.minX + left + right, height: bounds.height + look.size)
    }
}

extension SungLayout {
    init(_ layout: Text.Layout, timeline: SungTimeline, softness: CGFloat) {
        var glyphs: [Glyph] = []
        // Las posiciones son opacas: solo se puede medir la distancia entre dos. La menor es la del
        // primer carácter del texto.
        guard let origin = layout.lazy.flatMap({ $0 }).flatMap(\.characterIndices).min() else {
            self.init(glyphs: [], timeline: timeline, softness: softness)
            return
        }
        for (lineIndex, line) in layout.enumerated() {
            for (runIndex, run) in line.enumerated() {
                let isRightToLeft = run.layoutDirection == .rightToLeft
                let characters = run.characterIndices
                for (index, slice) in run.enumerated() where index < characters.count {
                    let rect = slice.typographicBounds.rect
                    glyphs.append(Glyph(character: origin.distance(to: characters[index]), line: lineIndex, run: runIndex, minX: rect.minX, maxX: rect.maxX, isRightToLeft: isRightToLeft))
                }
            }
        }
        self.init(glyphs: glyphs, timeline: timeline, softness: softness)
    }
}

/// Lo que ha pintado el relleno, para la prueba automática: que en pausa y con la ventana oculta no se
/// pinta nada, y que el corte pasa por dentro de las palabras. Solo apunta cuando cuenta `BodyCount`.
public enum LyricsDrawing {
    private struct Record {
        var count = 0
        var cuts: [Double] = []
    }

    private static let record = Mutex(Record())

    /// Veces que se ha pintado una voz desde el último `reset`.
    public static var count: Int { record.withLock(\.count) }
    /// Por dónde iba el corte en cada una, de 0 a 1 dentro de su palabra. Sin las que caían entre dos.
    public static var cuts: [Double] { record.withLock(\.cuts) }

    public static func reset() { record.withLock { $0 = Record() } }

    static func add(_ layout: SungLayout, fronts: [CGFloat]) {
        #if !DEBUG
        guard BodyCount.countsInRelease else { return }
        #endif
        let cut = zip(fronts, layout.wordWidths).lazy.map { $1 > 0 ? $0 / ($1 + layout.softness) : 1 }.first { $0 > 0.001 && $0 < 0.999 }
        record.withLock {
            $0.count += 1
            if let cut { $0.cuts.append(cut) }
        }
    }
}
