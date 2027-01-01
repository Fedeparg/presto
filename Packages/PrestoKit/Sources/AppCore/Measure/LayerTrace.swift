// No existe en la compilación de publicación: usa un método privado de QuartzCore.
#if !PRESTO_PUBLICA
import AppKit
import os
import QuartzCore

/// Dice en el registro quién hace que Presto pinte fotograma a fotograma.
///
/// Cada pintado es un envío al servidor de ventanas, y el hilo principal los espera. Un cambio cuesta uno o dos; cuando van más de
/// ocho seguidos es que algo se está animando desde la app. Al acabar la racha apunta cuándo empezó y acabó, qué capas han cambiado
/// y en qué. De las capas, la clase, el sitio y el tamaño: nunca lo que pone en ellas.
///
/// Se lee con `log show --info --predicate 'category == "Capas"'`. Va siempre puesto en las versiones de prueba: los tirones que no
/// salen en las pruebas automáticas salen usando la app. Mientras no hay racha solo cuenta.
@MainActor
final class LayerTrace {
    static let shared = LayerTrace()
    /// A quién se le cuenta lo que se pinta. Las pruebas ponen el suyo, con su reloj: así no dependen de lo ocupado que esté el
    /// Mac ni de lo que pinten otras a la vez.
    static var current = shared
    private static let logger = Logger(subsystem: "app.presto.Presto", category: "Capas")

    /// Vueltas seguidas con algo que pintar a partir de las cuales cuenta.
    static let minimum = 8
    /// Más quieto que esto, en segundos, la racha ha acabado.
    private static let pause = 0.05
    /// Una racha más larga se apunta por partes.
    private static let longest = 10.0
    private static let shownLayers = 12

    /// Lo que se sabe de una capa durante una racha.
    @MainActor private struct Record {
        weak var layer: CALayer?
        let name: String
        var times = 0
        var position: CGPoint
        var size: CGSize
        var opacity: Float
        var transform: CATransform3D
        var contents: ObjectIdentifier?
        var children: Int
        var changes: [String: Int] = [:]

        init(_ layer: CALayer) {
            self.layer = layer
            name = LayerTrace.describe(layer)
            (position, size, opacity, transform) = (layer.position, layer.bounds.size, layer.opacity, layer.transform)
            contents = (layer.contents as AnyObject?).map(ObjectIdentifier.init)
            children = layer.sublayers?.count ?? 0
        }

        mutating func look(at layer: CALayer) {
            times += 1
            func note(_ what: String) { changes[what, default: 0] += 1 }
            if layer.position != position { note("posición"); position = layer.position }
            if layer.bounds.size != size { note("tamaño"); size = layer.bounds.size }
            if layer.opacity != opacity { note("opacidad"); opacity = layer.opacity }
            if !CATransform3DEqualToTransform(layer.transform, transform) { note("transformación"); transform = layer.transform }
            let contents = (layer.contents as AnyObject?).map(ObjectIdentifier.init)
            if contents != self.contents { note("contenido"); self.contents = contents }
            let children = layer.sublayers?.count ?? 0
            if children != self.children { note("hijas"); self.children = children }
        }
    }

    private static var isOn = false
    private let now: () -> Double
    private var woke: Double
    private var paintedLayers = 0
    // La racha en curso.
    private var turns = 0
    private var began = 0.0
    private var ended = 0.0
    private var longestTurn = 0.0
    private var records: [ObjectIdentifier: Record] = [:]
    private var animations: [String: Int] = [:]
    private var closing: Task<Void, Never>?
    /// Lo último que se ha apuntado, para las pruebas.
    private(set) var lastReport: [String] = []

    init(now: @escaping () -> Double = CACurrentMediaTime) {
        self.now = now
        woke = now()
    }

    static func start() {
        guard !isOn else { return }
        let selector = NSSelectorFromString("_didCommitLayer:")
        guard let method = class_getInstanceMethod(CALayer.self, selector) else {
            logger.notice("este macOS no deja ver las capas que se envían")
            return
        }
        isOn = true
        typealias Call = @convention(c) (CALayer, Selector, UnsafeRawPointer?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Call.self)
        let noting: @convention(block) (CALayer, UnsafeRawPointer?) -> Void = { layer, transaction in
            if Thread.isMainThread { MainActor.assumeIsolated { LayerTrace.current.note(layer) } }
            original(layer, selector, transaction)
        }
        method_setImplementation(method, imp_implementationWithBlock(noting))
        let waking = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, 0) { _, _ in
            MainActor.assumeIsolated { LayerTrace.current.turnBegan() }
        }
        // Detrás de Core Animation, que envía lo pintado también aquí.
        let sleeping = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { _, _ in
            MainActor.assumeIsolated { LayerTrace.current.turnEnded() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), waking, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), sleeping, .commonModes)
    }

    private func note(_ layer: CALayer) {
        paintedLayers += 1
        // Las primeras vueltas pueden ser un cambio suelto: no se mira nada todavía.
        guard turns >= 2 else { return }
        let id = ObjectIdentifier(layer)
        if records[id]?.layer !== layer { records[id] = Record(layer) }
        records[id]?.look(at: layer)
    }

    func turnBegan() { woke = now() }

    func turnEnded() {
        guard paintedLayers > 0 else { return }
        paintedLayers = 0
        let now = now()
        if woke - ended > Self.pause || now - began > Self.longest { finish() }
        if turns == 0 { began = woke }
        turns += 1
        ended = now
        longestTurn = max(longestTurn, now - woke)
        guard turns == Self.minimum else { return }
        for window in NSApp?.windows ?? [] where window.isVisible { if let layer = window.contentView?.superview?.layer { collectAnimations(in: layer) } }
        closing = Task { [weak self] in
            while let self, !Task.isCancelled, self.now() - self.ended < 2 * Self.pause { try? await Task.sleep(for: .milliseconds(100)) }
            if !Task.isCancelled { self?.finish() }
        }
    }

    /// Las que lleva el servidor: no cuestan envíos, pero ayudan a saber qué estaba pasando.
    private func collectAnimations(in layer: CALayer) {
        for key in layer.animationKeys() ?? [] {
            let path = (layer.animation(forKey: key) as? CAPropertyAnimation)?.keyPath ?? "transición"
            animations["\(Self.owner(of: layer)) \(path)", default: 0] += 1
        }
        for child in layer.sublayers ?? [] { collectAnimations(in: child) }
    }

    private func finish() {
        closing?.cancel()
        closing = nil
        defer { (turns, longestTurn, records, animations) = (0, 0, [:], [:]) }
        guard turns >= Self.minimum else { return }
        let offset = Date.now.timeIntervalSinceReferenceDate - now()
        func time(_ instant: Double) -> String {
            Date(timeIntervalSinceReferenceDate: instant + offset).formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits).\(secondFraction: .fractional(3))", timeZone: .current, calendar: .current))
        }
        let running = animations.sorted { $0.value > $1.value }.prefix(6).map { "\($0.key) ×\($0.value)" }.joined(separator: ", ")
        var lines = ["racha de \(time(began)) a \(time(ended)): \(turns) vueltas en \(Int((ended - began) * 1000)) ms, la más larga \(Int(longestTurn * 1000)) ms; animaciones del servidor: \(running.isEmpty ? "ninguna" : running)"]
        // Primero las que cambian, que son la causa: sus madres van en el envío sin haber cambiado.
        let ordered = records.values.sorted { a, b in
            let x = a.changes.values.max() ?? 0, y = b.changes.values.max() ?? 0
            return x != y ? x > y : a.times != b.times ? a.times > b.times : a.size.width * a.size.height < b.size.width * b.size.height
        }
        for record in ordered.prefix(Self.shownLayers) {
            let changes = record.changes.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
            lines.append("  ×\(record.times) \(record.name) · \(changes.isEmpty ? "sin cambios a la vista" : changes)")
        }
        // Una línea por entrada: el registro corta los textos largos.
        for line in lines { Self.logger.notice("\(line, privacy: .public)") }
        lastReport = lines
    }

    /// Dónde está y de quién es, con las dos de encima.
    private static func describe(_ layer: CALayer) -> String {
        var top = layer
        while let parent = top.superlayer { top = parent }
        let frame = layer.convert(layer.bounds, to: top)
        var chain: [String] = [], next: CALayer? = layer
        for _ in 0..<3 { if let layer = next { chain.append(owner(of: layer)); next = layer.superlayer } }
        return "\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))×\(Int(frame.height)) \(chain.joined(separator: " < "))"
    }

    private static func owner(of layer: CALayer) -> String {
        let type = String(describing: Swift.type(of: layer))
        return layer.delegate.map { "\(type)(\(String(describing: Swift.type(of: $0)).prefix(80)))" } ?? type
    }
}
#endif
