import AppKit
import SwiftUI

/// El movimiento de la ventana al abrir y cerrar un panel lateral, llevado por el servidor de ventanas de principio a fin.
///
/// Con las animaciones del sistema, la página se recolocaba en cada fotograma y cada uno era un envío: con música sonando el
/// servidor tarda unos 70 ms en recoger cada envío que va pegado a otro, y el panel se abría a 14 fotogramas por segundo.
/// Aquí todo se coloca una sola vez, donde va a quedar, y cada capa se dibuja saliendo de donde estaba. Se ve como en Música:
/// la columna entra y sale por el borde con su ancho de siempre, y a la vez la página se estrecha y la cápsula se aparta.
///
/// Con «Reducir movimiento» no se mueve nada: la columna se funde.
@MainActor
final class PanelMotion {
    /// Lo que tarda en Música.
    static let duration: TimeInterval = 0.28

    weak var window: NSWindow?

    init() { end.action = { [weak self] in self?.play() } }

    /// Dónde estaba una capa, dentro de la que la contiene.
    private struct Place {
        let layer: CALayer
        weak var container: CALayer?
        var position: CGPoint
        var size: CGSize
        var scroll: CGPoint
        /// Adónde iba, si se estaba moviendo.
        var target: (position: CGPoint, size: CGSize, scroll: CGPoint)?
    }

    /// Lo que ya no está, como la última fila al cerrar el panel, y se queda hasta que sale de la vista.
    private struct Gone {
        let layer: CALayer
        weak var container: CALayer?
        /// Dónde se ha dejado. Si está en otro sitio, es que la ha recuperado la página.
        let position: CGPoint
    }

    /// Una columna del sistema. Recogida, está escondida donde se ve abierta.
    private struct Column {
        let view: NSView
        let isHidden: Bool
        /// Lo que le faltaba para estar en su sitio, si se estaba moviendo, y cuánto le iba a faltar al acabar.
        var shift: (now: CGFloat, target: CGFloat)?
    }

    private enum Change { case none, panel(reducesMotion: Bool), whole }

    private var pending = Change.none
    private var isChanging = false
    /// Cómo tienen que quedar las columnas que abre o cierra lo que ha cambiado: hasta que lo haga el sistema, no hay nada que mover.
    private var wanted: [NSSplitViewItem.Behavior: Bool] = [:]
    /// Las vueltas que se las ha esperado. En vueltas y no en tiempo: con el Mac cargado, una sola puede tardar más que el plazo.
    private var turns = 0
    private var asked: TimeInterval = 0
    private var places: [ObjectIdentifier: Place] = [:]
    private var columns: [Column] = []
    private var gone: [Gone] = []
    private var known: [ObjectIdentifier: Siblings] = [:]
    /// Hasta cuándo se mueve lo último.
    private var until: TimeInterval = 0
    fileprivate let end = TurnEnd()

    /// Desde que se pulsa hasta que llega todo.
    var isMoving: Bool {
        if case .panel = pending { return true }
        return CACurrentMediaTime() < until
    }

    var canAnimate: Bool { window?.isVisible == true && !UIAutomation.disablesAnimations }

    /// Cambia los paneles. Lo que se mueva por ello sale de donde estuviera, aunque lo anterior no haya acabado.
    func panel(reducesMotion: Bool, _ change: () -> Void) {
        if isChanging { return change() }
        let splits = root.map(Self.splits) ?? []
        // Al abrir de golpe una columna que no cabe, el sistema ensancharía la ventana: que le hagan sitio las demás. SwiftUI
        // no deja elegirlo; ver `SidebarFoldsInPlace`.
        for item in splits.compactMap({ $0.delegate as? NSSplitViewController }).flatMap(\.splitViewItems) where item.behavior == .inspector { item.collapseBehavior = .useConstraints }
        let path = Self.path(reducesMotion: reducesMotion), isMoving = CACurrentMediaTime() < until
        if case .none = pending {
            columns = splits.flatMap(\.arrangedSubviews).map { view in
                let animation = isMoving ? view.layer?.animation(forKey: path) as? CABasicAnimation : nil
                return Column(view: view, isHidden: view.isHidden, shift: (animation?.toValue as? CGFloat).flatMap { target in
                    (view.layer?.presentation()?.value(forKeyPath: path) as? CGFloat).map { (now: $0, target: target) }
                })
            }
        }
        around(.panel(reducesMotion: reducesMotion), change)
    }

    /// Cambia la ventana entera, que se funde.
    func fade(_ change: () -> Void) { around(.whole, change) }

    private func around(_ kind: Change, _ change: () -> Void) {
        // Un cambio dentro de otro: otra transacción haría que SwiftUI se pusiera al día con el primero a medias.
        if isChanging { return change() }
        isChanging = true
        defer { isChanging = false }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        guard canAnimate, case .none = pending else { return withTransaction(transaction, change) }
        (wanted, turns) = ([:], 0)
        (pending, asked) = (kind, CACurrentMediaTime())
        if case .panel(let reducesMotion) = kind { capture(withPlaces: !reducesMotion) }
        withTransaction(transaction, change)
        end.setNeedsDisplay()
    }

    /// Coloca ya lo que se acaba de cambiar, para que salga todo en la misma entrega.
    ///
    /// SwiftUI abre y cierra las columnas en la vuelta siguiente a la que se pone al día. Si se pone al día al entregar, esa
    /// entrega ya lleva la barra y la cápsula en su sitio final y la columna llega en otra: se veía todo saltar y volver.
    func settle() { if case .panel = pending { root?.layoutSubtreeIfNeeded() } }

    /// Lo que se está cambiando enseña u oculta una columna.
    func awaits(_ column: NSSplitViewItem.Behavior, isShown: Bool) { wanted[column] = isShown }

    // MARK: Antes

    private var root: NSView? { window?.contentView.map { $0.superview ?? $0 } }

    private func capture(withPlaces: Bool) {
        removeGone()
        columns.filter(\.isHidden).forEach { quiet($0.view) }
        guard let layer = root?.layer else { return }
        places.removeAll(keepingCapacity: true)
        guard withPlaces else { return }
        let isMoving = CACurrentMediaTime() < until
        Self.walk(layer) { layer in
            let now = isMoving ? layer.presentation() ?? layer : layer
            places[ObjectIdentifier(layer)] = Place(layer: layer, container: layer.superlayer, position: now.position, size: now.bounds.size, scroll: now.bounds.origin, target: isMoving ? (layer.position, layer.bounds.size, layer.bounds.origin) : nil)
            return true
        }
    }

    /// Con algo aún moviéndose, lo que se ha tardado en colocar lo de ahora ha seguido andando: sale de donde ya se ve. Las
    /// capas no lo dicen, que hasta la entrega contestan lo mismo que al pulsar; todas llevan el mismo paso.
    private func catchUp() {
        func progress(_ time: TimeInterval) -> CGFloat { UnitCurve.easeInOut.value(at: min(max(1 - (until - time) / Self.duration, 0), 1)) }
        let pressed = progress(asked)
        guard pressed < 1 else { return }
        let part = (progress(CACurrentMediaTime()) - pressed) / (1 - pressed)
        func on(_ value: CGFloat, _ target: CGFloat) -> CGFloat { value + (target - value) * part }
        func on(_ value: CGPoint, _ target: CGPoint) -> CGPoint { CGPoint(x: on(value.x, target.x), y: on(value.y, target.y)) }
        for (id, place) in places {
            guard let target = place.target else { continue }
            var place = place
            place.position = on(place.position, target.position)
            place.size = CGSize(width: on(place.size.width, target.size.width), height: on(place.size.height, target.size.height))
            place.scroll = on(place.scroll, target.scroll)
            places[id] = place
        }
        for index in columns.indices { if let shift = columns[index].shift { columns[index].shift?.now = on(shift.now, shift.target) } }
    }

    /// Una lista que aparece enseña un momento su barra de desplazamiento, y el sistema la funde a envío por fotograma: medio
    /// segundo en el que el servidor de ventanas no da abasto. Entra sin ella. La de la cola la quita `QueueList`.
    private func quiet(_ column: NSView) {
        let lists = Self.lists(in: column).filter { $0.hasVerticalScroller && $0.scrollerStyle == .overlay }
        guard !lists.isEmpty else { return }
        for list in lists { list.hasVerticalScroller = false }
        Task {
            try? await Task.sleep(for: .seconds(2 * Self.duration))
            for list in lists { list.hasVerticalScroller = true }
        }
    }

    private static func lists(in view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(lists) }

    private static func splits(in view: NSView) -> [NSSplitView] { ((view as? NSSplitView).map { [$0] } ?? []) + view.subviews.flatMap(splits) }

    /// - Parameter visit: si hay que seguir con las de dentro.
    private static func walk(_ layer: CALayer, _ visit: (CALayer) -> Bool) {
        guard !layer.isHidden, visit(layer) else { return }
        if let mask = layer.mask { walk(mask, visit) }
        for sublayer in layer.sublayers ?? [] { walk(sublayer, visit) }
    }

    // MARK: Después

    /// Si falta por mover alguna de las columnas que se han pedido. Con una no basta: la barra lateral y el panel van a la vez.
    private var isColumnLate: Bool {
        guard !wanted.isEmpty, let root else { return false }
        return Self.splits(in: root).compactMap { $0.delegate as? NSSplitViewController }.flatMap(\.splitViewItems).contains { wanted[$0.behavior] == $0.isCollapsed }
    }

    private func play() {
        let kind = pending
        func isChanged(_ column: Column) -> Bool { column.isHidden != column.view.isHidden }
        let changed = columns.filter(isChanged)
        if case .panel = kind, isColumnLate, turns < 10 {
            // Se entrega antes de que el sistema mueva la columna, que lo hará al empezar la vuelta siguiente: con ella.
            turns += 1
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { [end] in MainActor.assumeIsolated { end.setNeedsDisplay() } }
            return CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        pending = .none
        defer { (places, columns) = ([:], []) }
        guard let window, let root, let layer = root.layer else { return }
        if case .whole = kind { return Self.fade(layer) }
        guard case .panel(let reducesMotion) = kind else { return }
        if asked < until { catchUp() }
        withoutActions {
            for column in columns where isChanged(column) { slide(column.view, from: column.shift?.now, isLeaving: column.view.isHidden, reducesMotion: reducesMotion) }
            if !reducesMotion { move(layer, without: changed.flatMap { [$0.view] + Self.edges(of: $0.view) }) }
        }
        until = CACurrentMediaTime() + Self.duration
    }

    /// Lo que había se funde con lo que hay.
    private static func fade(_ layer: CALayer) {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = 0.25
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        fade.fillMode = .backwards
        layer.add(fade, forKey: "presto.ventana")
    }

    private static func path(reducesMotion: Bool) -> String { reducesMotion ? "opacity" : "transform.translation.x" }

    /// La columna entra o sale por el borde de la ventana que le toca.
    private func slide(_ column: NSView, from now: CGFloat?, isLeaving: Bool, reducesMotion: Bool) {
        guard let layer = column.layer, let split = column.superview else { return }
        let path = Self.path(reducesMotion: reducesMotion)
        let away: CGFloat = reducesMotion ? 0 : column.frame.midX > split.bounds.midX ? column.frame.width : -column.frame.width, there: CGFloat = reducesMotion ? 1 : 0
        layer.removeAnimation(forKey: "hidden")
        add(path, from: now ?? (isLeaving ? there : away), to: isLeaving ? away : there, on: layer)
        if !isLeaving { for edge in Self.edges(of: column) { if let layer = edge.layer { add(path, from: now ?? away, to: there, on: layer) } } }
        // Ya está escondida: se ve hasta que acaba de irse.
        if isLeaving { add("hidden", from: false, to: false, on: layer) }
    }

    /// La raya y la sombra que la separan de la página, que el sistema pone aparte.
    private static func edges(of column: NSView) -> [NSView] {
        guard let split = column.superview as? NSSplitView else { return [] }
        return split.subviews.filter { !split.arrangedSubviews.contains($0) && !$0.isHidden && $0.frame.width <= 12 && $0.frame.insetBy(dx: -2, dy: 0).intersects(column.frame) }
    }

    private func move(_ root: CALayer, without changed: [NSView]) {
        let panels = Set(changed.compactMap { $0.layer.map(ObjectIdentifier.init) })
        Self.walk(root) { layer in
            // La columna va entera.
            if panels.contains(ObjectIdentifier(layer)) { return false }
            // Con su reloj parado, como los puntos de la letra en pausa, una animación no acaba nunca.
            if layer.speed == 0 { return false }
            guard let old = places[ObjectIdentifier(layer)] else {
                // El cristal de un botón de la barra lo rehace el sistema cuando quiere: está donde tiene que estar.
                guard isInPage(layer) else { return false }
                // Lo que no estaba, como las filas que ahora caben, viene de donde habría estado, o aparece.
                if let container = layer.superlayer, let guess = siblings(in: container).guess(layer.position, layer.bounds.size, isBack: true) {
                    add("position", from: guess.position, to: layer.position, on: layer)
                    if guess.scale != 1 { add("transform.scale", from: guess.scale, to: 1, on: layer) }
                } else {
                    add("opacity", from: CGFloat(0), to: CGFloat(layer.opacity), on: layer)
                }
                return false
            }
            if old.scroll != layer.bounds.origin { add("bounds.origin", from: old.scroll, to: layer.bounds.origin, on: layer) }
            let size = layer.bounds.size
            guard old.size != size || old.position != layer.position else { return true }
            var from = old.position
            if old.size != size {
                if layer.contents != nil, old.size.height == size.height, old.size.width > 0, size.width > 0, layer.sublayers?.isEmpty != false {
                    // Un texto que ahora se corta por otro sitio: se descubre o se tapa, sin estirar las letras.
                    add("bounds.size", from: old.size, to: size, on: layer)
                    add("contentsRect", from: CGRect(x: 0, y: 0, width: old.size.width / size.width, height: 1), to: layer.contentsRect, on: layer)
                } else if Self.stretches(layer, from: old.size) {
                    if layer is CAShapeLayer, size.width > 0, size.height > 0 {
                        add("transform.scale.x", from: old.size.width / size.width, to: 1, on: layer)
                        add("transform.scale.y", from: old.size.height / size.height, to: 1, on: layer)
                    } else {
                        add("bounds.size", from: old.size, to: size, on: layer)
                    }
                } else {
                    // Un texto que ahora parte por otro sitio: ya como va a quedar, desde la esquina en la que empezaba.
                    let anchor = layer.anchorPoint, isFlipped = layer.superlayer?.contentsAreFlipped() == true
                    from.x += anchor.x * (size.width - old.size.width)
                    from.y += (isFlipped ? anchor.y : anchor.y - 1) * (size.height - old.size.height)
                }
            }
            if from != layer.position { add("position", from: from, to: layer.position, on: layer) }
            return true
        }
        keepGone()
        known = [:]
    }

    /// Lo que ha quitado el cambio sale de la vista con lo que tenía al lado, en vez de desaparecer de golpe.
    private func keepGone() {
        for old in places.values where old.layer.superlayer == nil {
            guard let container = old.container, container.superlayer != nil, isInPage(container), let guess = siblings(in: container).guess(old.position, old.size, isBack: false) else { continue }
            container.insertSublayer(old.layer, at: 0)
            old.layer.position = guess.position
            add("position", from: old.position, to: guess.position, on: old.layer)
            if guess.scale != 1 { add("transform.scale", from: 1, to: guess.scale, on: old.layer) }
            gone.append(Gone(layer: old.layer, container: container, position: guess.position))
        }
        guard !gone.isEmpty else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.duration))
            if let self, CACurrentMediaTime() >= until { removeGone() }
        }
    }

    /// Si no es de la barra de herramientas. Ahí unos botones se apartan y otros no, así que lo que hacen los de al lado no
    /// dice de dónde viene uno: el de volver cruzaba la ventana.
    private func isInPage(_ layer: CALayer) -> Bool { sequence(first: layer, next: \.superlayer).contains { $0 === window?.contentView?.layer } }

    private func removeGone() {
        guard !gone.isEmpty else { return }
        withoutActions {
            for one in gone where one.layer.superlayer === one.container && one.layer.position == one.position { one.layer.removeFromSuperlayer() }
        }
        gone = []
    }

    private func siblings(in container: CALayer) -> Siblings {
        let id = ObjectIdentifier(container)
        if let siblings = known[id] { return siblings }
        let siblings = Siblings(pairs: (container.sublayers ?? []).compactMap { layer in
            places[ObjectIdentifier(layer)].map { ((position: $0.position, size: $0.size), (position: layer.position, size: layer.bounds.size)) }
        })
        known[id] = siblings
        return siblings
    }

    /// Una carátula conserva la forma y crece; a un texto se le estirarían las letras.
    private static func stretches(_ layer: CALayer, from old: CGSize) -> Bool {
        guard layer.contents != nil, layer.sublayers?.isEmpty != false else { return true }
        let size = layer.bounds.size
        guard old.width > 0, old.height > 0, size.width > 0, size.height > 0 else { return false }
        return abs(old.width / old.height - size.width / size.height) < 0.02
    }

    private func add(_ path: String, from: Any, to: Any, on layer: CALayer) {
        let animation = CABasicAnimation(keyPath: path)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = Self.duration
        // El servidor puede pintar un fotograma antes de que empiece: sin esto, sería el del final.
        animation.fillMode = .backwards
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        layer.add(animation, forKey: path)
    }
}

/// Cómo ha cambiado de sitio lo que hay en una capa, para saber dónde habría estado lo que no estaba.
struct Siblings {
    typealias Frame = (position: CGPoint, size: CGSize)
    /// Antes y después.
    let pairs: [(old: Frame, new: Frame)]

    init(pairs: [(Frame, Frame)]) { self.pairs = pairs.map { ($0.0, $0.1) } }

    /// Sigue la línea de lo que es igual de alto, que en una rejilla son las demás carátulas o los demás textos.
    ///
    /// - Parameter isBack: de lo de ahora a lo de antes.
    func guess(_ position: CGPoint, _ size: CGSize, isBack: Bool) -> (position: CGPoint, scale: CGFloat)? {
        let same = pairs.map { isBack ? (from: $0.new, to: $0.old) : (from: $0.old, to: $0.new) }.filter { abs($0.from.size.height - size.height) < 0.5 }
        guard !same.isEmpty else { return nil }
        func along(_ axis: KeyPath<CGPoint, CGFloat>) -> CGFloat {
            let low = same.min { $0.from.position[keyPath: axis] < $1.from.position[keyPath: axis] }!
            let high = same.max { $0.from.position[keyPath: axis] < $1.from.position[keyPath: axis] }!
            let length = high.from.position[keyPath: axis] - low.from.position[keyPath: axis], offset = position[keyPath: axis] - low.from.position[keyPath: axis]
            return low.to.position[keyPath: axis] + offset * (length > 1 ? (high.to.position[keyPath: axis] - low.to.position[keyPath: axis]) / length : 1)
        }
        let twin = same.first { abs($0.from.size.width - size.width) < 0.5 && $0.from.size.width > 0 }
        return (CGPoint(x: along(\.x), y: along(\.y)), twin.map { $0.to.size.width / $0.from.size.width } ?? 1)
    }
}

/// Avisa cuando lo de esta vuelta ya está colocado y aún no se ha entregado. Core Animation pinta las capas que lo piden
/// después de colocarlas todas, y el sistema no abre ni cierra una columna hasta ese momento.
private final class TurnEnd: CALayer {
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

/// Le dice a `PanelMotion` en qué ventana está.
struct PanelMotionWindow: NSViewRepresentable {
    let motion: PanelMotion

    func makeNSView(context: Context) -> NSView { Finder(motion) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Finder: NSView {
        let motion: PanelMotion

        init(_ motion: PanelMotion) {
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

/// Lo que cuesta montar no retrasa el primer fotograma de la animación: entra en el siguiente.
struct AfterFirstFrame<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var isMounted = false

    var body: some View {
        ZStack {
            Color.clear
            if isMounted { content }
        }
        .onAppear { AfterCommit.run { isMounted = true } }
    }
}
