import AppKit
import Observation
import SwiftUI

/// Cómo entra y sale «Ahora suena»: sube desde el borde de abajo de la ventana hasta cubrirla, y baja por donde vino.
///
/// Todo se coloca una sola vez, donde va a quedar, y el servidor de ventanas mueve la capa entera: ver `PanelMotion`. Mientras
/// se mueve, lo de debajo sigue como estaba, con su barra de herramientas; lo que cambia al quedar tapado (botones de la
/// página que se quitan, controles que se apagan) cambia cuando ya no se ve, y al cerrar vuelve antes de destaparse.
@MainActor
@Observable
final class NowPlayingMotion {
    enum Stage { case closed, rising, open, falling }

    /// Se avisa con ella ya puesta. `@Observable` avisa antes, y SwiftUI, si tiene otra transacción pendiente, repinta en ese
    /// momento: lo de debajo se quedaba con la etapa anterior.
    private(set) var stage: Stage {
        get {
            access(keyPath: \.stage)
            return current
        }
        set {
            current = newValue
            withMutation(keyPath: \.stage) {}
        }
    }
    @ObservationIgnored private var current = Stage.closed

    /// Existe, aunque se esté yendo.
    var isMounted: Bool { stage != .closed }
    var isMoving: Bool { stage == .rising || stage == .falling }
    /// Tapa la ventana entera: nada de lo de debajo se ve.
    var covers: Bool { stage == .open }
    /// Hay que quitar de la barra de herramientas lo de la página. Lo normal es esconderla entera: volver a montarla retrasa
    /// el cierre, y el sistema enseña los botones creciendo.
    var removesPageButtons: Bool { covers && !isToolbarHidden }
    private var isToolbarHidden = false
    @ObservationIgnored private weak var hiddenToolbar: NSView?

    @ObservationIgnored fileprivate(set) weak var window: NSWindow?
    @ObservationIgnored fileprivate(set) weak var sheet: NSView?
    @ObservationIgnored fileprivate let end = CommitLayer()
    /// Ha acabado de irse.
    @ObservationIgnored var closed: () -> Void = {}
    /// Lo que se está moviendo. Se sabe siempre por dónde va sin preguntárselo al servidor.
    @ObservationIgnored private(set) var travel: SheetTravel?
    @ObservationIgnored private var pending: Pending?
    /// Las órdenes dadas: lo que se dejó para el final de una anterior ya no vale.
    @ObservationIgnored private var orders = 0

    private enum Pending { case slide, fade }

    // MARK: Para las pruebas

    @ObservationIgnored var clock: () -> TimeInterval = CACurrentMediaTime
    @ObservationIgnored var later: (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, action in
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            action()
        }
    }
    /// Las ventanas de las pruebas no se enseñan.
    @ObservationIgnored var movesUnseen = false

    init() { end.action = { [weak self] in self?.commit() } }

    private var canAnimate: Bool { window != nil && (movesUnseen || window?.isVisible == true && !UIAutomation.disablesAnimations) }

    /// Abre o cierra. A medio camino, vuelve desde donde esté.
    ///
    /// - Parameter change: lo que cambia a la vez en el modelo de la ventana.
    func show(_ isShown: Bool, reducesMotion: Bool, _ change: () -> Void) {
        orders += 1
        let slides = canAnimate && !reducesMotion
        pending = slides ? .slide : canAnimate ? .fade : nil
        if !slides { travel = nil }
        instantly {
            stage = isShown ? slides ? .rising : .open : slides ? .falling : .closed
            hideToolbar(covers)
            change()
        }
        if !isShown, !slides { closed() }
        if pending != nil { end.setNeedsDisplay() } else { stopAnimating() }
    }

    /// Se ha cerrado la ventana.
    func reset() {
        orders += 1
        (stage, travel, pending) = (.closed, nil, nil)
        hideToolbar(false)
        stopAnimating()
    }

    private func instantly(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    /// Lo de esta vuelta ya está colocado y aún no se ha entregado. Las pruebas, con la ventana sin enseñar, lo dicen ellas.
    func commit() {
        defer { pending = nil }
        switch pending {
        case nil: break
        case .fade:
            stopAnimating()
            if let layer = window?.contentView?.superview?.layer { Self.fade(layer) }
        case .slide: slide()
        }
    }

    private func slide() {
        let now = clock(), isOpening = stage == .rising
        let end = isOpening ? 0.0 : 1
        let travel = self.travel?.turned(to: end, at: now) ?? SheetTravel(from: 1 - end, to: end, start: now)
        self.travel = travel
        animate(travel)
        let order = orders
        later(travel.duration) { [weak self] in
            guard let self, orders == order else { return }
            finish()
        }
    }

    /// Dónde se ve ahora algo de la hoja, en coordenadas de la ventana.
    func shown(_ place: CGRect) -> CGRect {
        let position = travel?.position(at: clock()) ?? (stage == .open ? 0 : 1)
        return place.offsetBy(dx: 0, dy: -position * (sheet?.bounds.height ?? 0))
    }

    private func finish() {
        travel = nil
        let isOpen = stage == .rising
        instantly {
            stage = isOpen ? .open : .closed
            hideToolbar(isOpen)
        }
        guard !isOpen else { return }
        stopAnimating()
        closed()
    }

    // MARK: Capas

    static let key = "presto.ahoraSuena"

    private func animate(_ travel: SheetTravel) {
        guard let sheet, let layer = sheet.layer else { return }
        let height = sheet.bounds.height
        let down: CGFloat = layer.superlayer?.contentsAreFlipped() == true ? height : -height
        layer.add(travel.animation("transform.translation.y") { down * $0 }, forKey: Self.key)
        clipToolbar(travel, height: height)
    }

    /// Los botones de la página están en la barra de título, por encima de todo lo demás: se recortan por donde va el borde
    /// de la hoja, como si pasara por delante.
    private func clipToolbar(_ travel: SheetTravel, height: CGFloat) {
        guard let toolbar, let layer = toolbar.layer, let titlebar = toolbar.superview else { return }
        let bounds = toolbar.bounds
        /// Lo que se ve de la barra con la hoja en una posición.
        func shown(_ position: Double) -> CGRect {
            let visible = min(max(position * height, 0), bounds.height)
            return CGRect(x: bounds.minX, y: toolbar.isFlipped ? bounds.minY : bounds.maxY - visible, width: bounds.width, height: visible)
        }
        let anchor = layer.anchorPoint
        layer.add(travel.animation("bounds") { toolbar.convertToLayer(shown($0)) }, forKey: Self.key + ".bounds")
        layer.add(travel.animation("position") {
            let place = titlebar.convertToLayer(toolbar.convert(shown($0), to: titlebar))
            return CGPoint(x: place.minX + anchor.x * place.width, y: place.minY + anchor.y * place.height)
        }, forKey: Self.key + ".position")
        // De golpe, sin problema: entera, no recorta nada. Como animación, el servidor no le hace caso.
        toolbar.clipsToBounds = true
    }

    /// La barra, y el hueco que le deja el panel. Escondida no se ve, ni la alcanzan el ratón, el teclado o VoiceOver.
    private func hideToolbar(_ isHidden: Bool) {
        if isHidden { hiddenToolbar = toolbar }
        hiddenToolbar?.isHidden = isHidden
        isToolbarHidden = isHidden && hiddenToolbar != nil
        // Sin barra de título, preguntar por ellos cierra la app.
        guard let window, window.styleMask.contains(.titled) else { return }
        for case let accessory as PanelTitlebarRoom.Accessory in window.titlebarAccessoryViewControllers { accessory.isCovered = isHidden }
    }

    private func stopAnimating() {
        sheet?.layer?.removeAnimation(forKey: Self.key)
        guard let toolbar, let layer = toolbar.layer, layer.animation(forKey: Self.key + ".bounds") != nil else { return }
        for part in [".bounds", ".position"] { layer.removeAnimation(forKey: Self.key + part) }
        toolbar.clipsToBounds = false
    }

    /// Lo que hay en la barra de título aparte de los semáforos: todos los botones de la página van dentro.
    var toolbar: NSView? {
        guard let titlebar = window?.standardWindowButton(.closeButton)?.superview else { return nil }
        for item in window?.toolbar?.items ?? [] {
            var view = item.view
            while let current = view, current.superview !== titlebar { view = current.superview }
            if let view { return view }
        }
        return nil
    }

    /// Lo que había se funde con lo que hay.
    private static func fade(_ layer: CALayer) {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.25
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        // Sin esto se ve un fotograma de cómo queda antes de empezar.
        fade.fillMode = .both
        layer.add(fade, forKey: kCATransition)
    }
}

/// A button at the top of the sheet, while it rises. Only its layer moves: for AppKit the button is already at the top, under
/// the title bar, which keeps the clicks. They are read here, where the button is seen at that moment.
struct RisingButton: NSViewRepresentable {
    let motion: NowPlayingMotion
    let action: @MainActor () -> Void

    func makeNSView(context: Context) -> Reader { Reader(motion, action) }
    func updateNSView(_ view: Reader, context: Context) {}
    static func dismantleNSView(_ view: Reader, coordinator: ()) { view.stop() }

    final class Reader: NSView {
        private let motion: NowPlayingMotion
        private let action: @MainActor () -> Void
        private var monitor: Any?
        /// Dónde queda al llegar, desde que se pulsa hasta que se suelta: entretanto la hoja puede haber llegado, y esta vista ya no está.
        private var pressed: CGRect?
        private weak var pressedWindow: NSWindow?

        init(_ motion: NowPlayingMotion, _ action: @escaping @MainActor () -> Void) {
            (self.motion, self.action) = (motion, action)
            super.init(frame: .zero)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
                MainActor.assumeIsolated { self.takes(event.type, at: event.locationInWindow, in: event.window) } ? nil : event
            }
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        func takes(_ type: NSEvent.EventType, at point: CGPoint, in target: NSWindow?) -> Bool {
            if type == .leftMouseDown {
                guard motion.stage == .rising, let window, target === window else { return false }
                let place = convert(bounds, to: nil)
                guard motion.shown(place).contains(point) else { return false }
                (pressed, pressedWindow) = (place, window)
                return true
            }
            guard let place = pressed else { return false }
            pressed = nil
            if target === pressedWindow, motion.stage == .rising || motion.stage == .open, motion.shown(place).contains(point) { action() }
            if window == nil { stop() }
            return true
        }

        /// Ya no está. Si se ha quedado pulsado, falta soltarlo.
        func stop() {
            guard pressed == nil else { return }
            monitor.map(NSEvent.removeMonitor)
            monitor = nil
        }
    }
}

/// Por dónde va la hoja: de 0, puesta, a 1, fuera. Un muelle sin rebote, que es como se mueven las del sistema: al cambiar
/// de idea sigue desde donde esté y a la velocidad que lleve.
struct SheetTravel: Equatable {
    /// Lo que tarda en estar a menos de medio punto de su sitio.
    static let duration: TimeInterval = 0.6
    private static let stiffness = 18.0
    private static let step = 1.0 / 120

    /// How long a turn keeps to the old path. The window server goes on with it until the new one reaches it, so a turn that
    /// started at once was already behind when it got there, and the sheet stepped back. In keyframes: it must end on one.
    static let handover = 4 * step

    let from: Double
    var velocity = 0.0
    let to: Double
    let start: TimeInterval
    /// Where it was going, when this is a turn.
    private(set) var old: Double?

    init(from: Double, velocity: Double = 0, to: Double, start: TimeInterval) { (self.from, self.velocity, self.to, self.start) = (from, velocity, to, start) }

    var duration: TimeInterval { Self.duration + (old == nil ? 0 : Self.handover) }

    /// Changes its mind: the same path for a moment, so it does not matter when the server picks it up, and then `to`.
    func turned(to: Double, at time: TimeInterval) -> SheetTravel {
        var turn = SheetTravel(from: position(at: time), velocity: velocity(at: time), to: to, start: time)
        turn.old = old.flatMap { time - start < Self.handover ? $0 : nil } ?? self.to
        return turn
    }

    func position(at time: TimeInterval) -> Double { position(after: max(0, time - start)) }
    func velocity(at time: TimeInterval) -> Double { state(after: max(0, time - start)).velocity }

    private func position(after t: TimeInterval) -> Double { min(max(state(after: t).position, 0), 1) }

    private func state(after t: TimeInterval) -> (position: Double, velocity: Double) {
        guard let old else { return Self.spring((from, velocity), to: to, after: t) }
        guard t > Self.handover else { return Self.spring((from, velocity), to: old, after: t) }
        return Self.spring(Self.spring((from, velocity), to: old, after: Self.handover), to: to, after: t - Self.handover)
    }

    private static func spring(_ start: (position: Double, velocity: Double), to: Double, after t: TimeInterval) -> (position: Double, velocity: Double) {
        guard t < duration else { return (to, 0) }
        let away = start.position - to, push = start.velocity + stiffness * away, left = exp(-stiffness * t)
        return (to + (away + push * t) * left, (start.velocity - stiffness * push * t) * left)
    }

    /// - Parameter value: lo que vale la propiedad con la hoja en una posición.
    func animation(_ path: String, _ value: (Double) -> Any) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: path)
        let steps = Int((duration / Self.step).rounded())
        animation.values = (0...steps).map { value(position(after: duration * Double($0) / Double(steps))) }
        animation.duration = duration
        // By the same clock as `position(at:)`, and not from whenever it is delivered.
        animation.beginTime = start
        // Desde antes de empezar, que si no se ve un fotograma de cómo queda, y hasta que se quite lo que se va.
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        return animation
    }
}

/// Avisa cuando lo de esta vuelta ya está colocado y aún no se ha entregado, como el de `PanelMotion`.
final class CommitLayer: CALayer {
    nonisolated(unsafe) var action: (@MainActor () -> Void)?

    override init() {
        super.init()
        frame = CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    override init(layer: Any) { super.init(layer: layer) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func display() {
        let action = action
        MainActor.assumeIsolated { action?() }
    }
}

/// Le dice a `NowPlayingMotion` en qué ventana está.
struct NowPlayingMotionWindow: NSViewRepresentable {
    let motion: NowPlayingMotion

    func makeNSView(context: Context) -> NSView { Finder(motion) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Finder: NSView {
        let motion: NowPlayingMotion

        init(_ motion: NowPlayingMotion) {
            self.motion = motion
            super.init(frame: .zero)
            wantsLayer = true
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            motion.window = window
            layer?.addSublayer(motion.end)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// «Ahora suena» en una vista propia. SwiftUI reparte lo suyo en muchas capas al lado de las de la página; así hay una sola
/// que mover.
struct NowPlayingSheet: View {
    let player: PlayerBarModel
    let root: RootModel

    @Environment(\.self) private var environment

    var body: some View {
        let outer = environment
        let content = LyricsFullScreen(player: player, root: root).transformEnvironment(\.self) { environment in
            // Cada vista de AppKit sabe por su cuenta si hay un lector de pantalla. Con lo de fuera, que puede no haberse
            // enterado aún, VoiceOver no encontraba nada dentro.
            let isSpoken = environment.accessibilityEnabled
            environment = outer
            environment.accessibilityEnabled = isSpoken
        }
        Holder(motion: root.nowPlaying, isOpen: root.isLyricsFullScreen, content: AnyView(content))
            .ignoresSafeArea()
            // Mientras se va ya no está: se ve, pero manda la página.
            .accessibilityHidden(!root.isLyricsFullScreen)
    }

    private struct Holder: NSViewRepresentable {
        let motion: NowPlayingMotion
        let isOpen: Bool
        let content: AnyView

        func makeNSView(context: Context) -> Sheet {
            let sheet = Sheet(content)
            motion.sheet = sheet
            return sheet
        }

        func updateNSView(_ sheet: Sheet, context: Context) {
            sheet.host.rootView = content
            sheet.isOpen = isOpen
        }
    }

    private final class Sheet: NSView {
        let host: NSHostingView<AnyView>
        var isOpen = true

        init(_ content: AnyView) {
            host = NSHostingView(rootView: content)
            // El tamaño lo pone la ventana.
            host.sizingOptions = []
            super.init(frame: .zero)
            wantsLayer = true
            host.autoresizingMask = [.width, .height]
            addSubview(host)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? { isOpen ? super.hitTest(point) : nil }
    }
}
