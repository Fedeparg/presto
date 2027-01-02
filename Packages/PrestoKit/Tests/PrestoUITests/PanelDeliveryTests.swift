import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

private extension CALayer {
    /// Si a esa hora aún no ha acabado: la app no quita las acabadas hasta que tiene algo más que entregar.
    func running(_ key: String, at time: TimeInterval = CACurrentMediaTime()) -> CAAnimation? { animation(forKey: key).flatMap { time < $0.end(from: time) ? $0 : nil } }
}

private extension CAAnimation {
    /// Cuándo acaba. Sin entregar, aún no ha empezado.
    func end(from time: TimeInterval) -> TimeInterval { (beginTime == 0 ? time : beginTime) + duration }
}

/// Lo que se le entrega al servidor de ventanas: dónde se ve cada capa nada más recogerlo.
///
/// Con un método privado de QuartzCore (`-[CALayer _didCommitLayer:]`), solo aquí: no hay otra forma de saber qué llevaba
/// cada entrega, y el salto que se veía era una de más.
@MainActor
final class DeliveryLog {
    struct Sight: Equatable {
        /// Donde se ve al empezar y donde acaba, en la ventana.
        var shown: CGPoint, final: CGPoint
        var isMoving: Bool
        /// Cuándo acaba lo que la mueve, a ella o a las que la contienen. Sin nada que la mueva, nunca ha empezado.
        var end: TimeInterval?
    }

    struct Delivery {
        var time: TimeInterval
        var sights: [ObjectIdentifier: Sight]
    }

    private static weak var active: DeliveryLog?
    private static var isHooked = false

    let window: NSWindow
    private(set) var deliveries: [Delivery] = []
    /// Las de antes de cambiar nada, retenidas para que otra no acabe en la misma dirección.
    private(set) var layers: [CALayer] = []
    /// Cuándo acaba de llegar cada una, la primera vez que se mueve.
    private(set) var ends: [ObjectIdentifier: TimeInterval] = [:]
    private(set) var before: [ObjectIdentifier: Sight] = [:]
    private var seen: Set<ObjectIdentifier> = []

    init?(_ window: NSWindow) {
        self.window = window
        guard Self.hook() else { return nil }
        layers = all
        before = sights()
        Self.active = self
    }

    func stop() { Self.active = nil }

    private static func hook() -> Bool {
        if isHooked { return true }
        let selector = NSSelectorFromString("_didCommitLayer:")
        guard let method = class_getInstanceMethod(CALayer.self, selector) else { return false }
        typealias Call = @convention(c) (CALayer, Selector, UnsafeRawPointer?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Call.self)
        let noting: @convention(block) (CALayer, UnsafeRawPointer?) -> Void = { layer, transaction in
            if Thread.isMainThread { MainActor.assumeIsolated { active?.delivered(layer) } }
            original(layer, selector, transaction)
        }
        method_setImplementation(method, imp_implementationWithBlock(noting))
        let turns = CFRunLoopActivity.beforeTimers.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        CFRunLoopAddObserver(CFRunLoopGetMain(), CFRunLoopObserverCreateWithHandler(nil, turns, true, CFIndex.max) { _, _ in
            MainActor.assumeIsolated { active?.finished() }
        }, .commonModes)
        isHooked = true
        return true
    }

    /// Se llama una vez por capa. La primera de cada entrega la apunta; si una se repite, es ya la siguiente.
    private func delivered(_ layer: CALayer) {
        guard let root, sequence(first: layer, next: \.superlayer).contains(where: { $0 === root }) else { return }
        if seen.contains(ObjectIdentifier(layer)) { seen = [] }
        if seen.isEmpty {
            // La misma hora para todas: recorrerlas tarda, y con el Mac cargado unas se miraban antes de acabar y otras después.
            let time = CACurrentMediaTime()
            deliveries.append(Delivery(time: time, sights: sights(at: time)))
        }
        seen.insert(ObjectIdentifier(layer))
    }

    /// Ya entregado: hasta ahora, lo nuevo no tenía hora de empezar.
    private func finished() {
        guard !seen.isEmpty else { return }
        seen = []
        for (id, sight) in sights() where ends[id] == nil { ends[id] = sight.end }
    }

    private var root: CALayer? { window.contentView?.superview?.layer }

    private var all: [CALayer] {
        func layers(_ layer: CALayer) -> [CALayer] { layer.isHidden ? [] : [layer] + (layer.sublayers ?? []).flatMap(layers) }
        return root.map(layers) ?? []
    }

    /// De cada capa, el punto que la coloca, sumando lo que se mueven las que la contienen.
    func sights(at time: TimeInterval = CACurrentMediaTime()) -> [ObjectIdentifier: Sight] {
        var sights: [ObjectIdentifier: Sight] = [:]
        func visit(_ layer: CALayer, _ shown: CGPoint, _ final: CGPoint, _ isMoving: Bool, _ end: TimeInterval?) {
            func from<Value>(_ path: String) -> Value? { (layer.running(path, at: time) as? CABasicAnimation)?.fromValue as? Value }
            let ends = (["position", "transform.translation.x", "bounds.size", "bounds.origin"].compactMap { layer.animation(forKey: $0)?.end(from: time) } + [end].compactMap(\.self)).max()
            let position: CGPoint? = from("position"), slide: CGFloat? = from("transform.translation.x")
            let isMoving = isMoving || position != nil || slide != nil
            func place(_ origin: CGPoint, _ position: CGPoint, _ x: CGFloat) -> CGPoint { CGPoint(x: origin.x + position.x + x, y: origin.y + position.y) }
            let now = place(shown, position ?? layer.position, slide ?? 0), last = place(final, layer.position, 0)
            sights[ObjectIdentifier(layer)] = Sight(shown: now, final: last, isMoving: isMoving, end: ends)
            func inside(_ point: CGPoint, _ size: CGSize, _ scroll: CGPoint) -> CGPoint {
                CGPoint(x: point.x - layer.anchorPoint.x * size.width - scroll.x, y: point.y - layer.anchorPoint.y * size.height - scroll.y)
            }
            let old = inside(now, from("bounds.size") ?? layer.bounds.size, from("bounds.origin") ?? layer.bounds.origin), new = inside(last, layer.bounds.size, layer.bounds.origin)
            for sublayer in layer.sublayers ?? [] where !sublayer.isHidden { visit(sublayer, old, new, isMoving, ends) }
        }
        if let root { visit(root, .zero, .zero, false, nil) }
        return sights
    }
}

extension MountedTests {
    /// Al abrir y cerrar un panel, todo sale a la vez de donde estaba: ninguna entrega enseña antes dónde va a acabar.
    @MainActor struct PanelDeliveryTests {
        enum Move: String, CaseIterable { case lyricsOpen, lyricsClose, queueOpen, queueClose, lyricsToQueue, queueToLyrics }

        private func mount(width: CGFloat = 1326) async throws -> (Mounted, RootModel) {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", trackIDs: ["1"], title: "Uno", artist: "Alguien", isPlaying: false, duration: 200))
            player.actions.showLyrics = {}
            player.queue = QueueDisplay(upcoming: (1...30).map { QueueEntry(id: "e\($0)", title: "Canción \($0)", artist: "Alguien") })
            let source = RecordingSource()
            source.page = .detail(DetailHeader(title: "Álbum", subtitle: "Ana"), tracks: (0..<12).map { TrackRow(id: "\($0)", title: "Canción \($0)", artist: "Ana") }, more: [])
            let mounted = Mounted(
                RootView(source: source, player: player).defaultAppStorage(.temporary()), size: CGSize(width: width, height: 826), styleMask: [.titled, .fullSizeContentView, .resizable]
            )
            mounted.orderUnseen()
            #expect(await mounted.until { UIAutomation.root?.player === player })
            let root = try #require(UIAutomation.root)
            root.open(.album(id: "3", library: false))
            // El botón de volver, los de la página y el campo.
            #expect(await mounted.until { views(in: mounted).count == 3 && root.sidebarWidth > 0 })
            await still(mounted)
            await quiet(mounted)
            return (mounted, root)
        }

        /// Hasta que la ventana deja de entregar. Al crear el campo de búsqueda, el sistema funde a nada el botón que enseña cuando
        /// no cabe, a envío por fotograma durante un cuarto de segundo: lo que quedara se le contaba al panel.
        private func quiet(_ mounted: Mounted) async {
            for _ in 0..<50 {
                guard let log = DeliveryLog(mounted.window) else { return }
                try? await Task.sleep(for: .milliseconds(100))
                log.stop()
                if log.deliveries.isEmpty { return }
            }
        }

        private func close(_ mounted: Mounted) {
            mounted.close()
            mounted.window.close()
        }

        /// Lo que lleva la barra, de izquierda a derecha.
        private func views(in mounted: Mounted) -> [NSView] { (mounted.window.toolbar?.items ?? []).compactMap(\.view).filter { $0.window != nil && !($0 is NSSplitView) } }

        private func column(in mounted: Mounted) -> NSView? { mounted.views(NSSplitView.self).last?.arrangedSubviews.last }

        /// Sin colocar nada desde aquí, que es lo que se está mirando.
        private func wait(for condition: () -> Bool) async -> Bool {
            for _ in 0..<1000 {
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return condition()
        }

        private func press(_ move: Move, _ root: RootModel) {
            switch move {
            case .lyricsOpen, .lyricsClose, .queueToLyrics: root.toggleLyrics()
            case .queueOpen, .queueClose, .lyricsToQueue: root.toggleQueue()
            }
        }

        private func prepare(_ move: Move, _ root: RootModel, _ mounted: Mounted) async {
            switch move {
            case .lyricsOpen, .queueOpen: return
            case .lyricsClose, .lyricsToQueue: root.toggleLyrics()
            case .queueClose, .queueToLyrics: root.toggleQueue()
            }
            #expect(await wait { self.column(in: mounted)?.isHidden == false && !self.isMoving(mounted) })
            await still(mounted)
        }

        private func isMoving(_ mounted: Mounted) -> Bool {
            func moves(_ layer: CALayer) -> Bool { ["position", "transform.translation.x", "hidden"].contains { layer.running($0) != nil } || (layer.sublayers ?? []).contains(where: moves) }
            return mounted.window.contentView?.superview?.layer.map(moves) ?? false
        }

        /// Una detrás de otra en la misma ventana, empezando por cada panel, que la primera vez es la más cara. En la estrecha no
        /// caben las dos columnas: la barra lateral se aparta a la vez.
        @Test(arguments: [[Move.lyricsOpen, .lyricsToQueue, .queueClose], [.queueOpen, .queueToLyrics, .lyricsClose]], [1326, 800] as [CGFloat])
        func everythingLeavesAtOnceFromWhereItWas(_ moves: [Move], width: CGFloat) async throws {
            let (mounted, root) = try await mount(width: width)
            defer { close(mounted) }
            for move in moves {
                let log = try #require(DeliveryLog(mounted.window))
                defer { log.stop() }
                BodyCount.reset()
                press(move, root)
                #expect(await arrives(mounted, root, log))
                log.stop()
                // Con música sonando, el servidor de ventanas no da abasto con uno por fotograma, que serían más de quince. Son cuatro
                // como mucho.
                #expect(log.deliveries.count < 8, "\(move): \(log.deliveries.count) envíos")
                let faults = faults(in: log)
                #expect(faults.isEmpty, "\(move): \(faults.count)\n\(faults.prefix(12).joined(separator: "\n"))")
                // La ancha no pasa por ningún corte. Ni la primera vez, que el sistema la coloca antes en una medida que no es.
                if width > 1000 { #expect(BodyCount.counts["DetailPage"] == nil, "\(move): \(BodyCount.counts)") }
                await still(mounted)
            }
        }

        /// Las capas que se han visto en otro sitio sin que hubiera acabado de llevarlas nada.
        private func faults(in log: DeliveryLog) -> [String] {
            var faults: [String] = []
            for layer in log.layers where layer.bounds.width >= 1 {
                let id = ObjectIdentifier(layer)
                guard let old = log.before[id] else { continue }
                for (n, delivery) in log.deliveries.enumerated() {
                    guard let sight = delivery.sights[id] else { continue }
                    if abs(sight.shown.x - old.shown.x) > 1, log.ends[id].map({ delivery.time < $0 }) ?? true {
                        faults.append("\(n): \(type(of: layer)) \(layer.delegate.map { "\(type(of: $0))".prefix(50) } ?? "") \(layer.bounds.size) de \(old.shown) a \(sight.final), se ve en \(sight.shown)")
                    }
                }
            }
            return faults
        }

        private func arrives(_ mounted: Mounted, _ root: RootModel, _ log: DeliveryLog) async -> Bool {
            await wait { !log.deliveries.isEmpty && root.leavingPanel == nil && self.column(in: mounted)?.isHidden != root.isPanelVisible && !self.isMoving(mounted) }
        }

        /// La capa de un botón de la barra que está al lado de las de los demás.
        private func glass(of button: NSView) -> CALayer? {
            sequence(first: button, next: \.superview).first { ($0.superview?.layer?.sublayers?.count ?? 0) > 2 }?.layer
        }

        /// El cristal de un botón, que el sistema cambia por otro cuando le parece. Aquí se cambia a propósito, justo entonces.
        @Test(arguments: [Move.lyricsClose, .queueClose, .lyricsOpen, .queueOpen]) func theBackButtonStaysEvenIfItsGlassIsRemade(_ move: Move) async throws {
            let (mounted, root) = try await mount()
            defer { close(mounted) }
            await prepare(move, root, mounted)
            let button = try #require(views(in: mounted).min { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX })
            let platter = try #require(glass(of: button))
            let container = try #require(platter.superlayer)
            let (old, new) = (CALayer(), CALayer())
            (old.frame, new.frame) = (platter.frame, platter.frame)
            container.addSublayer(old)
            let log = try #require(DeliveryLog(mounted.window))
            defer { log.stop() }
            press(move, root)
            container.replaceSublayer(old, with: new)
            #expect(await arrives(mounted, root, log))
            let (here, gone) = (log.deliveries.compactMap { $0.sights[ObjectIdentifier(new)] }, log.deliveries.compactMap { $0.sights[ObjectIdentifier(old)] })
            #expect(!here.isEmpty && here.allSatisfy { !$0.isMoving && $0.shown == here[0].shown }, "el nuevo está en su sitio: \(here)")
            #expect(gone.isEmpty, "el viejo ya no se ve: \(gone)")
            let placed = log.deliveries.compactMap { $0.sights[ObjectIdentifier(platter)] }
            #expect(placed.allSatisfy { !$0.isMoving && $0.shown == log.before[ObjectIdentifier(platter)]?.shown }, "\(placed)")
        }

        /// A mitad de camino se da la vuelta desde donde se ve, contando lo que ha andado mientras se colocaba lo nuevo.
        @Test(arguments: [Move.lyricsOpen, .queueOpen]) func pressingAgainTurnsAroundFromWhereItIs(_ move: Move) async throws {
            let (mounted, root) = try await mount()
            defer { close(mounted) }
            let button = try #require(views(in: mounted).last), start = button.convert(button.bounds, to: nil).minX
            let platter = try #require(glass(of: button))
            func x() -> CGFloat { platter.presentation()?.frame.minX ?? start }
            let first = x()
            press(move, root)
            #expect(await wait { first - x() > 40 })
            let log = try #require(DeliveryLog(mounted.window))
            defer { log.stop() }
            let turn = x()
            press(move, root)
            #expect(await wait { !log.deliveries.isEmpty })
            let from = try #require((platter.animation(forKey: "position") as? CABasicAnimation)?.fromValue as? CGPoint).x - platter.bounds.width * platter.anchorPoint.x
            // Si al mirar ya había llegado, sale del final.
            let end = first - QueuePanel.width
            #expect(from < turn && from > end - 1 || abs(turn - end) < 1 && abs(from - end) < 1, "sale de \(from), y al pulsar estaba en \(turn)")
            #expect(await arrives(mounted, root, log))
            #expect(abs(platter.frame.minX - first) < 1)
        }

        /// Con «Reducir movimiento» la columna se funde y lo demás cambia de sitio sin moverse, en la misma entrega.
        @Test(arguments: [Move.lyricsOpen, .queueOpen]) func withReducedMotionNothingSlides(_ move: Move) async throws {
            let (mounted, root) = try await mount()
            defer { close(mounted) }
            root.reducesMotion = true
            let log = try #require(DeliveryLog(mounted.window))
            defer { log.stop() }
            press(move, root)
            let column = try #require(column(in: mounted))
            #expect(await wait { !log.deliveries.isEmpty })
            #expect(!column.isHidden && column.layer?.animation(forKey: "opacity") != nil && !isMoving(mounted))
        }

        private func still(_ mounted: Mounted) async {
            func frames() -> [CGRect] { mounted.views(NSView.self).map(\.frame) }
            var last = frames(), same = 0
            _ = await mounted.until {
                let now = frames()
                (same, last) = (now == last ? same + 1 : 0, now)
                return same > 4
            }
        }
    }
}
