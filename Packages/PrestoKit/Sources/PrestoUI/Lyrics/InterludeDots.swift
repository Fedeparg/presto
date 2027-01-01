import AppKit
import SwiftUI

/// Cómo están los tres puntos de una pausa instrumental en cada segundo de la canción, como en Música: se encienden uno
/// detrás de otro, cada uno en un tercio, y justo antes del verso siguiente crecen un poco y se encogen hasta irse.
struct InterludeTimeline: Equatable {
    /// La pausa entera, en segundos de canción.
    let gap: ClosedRange<TimeInterval>

    /// Lo que dura el final, y qué parte de él crecen. En una pausa corta no pasa de la cuarta parte.
    static let exitLength: TimeInterval = 0.75
    static let growth = 0.55
    static let largest = 1.22
    static let smallest = 0.4

    /// - Parameter gap: en milisegundos, como los da `Lyrics.Moment`.
    init(_ gap: Range<Int>) { self.gap = TimeInterval(gap.lowerBound) / 1000...TimeInterval(gap.upperBound) / 1000 }

    private var length: TimeInterval { gap.upperBound - gap.lowerBound }

    /// Cuándo empieza el final, con los tres ya encendidos.
    var exit: TimeInterval { gap.upperBound - min(Self.exitLength, length / 4) }
    /// Cuándo son más grandes.
    var peak: TimeInterval { exit + (gap.upperBound - exit) * Self.growth }

    /// El tercio en el que se enciende cada uno.
    func lighting(_ dot: Int) -> ClosedRange<TimeInterval> {
        let third = (exit - gap.lowerBound) / 3
        return gap.lowerBound + third * Double(dot)...gap.lowerBound + third * Double(dot + 1)
    }

    enum Phase { case before, during, after }

    func phase(at position: TimeInterval) -> Phase {
        position < gap.lowerBound ? .before : position < gap.upperBound ? .during : .after
    }
}

/// Tres puntos mientras no canta nadie.
///
/// Solo se evalúa al empezar y acabar la pausa, y al reproducir, pausar o saltar: lo de en medio lo lleva el servidor de
/// ventanas, con el reloj de la canción.
struct InterludeDots: View {
    let line: Int
    let gap: Range<Int>
    let follower: LyricsFollower
    let size: CGFloat

    @LyricsEffectsReader private var effects
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let look = InterludeDotsView.Look(size: size, isDark: colorScheme == .dark, dimmed: effects.dimmed, isScaled: effects.isAnimated)
        Dots(timeline: InterludeTimeline(gap), look: look, clock: follower.playhead, isActive: follower.interlude == line, now: follower.now)
            .frame(width: look.width, height: size)
            .accessibilityHidden(true)
    }

    private struct Dots: NSViewRepresentable {
        let timeline: InterludeTimeline
        let look: InterludeDotsView.Look
        let clock: PlaybackClock
        /// Cambia al empezar y al acabar la pausa, que es cuando hay que volver a mirar.
        let isActive: Bool
        let now: () -> Date

        func makeNSView(context: Context) -> InterludeDotsView { InterludeDotsView() }
        func updateNSView(_ view: InterludeDotsView, context: Context) { view.show(timeline, look: look, clock: clock, now: now) }
    }
}

final class InterludeDotsView: NSView {
    struct Look: Equatable {
        var size: CGFloat
        var isDark: Bool
        /// Cuánto se ven antes de encenderse.
        var dimmed: Double
        /// Al final crecen y se encogen. Con «Reducir movimiento», solo se funden.
        var isScaled: Bool

        var pitch: CGFloat { size * 1.8 }
        var width: CGFloat { pitch * 2 + size }
    }

    /// Los tres juntos. Su tiempo es el de la canción: lo de dentro se pone una vez, y pausar o saltar solo mueve su reloj.
    let group = CALayer()
    let dots = [CALayer(), CALayer(), CALayer()]
    /// El segundo 0 de la canción en el reloj de `group`: para Core Animation, empezar en el 0 es empezar ahora.
    static let origin: TimeInterval = 1
    private var shown: (timeline: InterludeTimeline, look: Look, phase: InterludeTimeline.Phase)?
    private var clock: PlaybackClock?
    private var now: () -> Date = { .now }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(group)
        for dot in dots { group.addSublayer(dot) }
        setAccessibilityElement(false)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        withoutActions { group.position = CGPoint(x: bounds.midX, y: bounds.midY) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, let shown else { return }
        // Fuera de la ventana, el sistema le quita las animaciones; y hasta estar en su sitio, la hora del servidor no se
        // puede pasar a la suya.
        withoutActions {
            animate(shown.timeline, shown.look, shown.phase)
            setTime()
        }
    }

    func show(_ timeline: InterludeTimeline, look: Look, clock: PlaybackClock, now: @escaping () -> Date) {
        (self.clock, self.now) = (clock, now)
        let phase = timeline.phase(at: clock.elapsed(at: now()))
        withoutActions {
            if let shown, shown.timeline == timeline, shown.look == look, shown.phase == .during, phase == .after {
                // Las animaciones ya los han dejado sin ver: quitarlas ahora los enseñaría un momento.
                self.shown?.phase = .after
            } else if shown.map({ $0 != (timeline, look, phase) }) ?? true {
                shown = (timeline, look, phase)
                draw(look)
                animate(timeline, look, phase)
            }
            setTime()
        }
    }

    private func setTime() {
        guard let clock, let parent = group.superlayer else { return }
        group.speed = clock.isRunning ? 1 : 0
        group.beginTime = parent.convertTime(CACurrentMediaTime(), from: nil)
        group.timeOffset = Self.origin + clock.elapsed(at: now())
    }

    private func draw(_ look: Look) {
        group.bounds = CGRect(x: 0, y: 0, width: look.width, height: look.size)
        for (index, dot) in dots.enumerated() {
            dot.frame = CGRect(x: look.pitch * CGFloat(index), y: 0, width: look.size, height: look.size)
            dot.cornerRadius = look.size / 2
            dot.backgroundColor = look.isDark ? .white : .black
        }
    }

    /// Las animaciones solo están durante la pausa. Antes se ven apagados, y después ya se han ido.
    private func animate(_ timeline: InterludeTimeline, _ look: Look, _ phase: InterludeTimeline.Phase) {
        for layer in [group] + dots { layer.removeAllAnimations() }
        // Durante la pausa mandan las animaciones, que acaban sin que se vean.
        group.opacity = phase == .before ? 1 : 0
        for dot in dots { dot.opacity = Float(look.dimmed) }
        guard phase == .during else { return }
        for (index, dot) in dots.enumerated() {
            let time = timeline.lighting(index)
            add("opacity", [look.dimmed, 1], from: time.lowerBound, to: time.upperBound, curves: [.linear], isSlow: true, on: dot)
        }
        let end = timeline.gap.upperBound
        // Se funden mientras se encogen, y no antes.
        let turn = NSNumber(value: InterludeTimeline.growth)
        add("opacity", [1, 1, 0], keyTimes: [0, turn, 1], from: timeline.exit, to: end, curves: [.linear, .easeIn], on: group)
        guard look.isScaled else { return }
        add("transform.scale", [1, InterludeTimeline.largest, InterludeTimeline.smallest], keyTimes: [0, turn, 1], from: timeline.exit, to: end, curves: [.easeInEaseOut, .easeIn], on: group)
    }

    private func add(_ path: String, _ values: [Double], keyTimes: [NSNumber]? = nil, from start: TimeInterval, to end: TimeInterval, curves: [CAMediaTimingFunctionName], isSlow: Bool = false, on layer: CALayer) {
        let animation = CAKeyframeAnimation(keyPath: path)
        animation.values = values
        animation.keyTimes = keyTimes
        animation.timingFunctions = curves.map(CAMediaTimingFunction.init)
        animation.beginTime = Self.origin + start
        animation.duration = end - start
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        // Encenderse dura segundos: a pocos fotogramas se ve igual, y el servidor no trabaja para nada.
        animation.preferredFrameRateRange = isSlow ? CAFrameRateRange(minimum: 10, maximum: 30, preferred: 15) : CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        layer.add(animation, forKey: path)
    }
}
