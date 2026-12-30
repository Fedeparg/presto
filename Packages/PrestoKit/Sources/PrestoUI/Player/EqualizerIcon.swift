import AppKit
import SwiftUI

/// Tres barritas de «sonando», como las de Música en macOS: una animación fija, que no
/// reacciona al sonido.
///
/// Solo se mueven con Presto en primer plano y la ventana a la vista. Al pasar a segundo plano y al
/// pausar frenan durante un segundo hasta su posición de reposo, y al volver arrancan igual.
///
/// El sistema no trae este icono: ningún símbolo tiene tres barras que suban y bajen (`waveform`
/// tiene seis, y sus efectos cambian el color, no la altura). Las mueve Core Animation sin que la app
/// ejecute nada por fotograma. La comparación con SwiftUI, en `docs/fases/fase-8-reproductor.md`.
struct EqualizerIcon: NSViewRepresentable {
    let mark: TrackMark
    let color: Color

    @Environment(RootModel.self) private var root: RootModel?
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> EqualizerView { EqualizerView() }

    func updateNSView(_ view: EqualizerView, context: Context) {
        let isSeen = root.map { $0.isWindowVisible && !$0.isLyricsFullScreen } ?? true
        let isFront = root?.simulatedActivity ?? appearsActive
        // Core Animation necesita el de AppKit, que sigue al aspecto y al color de énfasis.
        view.configure(color: NSColor(color), motion: Self.motion(mark, isSeen: isSeen, isFront: isFront, reduceMotion: reduceMotion))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: EqualizerView, context: Context) -> CGSize? { EqualizerView.size }

    static func motion(_ mark: TrackMark, isSeen: Bool, isFront: Bool, reduceMotion: Bool) -> EqualizerView.Motion {
        // Lo que no se ve, y a quien no quiere movimiento, no se le frena: se para.
        if !isSeen || reduceMotion { return .stopped }
        guard isFront else { return .still }
        return switch mark {
        case .playing: .bouncing
        case .loading: .pulsing
        case .paused: .still
        }
    }
}

final class EqualizerView: NSView {
    enum Motion {
        /// Quietas ya.
        case stopped
        /// Quietas, frenando antes si se estaban moviendo.
        case still
        case pulsing, bouncing
    }

    static let size = CGSize(width: 14, height: 12)
    private static let barWidth: CGFloat = 3
    private static let scale = "transform.scale.y"

    private let bars = EqualizerMotion.heights.map { _ in CALayer() }
    private let now: () -> TimeInterval
    private var color = NSColor.controlAccentColor
    /// `nil` hasta la primera vez que se configura.
    private var motion: Motion?
    private(set) var heights = EqualizerMotion()

    init(now: @escaping () -> TimeInterval = CACurrentMediaTime) {
        self.now = now
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        let width = Self.barWidth, gap = (Self.size.width - width * CGFloat(bars.count)) / CGFloat(bars.count - 1)
        for (index, bar) in bars.enumerated() {
            bar.anchorPoint = CGPoint(x: 0.5, y: 0)
            bar.bounds = CGRect(x: 0, y: 0, width: width, height: Self.size.height)
            bar.position = CGPoint(x: width / 2 + CGFloat(index) * (width + gap), y: 0)
            bar.transform = CATransform3DMakeScale(1, EqualizerMotion.heights[index][0], 1)
            layer?.addSublayer(bar)
        }
        setAccessibilityElement(false)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(color: NSColor, motion: Motion) {
        if color != self.color || bars[0].backgroundColor == nil {
            self.color = color
            paint()
        }
        guard motion != self.motion else { return }
        let old = self.motion
        self.motion = motion
        switch motion {
        case .stopped: heights.stop()
        case .still, .pulsing: heights.brake(at: now())
        case .bouncing: old == nil ? heights.appear(at: now()) : heights.start(at: now())
        }
        moveBars()
        if (motion == .pulsing) != (old == .pulsing) { pulse(motion == .pulsing, isSmooth: motion != .stopped) }
    }

    override func viewDidChangeEffectiveAppearance() { paint() }

    /// Core Animation descarta las animaciones de una capa que sale de la ventana.
    override func viewDidMoveToWindow() {
        guard window != nil else { return }
        moveBars()
        if motion == .pulsing { pulse(true, isSmooth: true) }
    }

    private func paint() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance { bars.forEach { $0.backgroundColor = color.cgColor } }
        CATransaction.commit()
    }

    // MARK: Altura

    /// Le da a Core Animation lo que dice `heights`. La capa guarda siempre la altura de reposo: es la
    /// que queda al terminar el frenado, que por eso no salta al quitarse.
    private func moveBars() {
        for (index, bar) in bars.enumerated() {
            bar.removeAnimation(forKey: "dance")
            bar.removeAnimation(forKey: "ramp")
            switch heights.state {
            case .resting:
                break
            case .moving(let start, let from):
                let dance = CAKeyframeAnimation(keyPath: Self.scale)
                dance.values = EqualizerMotion.heights[index]
                dance.duration = EqualizerMotion.period(of: index)
                dance.repeatCount = .infinity
                // Entra al acabar la rampa, donde ella lo deja: como si hubiera salido a la mitad ya a
                // toda velocidad.
                let ramp = from == nil ? 0 : EqualizerMotion.rampDuration
                dance.beginTime = bar.convertTime(start + ramp, from: nil)
                dance.timeOffset = ramp / 2
                // Es un adorno pequeño: no merece que el sistema componga la pantalla a 120 Hz.
                dance.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
                bar.add(dance, forKey: "dance")
                // Las dos coinciden un momento y valen lo mismo: en el relevo no queda ningún hueco.
                if from != nil { self.ramp(bar, index, since: start, overlap: 0.1) }
            case .braking(let start, _, _):
                ramp(bar, index, since: start, overlap: 0)
            }
        }
    }

    /// El segundo que dura un cambio de velocidad, ya calculado.
    private func ramp(_ bar: CALayer, _ index: Int, since start: TimeInterval, overlap: TimeInterval) {
        let duration = EqualizerMotion.rampDuration + overlap, steps = 33
        // Ya ha pasado: la vista ha vuelto a una ventana.
        guard now() < start + duration else { return }
        let ramp = CAKeyframeAnimation(keyPath: Self.scale)
        ramp.values = (0...steps).map { heights.height(of: index, at: start + duration * Double($0) / Double(steps)) }
        ramp.duration = duration
        ramp.beginTime = bar.convertTime(start, from: nil)
        ramp.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        bar.add(ramp, forKey: "ramp")
    }

    // MARK: Cargando

    private func pulse(_ isOn: Bool, isSmooth: Bool) {
        for bar in bars {
            let opacity = bar.presentation()?.opacity ?? 1
            bar.removeAnimation(forKey: "pulse")
            if isOn {
                let pulse = CAKeyframeAnimation(keyPath: "opacity")
                pulse.values = [1, 0.3, 1]
                pulse.duration = 0.9
                pulse.repeatCount = .infinity
                pulse.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
                bar.add(pulse, forKey: "pulse")
            } else if isSmooth, opacity < 1 {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = opacity
                fade.toValue = 1
                fade.duration = 0.25
                bar.add(fade, forKey: "pulse")
            }
        }
    }
}
