import AppKit
import SwiftUI

/// Tres barritas de «sonando», como las de Música en macOS: una animación fija, que no
/// reacciona al sonido.
///
/// El sistema no trae este icono: ningún símbolo tiene tres barras que suban y bajen (`waveform`
/// tiene seis, y sus efectos cambian el color, no la altura). Las anima el compositor con Core
/// Animation, sin que la app ejecute nada por fotograma: 0,1 ms de procesador por segundo.
/// Cualquier animación continua de SwiftUI, incluido `symbolEffect`, cuesta entre 25 y 180.
/// Las cifras, en `docs/fases/fase-8-reproductor.md`.
struct EqualizerIcon: NSViewRepresentable {
    let mark: TrackMark
    let color: NSColor

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> EqualizerView { EqualizerView() }

    func updateNSView(_ view: EqualizerView, context: Context) {
        view.configure(color: color, motion: reduceMotion ? .still : mark == .playing ? .bouncing : mark == .loading ? .pulsing : .still)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: EqualizerView, context: Context) -> CGSize? { EqualizerView.size }
}

final class EqualizerView: NSView {
    enum Motion { case still, pulsing, bouncing }

    static let size = CGSize(width: 14, height: 12)
    private static let barWidth: CGFloat = 3
    /// Altura de cada barra a lo largo de un ciclo. El primer valor es el que se ve en reposo.
    private static let heights: [[CGFloat]] = [
        [0.45, 0.9, 0.3, 0.7, 0.45], [0.9, 0.4, 0.75, 0.25, 0.9], [0.6, 0.95, 0.35, 1, 0.6],
    ]

    private let bars = heights.map { _ in CALayer() }
    private var color = NSColor.controlAccentColor
    private var motion = Motion.still

    override init(frame: NSRect) {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        let width = Self.barWidth, gap = (Self.size.width - width * CGFloat(bars.count)) / CGFloat(bars.count - 1)
        for (index, bar) in bars.enumerated() {
            bar.anchorPoint = CGPoint(x: 0.5, y: 0)
            bar.bounds = CGRect(x: 0, y: 0, width: width, height: Self.size.height)
            bar.position = CGPoint(x: width / 2 + CGFloat(index) * (width + gap), y: 0)
            bar.transform = CATransform3DMakeScale(1, Self.heights[index][0], 1)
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
        if motion != self.motion {
            self.motion = motion
            animate()
        }
    }

    override func viewDidChangeEffectiveAppearance() { paint() }

    /// Core Animation descarta las animaciones de una capa que sale de la ventana.
    override func viewDidMoveToWindow() { if window != nil { animate() } }

    private func paint() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance { bars.forEach { $0.backgroundColor = color.cgColor } }
        CATransaction.commit()
    }

    private func animate() {
        for (index, bar) in bars.enumerated() {
            bar.removeAllAnimations()
            guard motion != .still else { continue }
            let animation: CAKeyframeAnimation
            if motion == .bouncing {
                animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
                animation.values = Self.heights[index]
                animation.duration = 1.1 + Double(index) * 0.17
            } else {
                animation = CAKeyframeAnimation(keyPath: "opacity")
                animation.values = [1, 0.3, 1]
                animation.duration = 0.9
            }
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            // Es un adorno pequeño: no merece que el sistema componga la pantalla a 120 Hz.
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 20)
            bar.add(animation, forKey: "motion")
        }
    }
}
