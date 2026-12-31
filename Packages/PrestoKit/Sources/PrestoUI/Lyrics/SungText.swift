import Lyrics
import SwiftUI
import Synchronization

/// Una voz de la línea que suena, con lo ya cantado encendido.
///
/// El color avanza de forma continua por dentro de cada palabra. Es una única animación del sistema
/// por voz, de la posición actual al final de la línea, y mueve máscaras: el texto se pinta una vez, y
/// en cada fotograma no se evalúa ninguna vista ni se vuelve a colocar ni a pintar nada.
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
        // se conservan las ligaduras y las uniones del árabe. Este solo sirve para saber dónde cae
        // cada letra.
        Text(verbatim: text)
            .hidden()
            .overlayPreferenceValue(Text.LayoutKey.self, alignment: .topLeading) { layouts in
                GeometryReader { proxy in
                    if let value = layouts.first {
                        SungPicture(
                            text: text, layout: SungLayout(value.layout, origin: proxy[value.origin], timeline: timeline, softness: look.softness),
                            position: position, look: look
                        )
                    }
                }
            }
            .onAppear {
                let remaining = run.remaining(at: now())
                guard remaining > 0 else { return }
                withAnimation(.linear(duration: remaining)) { position = run.to }
            }
    }
}

/// La línea con lo cantado encendido. El texto se pinta una sola vez: lo que avanza son las máscaras, y
/// mover una cuesta mucho menos que volver a pintar el texto en cada fotograma.
private struct SungPicture: View {
    let text: String
    let layout: SungLayout
    let position: Double
    let look: SungLook

    var body: some View {
        ZStack(alignment: .topLeading) {
            if look.isGlowing { glow }
            // Tenue en lo que falta y opaca en lo cantado, en una sola pasada: dos textos uno encima
            // de otro saldrían más brillantes que una línea encendida.
            Text(verbatim: text).mask(alignment: .topLeading) {
                curtains.background { Rectangle().fill(.white.opacity(look.dimmed)).padding(-look.size) }
            }
            if look.isUnderlined {
                ZStack(alignment: .topLeading) {
                    ForEach(layout.spans.indices, id: \.self) { index in
                        let span = layout.spans[index]
                        Rectangle().frame(width: span.maxX - span.minX, height: max(1, look.size / 16))
                            .offset(x: span.minX, y: layout.lines[span.line].baseline + look.size * 0.12)
                    }
                }
                .mask(alignment: .topLeading) { curtains }
            }
        }
    }

    /// Una cortina por palabra y renglón, del ancho de la palabra: el corte va por dentro.
    private var curtains: some View {
        // Con el tamaño del texto: lo que se mueve dentro no recoloca nada.
        Color.clear.overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) { ForEach(layout.spans.indices, id: \.self) { index in curtain(index) } }
        }
    }

    private func curtain(_ index: Int) -> some View {
        let span = layout.spans[index], area = layout.area(of: span, margin: look.size * 0.1, height: look.size)
        let width = area.width + look.softness
        return Rectangle()
            .fill(LinearGradient(
                stops: [.init(color: .white, location: 0), .init(color: .white, location: 1 - look.softness / width), .init(color: .clear, location: 1)],
                startPoint: span.isRightToLeft ? .trailing : .leading, endPoint: span.isRightToLeft ? .leading : .trailing
            ))
            .frame(width: width, height: area.height)
            .modifier(SungMove(path: layout.curtain(of: span, in: area, margin: look.size * 0.1), position: position, isWord: true))
            .frame(width: area.width, height: area.height, alignment: .leading)
            .clipped()
            .offset(x: area.minX, y: area.minY)
    }

    /// Una copia desenfocada de lo cantado, por debajo: fuerte junto al corte y suave en lo de antes.
    /// Por renglones, para que lo que falta del siguiente no brille en el de encima.
    private var glow: some View {
        ForEach(layout.lines.indices, id: \.self) { index in
            let line = layout.lines[index], radius = look.glowRadius
            let trail = look.size * LyricsTuning.glowTrail, length = line.bounds.width + 6 * radius
            let width = length + trail + look.softness
            Text(verbatim: text)
                .mask(alignment: .topLeading) {
                    Rectangle().frame(width: line.bounds.width + look.size, height: line.bounds.height)
                        .offset(x: line.bounds.minX - look.size / 2, y: line.bounds.minY)
                }
                .blur(radius: radius)
                .mask(alignment: .topLeading) {
                    Rectangle()
                        .fill(LinearGradient(
                            stops: [
                                .init(color: .white.opacity(LyricsTuning.glowBehind), location: 0),
                                .init(color: .white.opacity(LyricsTuning.glowBehind), location: length / width),
                                .init(color: .white.opacity(LyricsTuning.glowAtCut), location: (length + trail) / width),
                                .init(color: .clear, location: 1),
                            ],
                            startPoint: line.isRightToLeft ? .trailing : .leading, endPoint: line.isRightToLeft ? .leading : .trailing
                        ))
                        .frame(width: width, height: line.bounds.height + 6 * radius)
                        .modifier(SungMove(path: layout.halo(ofLine: index, stripWidth: width, margin: 3 * radius), position: position))
                        .offset(y: line.bounds.minY - 3 * radius)
                }
        }
    }
}

/// Lleva una máscara por su recorrido. Entre dos pasos, o cuando a la suya no le toca, no cambia nada y
/// SwiftUI no hace nada.
struct SungMove: GeometryEffect {
    let path: SungPath
    var position: Double
    var isWord = false

    var animatableData: Double {
        get { position }
        set { position = path.visible(newValue) }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        if isWord { LyricsDrawing.add(path.progress(at: position)) }
        return ProjectionTransform(CGAffineTransform(translationX: path.value(at: position), y: 0))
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

/// Lo que ha pintado el relleno, para la prueba automática: que en pausa y con la ventana oculta no se
/// pinta nada, y que el corte pasa por dentro de las palabras. Solo apunta cuando cuenta `BodyCount`.
public enum LyricsDrawing {
    private struct Record {
        var count = 0
        var cuts: [Double] = []
    }

    private static let record = Mutex(Record())

    /// Veces que se ha movido el corte de una palabra desde el último `reset`.
    public static var count: Int { record.withLock(\.count) }
    /// Por dónde iba el corte en cada una, de 0 a 1 dentro de su palabra. Sin las que caían entre dos.
    public static var cuts: [Double] { record.withLock(\.cuts) }

    public static func reset() { record.withLock { $0 = Record() } }

    /// `cut`: por dónde va el corte de la palabra que se ha movido. Se calcula solo si se apunta: esto pasa
    /// por palabra y fotograma.
    static func add(_ cut: @autoclosure () -> Double) {
        #if !DEBUG
        guard BodyCount.countsInRelease else { return }
        #endif
        let cut = cut()
        record.withLock {
            $0.count += 1
            if cut > 0.001, cut < 0.999 { $0.cuts.append(cut) }
        }
    }
}
