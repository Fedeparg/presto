import AppKit
import SwiftUI

// Lo que se mueve al pulsar un botón de la cápsula lo lleva Core Animation, en el servidor de ventanas: a la app le cuesta un
// pintado. Con una animación de SwiftUI es uno por fotograma, justo mientras la orden de sonar espera al hilo principal
// (`docs/fases/fase-10-hilo-principal.md`).

/// Un círculo oscuro detrás del botón mientras se aprieta, como en la barra de Música.
struct PressedCircleStyle: ButtonStyle {
    let side: CGFloat

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // Lo mismo que hace `.plain`.
            .opacity(isEnabled ? 1 : 0.5)
            .background {
                PressedCircle(isPressed: configuration.isPressed, color: NSColor.black.withAlphaComponent(colorScheme == .dark ? 0.35 : 0.12))
                    .frame(width: side, height: side)
            }
    }
}

private struct PressedCircle: NSViewRepresentable {
    let isPressed: Bool
    let color: NSColor

    func makeNSView(context: Context) -> PressedCircleView { PressedCircleView() }
    func updateNSView(_ view: PressedCircleView, context: Context) { view.show(isPressed, color: color) }
}

final class PressedCircleView: NSView {
    private static let fadeIn: TimeInterval = 0.07
    private static let fadeOut: TimeInterval = 0.12

    private let circle = CALayer()
    private var pressed: TimeInterval = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        circle.opacity = 0
        layer?.addSublayer(circle)
        setAccessibilityElement(false)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        withoutActions {
            circle.frame = bounds
            circle.cornerRadius = bounds.width / 2
        }
    }

    func show(_ isPressed: Bool, color: NSColor) {
        let opacity: Float = isPressed ? 1 : 0
        withoutActions { circle.backgroundColor = color.cgColor }
        guard circle.opacity != opacity else { return }
        let now = CACurrentMediaTime()
        // Un toque en el trackpad aprieta y suelta casi a la vez: el círculo acaba de entrar antes de irse.
        let missing = isPressed ? 0 : max(0, Self.fadeIn - (now - pressed))
        if isPressed { pressed = now }
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        let from = circle.presentation()?.opacity ?? circle.opacity
        fade.duration = isPressed ? Self.fadeIn : missing + Self.fadeOut
        fade.values = missing > 0 ? [from, 1, 0] : [from, opacity]
        if missing > 0 { fade.keyTimes = [0, NSNumber(value: missing / fade.duration), 1] }
        withoutActions { circle.opacity = opacity }
        circle.removeAllAnimations()
        if !UIAutomation.disablesAnimations { circle.add(fade, forKey: "opacity") }
    }
}

/// El símbolo de «anterior», «reproducir» y «siguiente». Solo se mueve si lo ha pulsado alguien: si cambia por otra cosa, de
/// golpe.
struct TransportSymbol: NSViewRepresentable {
    let name: String
    let size: CGFloat
    /// Hacia dónde avanzan las flechas. `nil`, las que no avanzan.
    var slide: SkipDirection?
    /// Las veces que se ha pulsado.
    let presses: Int

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> TransportSymbolView { TransportSymbolView() }

    func updateNSView(_ view: TransportSymbolView, context: Context) {
        view.show(name, size: size, color: colorScheme == .dark ? .white : .black, slide: slide, presses: presses, isStill: reduceMotion || UIAutomation.disablesAnimations)
    }
}

enum SkipDirection {
    case forward, backward
}

final class TransportSymbolView: NSView {
    /// Lo que se espera a que cambie el símbolo después de pulsarlo.
    private static let patience: TimeInterval = 0.4
    /// De una flecha a la otra, en anchos del símbolo. Medido sobre él.
    private static let step: CGFloat = 0.45
    private static let slideDuration: TimeInterval = 0.3

    /// El símbolo quieto: todo lo demás solo se ve mientras dura el movimiento.
    private let symbol = CALayer()
    /// El símbolo anterior, que se encoge.
    private let old = CALayer()
    /// La flecha que nace, la que avanza y la que se va.
    private let arrows = [CALayer(), CALayer(), CALayer()]

    private var name = ""
    private var size: CGFloat = 0
    private var color = NSColor.black
    private var presses: Int?
    private var lastPress: TimeInterval = -.infinity

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for layer in arrows + [old] { layer.opacity = 0 }
        for layer in [old, symbol] + arrows { self.layer?.addSublayer(layer) }
        setAccessibilityElement(false)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Si algo se está moviendo.
    var isMoving: Bool { ([symbol, old] + arrows).contains { $0.animationKeys()?.isEmpty == false } }

    func show(_ name: String, size: CGFloat, color: NSColor, slide: SkipDirection?, presses: Int, isStill: Bool) {
        let isPressed = self.presses.map { $0 != presses } ?? false
        self.presses = presses
        let now = CACurrentMediaTime()
        if isPressed { lastPress = now }
        let isNew = name != self.name
        if isNew || size != self.size || color != self.color {
            withoutActions {
                old.contents = symbol.contents
                old.bounds = symbol.bounds
            }
            (self.name, self.size, self.color) = (name, size, color)
            draw()
        }
        guard !isStill, window != nil else { return }
        if let slide {
            if isPressed { move(slide) }
        } else if isNew, now - lastPress < Self.patience {
            replace()
        } else if isNew {
            stop()
        }
    }

    override func layout() {
        super.layout()
        place()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        draw()
    }

    // MARK: Dibujo

    private func draw() {
        let scale = window?.backingScaleFactor ?? 2
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: .medium)) else { return }
        // A píxeles enteros, para que no se emborrone.
        let pixels = CGSize(width: (image.size.width * scale).rounded(.up), height: (image.size.height * scale).rounded(.up))
        guard let context = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let rect = CGRect(origin: .zero, size: image.size)
        image.draw(in: rect)
        color.set()
        rect.fill(using: .sourceAtop)
        NSGraphicsContext.restoreGraphicsState()
        let drawn = context.makeImage()
        withoutActions {
            for layer in [symbol] + arrows {
                layer.contents = drawn
                layer.contentsScale = scale
                layer.bounds = CGRect(x: 0, y: 0, width: pixels.width / scale, height: pixels.height / scale)
            }
            old.contentsScale = scale
        }
        place()
    }

    private func place() {
        let scale = window?.backingScaleFactor ?? 2
        withoutActions {
            for layer in [symbol, old] + arrows {
                let size = layer.bounds.size
                let x = ((bounds.width - size.width) / 2 * scale).rounded(.up) / scale, y = ((bounds.height - size.height) / 2 * scale).rounded() / scale
                layer.position = CGPoint(x: x + size.width / 2, y: y + size.height / 2)
            }
        }
    }

    // MARK: Movimiento

    private func stop() { ([symbol, old] + arrows).forEach { $0.removeAllAnimations() } }

    /// El de antes encoge y el nuevo crece, con un rebote pequeño.
    private func replace() {
        stop()
        let out = 0.1, now = symbol.convertTime(CACurrentMediaTime(), from: nil)
        add("transform.scale", from: 1, to: 0.3, for: out, curve: .easeIn, on: old)
        add("opacity", from: 1, to: 0, for: out, curve: .easeIn, on: old)
        let grow = CASpringAnimation(perceptualDuration: 0.2, bounce: 0.25)
        grow.keyPath = "transform.scale"
        grow.fromValue = 0.3
        grow.toValue = 1
        grow.duration = 0.3
        let appear = CABasicAnimation(keyPath: "opacity")
        appear.fromValue = 0
        appear.toValue = 1
        appear.duration = 0.05
        for animation in [grow, appear] {
            animation.beginTime = now + out * 0.8
            animation.fillMode = .backwards
            add(animation, to: symbol)
        }
    }

    /// Las dos flechas avanzan una posición: la de delante se va, la otra ocupa su sitio y detrás nace una. Ningún efecto de
    /// símbolo del sistema hace eso.
    private func move(_ direction: SkipDirection) {
        stop()
        let isForward = direction == .forward
        let back = CGRect(x: isForward ? 0 : 0.5, y: 0, width: 0.5, height: 1), front = CGRect(x: isForward ? 0.5 : 0, y: 0, width: 0.5, height: 1)
        let size = symbol.bounds.size
        // Cada una es medio símbolo, puesto en su mitad.
        for (arrow, half) in zip(arrows, [back, back, front]) {
            withoutActions {
                arrow.contentsRect = half
                arrow.bounds.size.width = size.width / 2
                arrow.position = CGPoint(x: symbol.frame.minX + size.width * half.midX, y: symbol.position.y)
            }
        }
        let time = Self.slideDuration
        add("opacity", from: 0, to: 0, for: time, on: symbol)
        add("opacity", from: 0, to: 1, for: time, on: arrows[0])
        add("transform.scale", from: 0.01, to: 1, for: time, on: arrows[0])
        add("opacity", from: 1, to: 1, for: time, on: arrows[1])
        add("transform.translation.x", from: 0, to: size.width * Self.step * (isForward ? 1 : -1), for: time, on: arrows[1])
        add("opacity", from: 1, to: 0, for: time, on: arrows[2])
        add("transform.scale", from: 1, to: 0.01, for: time, on: arrows[2])
    }

    private func add(_ path: String, from: CGFloat, to: CGFloat, for duration: TimeInterval, curve: CAMediaTimingFunctionName = .easeOut, on layer: CALayer) {
        let animation = CABasicAnimation(keyPath: path)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: curve)
        add(animation, to: layer)
    }

    private func add(_ animation: CAPropertyAnimation, to layer: CALayer) {
        // A la frecuencia de la pantalla.
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        layer.add(animation, forKey: animation.keyPath)
    }
}

@MainActor private func withoutActions(_ change: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    change()
    CATransaction.commit()
}
