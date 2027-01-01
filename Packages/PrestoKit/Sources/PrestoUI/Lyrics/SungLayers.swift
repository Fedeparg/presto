import AppKit
import SwiftUI

/// La línea que suena con lo cantado encendido. El texto se pinta una vez; lo que avanza son las máscaras, y las mueve el
/// servidor de ventanas con una animación por palabra que dura hasta el final de la línea.
///
/// Con SwiftUI cada paso del corte era un envío: unos 40 por segundo mientras se canta, y el hilo principal los espera.
struct SungPicture: NSViewRepresentable {
    let text: String
    let layout: SungLayout
    let run: SungRun
    let look: SungLook
    let now: () -> Date

    func makeNSView(context: Context) -> SungPictureView { SungPictureView() }

    func updateNSView(_ view: SungPictureView, context: Context) {
        view.show(text, layout: layout, run: run, look: look, environment: context.environment, now: now())
    }
}

final class SungPictureView: NSView {
    /// Lo que se mueve: una capa y por dónde va según la posición de la canción.
    private struct Mover {
        let layer: CALayer
        let path: SungPath
        var isWord = false
        /// La que se ha pedido. En una ventana que no se ve, Core Animation no la guarda en la capa.
        var animation: CAKeyframeAnimation?
    }

    private struct Shown: Equatable {
        var text: String
        var spans: [SungLayout.Span]
        var lines: [SungLayout.Line]
        var run: SungRun
        var look: SungLook
        var scheme: ColorScheme
    }

    private var shown: Shown?
    private var movers: [Mover] = []
    private var run: SungRun?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ text: String, layout: SungLayout, run: SungRun, look: SungLook, environment: EnvironmentValues, now: Date) {
        let new = Shown(text: text, spans: layout.spans, lines: layout.lines, run: run, look: look, scheme: environment.colorScheme)
        guard new != shown else { return }
        shown = new
        self.run = run
        subviews.forEach { $0.removeFromSuperview() }
        movers = []
        let label = Text(verbatim: text)
        if look.isGlowing { addGlow(label, layout: layout, look: look, environment: environment) }
        // Tenue en lo que falta y opaca en lo cantado, en una sola pasada: dos textos uno encima de otro saldrían más
        // brillantes que una línea encendida.
        let base = CALayer()
        base.backgroundColor = CGColor(gray: 1, alpha: look.dimmed)
        // Con las medidas del texto, no con las de la vista: al crearla aún mide cero.
        base.frame = layout.lines.reduce(CGRect.null) { $0.union($1.bounds) }.insetBy(dx: -look.size, dy: -look.size)
        add(label, environment: environment, mask: curtains(layout, look: look), behind: base)
        if look.isUnderlined {
            let lines = ZStack(alignment: .topLeading) {
                label.hidden()
                ForEach(layout.spans.indices, id: \.self) { index in
                    let span = layout.spans[index]
                    Rectangle().frame(width: span.maxX - span.minX, height: max(1, look.size / 16))
                        .offset(x: span.minX, y: layout.lines[span.line].baseline + look.size * 0.12)
                }
            }
            add(lines, environment: environment, mask: curtains(layout, look: look))
        }
        move(now: now)
    }

    override func layout() {
        super.layout()
        for view in subviews where view.frame != bounds { view.frame = bounds }
    }

    private func add(_ content: some View, environment: EnvironmentValues, mask: CALayer, behind: CALayer? = nil) {
        // Sobre el cristal del panel el texto va a plena tinta, y aquí dentro, en otra vista, se quedaba en el 85 %: el verso
        // que suena salía más apagado que los demás.
        let ink: AnyShapeStyle = environment.isLyricsPanel ? AnyShapeStyle(environment.colorScheme == .dark ? Color.white : .black) : AnyShapeStyle(.primary)
        let host = NSHostingView(rootView: content.foregroundStyle(ink).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).environment(\.self, environment).accessibilityHidden(true))
        host.sizingOptions = []
        host.wantsLayer = true
        host.frame = bounds
        addSubview(host)
        // Las medidas de `SungLayout` cuentan hacia abajo, como las de la vista.
        let container = CALayer()
        container.addSublayer(mask)
        if let behind { container.insertSublayer(behind, at: 0) }
        host.layer?.mask = container
    }

    /// Una cortina por palabra y renglón, del ancho de la palabra: el corte va por dentro.
    private func curtains(_ layout: SungLayout, look: SungLook) -> CALayer {
        let all = CALayer(), margin = look.size * 0.1
        for span in layout.spans {
            let area = layout.area(of: span, margin: margin, height: look.size), width = area.width + look.softness
            let window = CALayer(), curtain = CAGradientLayer()
            window.frame = area
            window.masksToBounds = true
            curtain.anchorPoint = .zero
            curtain.bounds = CGRect(x: 0, y: 0, width: width, height: area.height)
            curtain.colors = [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0)]
            curtain.locations = [0, NSNumber(value: 1 - look.softness / width), 1]
            Self.direct(curtain, isRightToLeft: span.isRightToLeft)
            window.addSublayer(curtain)
            all.addSublayer(window)
            movers.append(Mover(layer: curtain, path: layout.curtain(of: span, in: area, margin: margin), isWord: true))
        }
        return all
    }

    /// Una copia desenfocada de lo cantado, por debajo: fuerte junto al corte y suave en lo de antes.
    /// Por renglones, para que lo que falta del siguiente no brille en el de encima.
    private func addGlow(_ label: Text, layout: SungLayout, look: SungLook, environment: EnvironmentValues) {
        let radius = look.glowRadius, trail = look.size * LyricsTuning.glowTrail
        for (index, line) in layout.lines.enumerated() {
            let length = line.bounds.width + 6 * radius, width = length + trail + look.softness
            let strip = CAGradientLayer()
            strip.anchorPoint = .zero
            strip.bounds = CGRect(x: 0, y: 0, width: width, height: line.bounds.height + 6 * radius)
            strip.position.y = line.bounds.minY - 3 * radius
            let behind = CGColor(gray: 1, alpha: LyricsTuning.glowBehind)
            strip.colors = [behind, behind, CGColor(gray: 1, alpha: LyricsTuning.glowAtCut), CGColor(gray: 1, alpha: 0)]
            strip.locations = [0, NSNumber(value: length / width), NSNumber(value: (length + trail) / width), 1]
            Self.direct(strip, isRightToLeft: line.isRightToLeft)
            let glow = label
                .mask(alignment: .topLeading) {
                    Rectangle().frame(width: line.bounds.width + look.size, height: line.bounds.height)
                        .offset(x: line.bounds.minX - look.size / 2, y: line.bounds.minY)
                }
                .blur(radius: radius)
            add(glow, environment: environment, mask: strip)
            movers.append(Mover(layer: strip, path: layout.halo(ofLine: index, stripWidth: width, margin: 3 * radius)))
        }
    }

    private static func direct(_ layer: CAGradientLayer, isRightToLeft: Bool) {
        layer.startPoint = CGPoint(x: isRightToLeft ? 1 : 0, y: 0.5)
        layer.endPoint = CGPoint(x: isRightToLeft ? 0 : 1, y: 0.5)
    }

    /// Un envío: la posición final y, si la canción suena, cómo se llega a ella.
    private func move(now: Date) {
        guard let run else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let remaining = run.remaining(at: now)
        for (index, mover) in movers.enumerated() {
            mover.layer.position.x = mover.path.value(at: remaining > 0 ? run.to : run.position(at: now))
            guard remaining > 0, let animation = mover.path.animation(from: run.position(at: now), to: run.to, duration: remaining) else { continue }
            mover.layer.add(animation, forKey: "presto.canto")
            movers[index].animation = animation
        }
    }

    /// Por dónde va el corte de cada palabra que se está cantando, de 0 a 1, según lo que hay en pantalla. Para las pruebas.
    var cuts: [Double] {
        movers.filter(\.isWord).compactMap { mover in
            guard let first = mover.path.stops.first?.value, let last = mover.path.stops.last?.value, first != last else { return nil }
            let cut = Double(((mover.layer.presentation() ?? mover.layer).position.x - first) / (last - first))
            return cut > 0.001 && cut < 0.999 ? cut : nil
        }
    }

    /// Dónde se ha puesto cada máscara y con qué animación llega, para las pruebas.
    var moves: [(x: CGFloat, animation: CAKeyframeAnimation?)] { movers.map { ($0.layer.position.x, $0.animation) } }

    /// Si hay algo avanzando.
    var isMoving: Bool { movers.contains { $0.layer.animation(forKey: "presto.canto") != nil } }
}

/// Por dónde va el relleno, para la prueba automática: que pasa por dentro de las palabras, y que en pausa y con la ventana
/// oculta no avanza nada.
@MainActor
public enum LyricsDrawing {
    private static var pictures: [SungPictureView] {
        func find(_ view: NSView) -> [SungPictureView] { view.subviews.flatMap { ($0 as? SungPictureView).map { [$0] } ?? find($0) } }
        return NSApp.windows.flatMap { $0.contentView.map(find) ?? [] }
    }

    /// El corte de cada palabra que se está cantando, de 0 a 1.
    public static var cuts: [Double] { pictures.flatMap(\.cuts) }
    public static var isMoving: Bool { pictures.contains(where: \.isMoving) }
}

extension SungPath {
    /// El trozo del recorrido entre dos posiciones de la canción, a ritmo constante. `nil` si en él no se mueve.
    func animation(from: Double, to: Double, duration: TimeInterval) -> CAKeyframeAnimation? {
        guard to > from, duration > 0 else { return nil }
        let inside = stops.filter { $0.time > from && $0.time < to }
        let values = [value(at: from)] + inside.map(\.value) + [value(at: to)]
        guard Set(values).count > 1 else { return nil }
        let animation = CAKeyframeAnimation(keyPath: "position.x")
        animation.values = values
        animation.keyTimes = ([0] + inside.map { ($0.time - from) / (to - from) } + [1]).map { NSNumber(value: $0) }
        animation.calculationMode = .linear
        animation.duration = duration
        // Con el borde suave no se distingue de 120.
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        return animation
    }
}
