import AppKit
import Metrics
import PrestoUI
import QuartzCore

/// Cuántas veces pinta Presto en el segundo que sigue a cambiar de canción, y cuánto cambia en cada una.
///
/// Con música de verdad, el servidor de ventanas va lento justo entonces y cada envío tarda 100–150 ms en salir, con el
/// hilo principal parado. Aquí no suena nada y cada uno tarda una décima de milisegundo: por eso se cuentan, en vez de
/// medir lo que tardan. Lo que anima Core Animation en el servidor es un envío; lo que anima SwiftUI, uno por fotograma.
@MainActor
enum SongPaintSelfTest {
    private static var player: PreviewPlayer { .shared }
    private static let isVerbose = ProcessInfo.processInfo.environment["PRESTO_SONG_PAINT"] == "1"

    static func run() async {
        guard PaintCounter.shared.start() else { return SelfTest.skip("lo que se pinta al cambiar de canción", "este macOS ya no tiene lo que se cuenta") }
        UIAutomation.disablesAnimations = false
        UIAutomation.isWindowVisible = true
        UIAutomation.isAppActive = true
        defer { UIAutomation.disablesAnimations = true }
        player.fillQueue(60)
        await SelfTest.pause(1500)
        await change("sin nada abierto, «siguiente»", atMost: songLimit, player.model.actions.next!)
        UIAutomation.toggleQueue()
        await change("con la cola abierta, «siguiente»", atMost: songLimit, player.model.actions.next!)
        UIAutomation.toggleQueue()
        player.lyrics.forced = .word
        UIAutomation.toggleLyrics()
        // La canción nueva coloca su letra, a veces la recorre, y las filas que no se ven entran después en unas cuatro tandas.
        await change("con la letra abierta, «siguiente»", atMost: songLimit + 5, player.model.actions.next!)
        await change("la letra por sílabas, sola", atMost: lyricsLimit) {}
        player.lyrics.forced = .line
        player.model.actions.next?()
        await SelfTest.pause(4500)
        await change("la letra por líneas, sola", atMost: lyricsLimit) {}
        UIAutomation.toggleLyrics()
        player.lyrics.forced = nil
        UIAutomation.open(.album(id: "3", library: false))
        await SelfTest.pause(1500)
        var track = 42
        await change("en un álbum, pulsar una canción", atMost: songLimit) {
            PreviewSource.shared.play(PreviewData.track(track), in: .album(id: "3", library: false))
            track += 1
        }
        // El ratón camino del botón cruza filas y la línea de progreso, y la canción anterior puede estar aún arrancando.
        var row = 0
        await change("el ratón pasa a otra fila", atMost: songLimit) {
            row += 1
            SelfTest.point(x: 620, y: 420 + CGFloat(row % 3) * 60)
        }
        var isOnLine = false
        await change("el ratón entra y sale de la línea de progreso", atMost: songLimit) {
            isOnLine.toggle()
            SelfTest.point(x: 760, y: isOnLine ? PlayerSelfTest.Bar.lineY : 600)
        }
        SelfTest.point(x: 2, y: 2)
        await change("pausar y seguir, sin el botón", atMost: songLimit, player.model.actions.togglePlayPause!)
        for (name, x) in [("el botón «siguiente»", PlayerSelfTest.Bar.next), ("el botón de reproducir y pausar", PlayerSelfTest.Bar.play), ("el botón de aleatorio", PlayerSelfTest.Bar.shuffle)] {
            await change(name, atMost: buttonLimit) { SelfTest.click(x: x, y: PlayerSelfTest.Bar.y) }
        }
        if SelfTest.savesShots {
            // Una captura por pulsación: tardan demasiado para hacer varias en una.
            for (name, x) in [("siguiente", PlayerSelfTest.Bar.next), ("pausa", PlayerSelfTest.Bar.play)] {
                player.fillQueue(60)
                for delay in stride(from: 0, to: 360, by: 30) {
                    await SelfTest.pause(600)
                    SelfTest.click(x: x, y: PlayerSelfTest.Bar.y)
                    await SelfTest.pause(delay)
                    SelfTest.shot("boton-\(name)-\(delay)")
                }
            }
        }
        player.fillQueue(60)
        await MiniPlayerSelfTest.toggle()
        await change("con el minirreproductor abierto, «siguiente»", player.model.actions.next!)
        await change("con el minirreproductor abierto, pausar y seguir", player.model.actions.togglePlayPause!)
        await MiniPlayerSelfTest.toggle()
    }

    /// En los dos segundos entran cuatro pasos de la línea de progreso, que no son del cambio.
    private static let songLimit = 9
    /// Más un cambio de línea o dos, con lo que tarda en asentarse cada uno.
    private static let lyricsLimit = 16
    /// Lo que se mueve en el botón pulsado lo lleva el servidor: con una animación de SwiftUI eran unos 40.
    private static let buttonLimit = 9

    private static func change(_ name: String, atMost limit: Int? = nil, _ action: @escaping () -> Void) async {
        await SelfTest.pause(2500)
        var counts: [Int] = [], busy: [Int] = []
        for round in 0..<3 {
            PaintCounter.shared.reset()
            BodyCount.reset()
            action()
            await SelfTest.pause(2000)
            let paints = PaintCounter.shared.paints
            counts.append(paints.count)
            busy.append(Int(PaintCounter.shared.busy))
            if isVerbose, round == 1 { PaintCounter.shared.describe(name) }
        }
        print("  \(name): \(counts) pintados en 2 s, hilo principal parado \(busy) ms")
        // La mediana: con el Mac ocupado, otra cosa de la ventana puede caer dentro de una de las tres.
        if let limit { SelfTest.check("\(name): \(limit) pintados como mucho", counts.sorted()[1] <= limit) }
        if isVerbose { print("      [\(BodyCount.counts.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))]") }
    }
}

/// Cuenta los envíos de Core Animation de la ventana de la prueba, y las capas que lleva cada uno.
///
/// Con un método privado de QuartzCore (`-[CALayer _didCommitLayer:]`): solo aquí, la app no lo toca.
@MainActor
final class PaintCounter {
    struct Paint {
        /// Milisegundos desde el cambio.
        var time: Double
        var layers: [String: Int]
    }

    static let shared = PaintCounter()
    private(set) var paints: [Paint] = []
    private var origin = CACurrentMediaTime()
    private var layers: [String: Int] = [:]
    private var isOn = false
    private var woke = CACurrentMediaTime()
    /// Milisegundos que el hilo principal ha estado sin atender más de un fotograma seguido.
    private(set) var busy = 0.0
    /// Cada una de esas vueltas: cuándo empezó y cuánto duró.
    private var turns: [(start: Double, length: Double)] = []

    func reset() {
        busy = 0
        turns = []
        paints = []
        layers = [:]
        origin = CACurrentMediaTime()
    }

    func start() -> Bool {
        if isOn { return true }
        let selector = NSSelectorFromString("_didCommitLayer:")
        guard let method = class_getInstanceMethod(CALayer.self, selector) else { return false }
        typealias Call = @convention(c) (CALayer, Selector, UnsafeRawPointer?) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Call.self)
        let counting: @convention(block) (CALayer, UnsafeRawPointer?) -> Void = { layer, transaction in
            if Thread.isMainThread { MainActor.assumeIsolated { PaintCounter.shared.note(layer) } }
            original(layer, selector, transaction)
        }
        method_setImplementation(method, imp_implementationWithBlock(counting))
        let waking = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue, true, 0) { _, _ in
            MainActor.assumeIsolated { PaintCounter.shared.woke = CACurrentMediaTime() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), waking, .commonModes)
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { _, _ in
            MainActor.assumeIsolated { PaintCounter.shared.turnEnded() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        isOn = true
        return true
    }

    private func note(_ layer: CALayer) {
        var place = "", top: CALayer = layer, chain = ""
        while let parent = top.superlayer { top = parent }
        if top !== layer { let f = layer.convert(layer.bounds, to: top); place = "\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))×\(Int(f.height))" }
        var up: CALayer? = layer
        for _ in 0..<3 { if let l = up { chain += " < " + name(l); up = l.superlayer } }
        layers[place + chain, default: 0] += 1
    }

    private func name(_ layer: CALayer) -> String {
        let type = String(describing: Swift.type(of: layer))
        let owner = layer.delegate.map { String(describing: Swift.type(of: $0)).prefix(60) } ?? ""
        let filters = (layer.filters?.isEmpty == false || layer.backgroundFilters?.isEmpty == false) ? "+filtros" : ""
        return type + (owner.isEmpty ? "" : "(\(owner))") + filters + (layer.animationKeys().map { "{\($0.joined(separator: ","))}" } ?? "")
    }

    private func turnEnded() {
        let turn = (CACurrentMediaTime() - woke) * 1000
        if turn > 16, woke >= origin {
            busy += turn
            turns.append(((woke - origin) * 1000, turn))
        }
        guard !layers.isEmpty else { return }
        paints.append(Paint(time: (CACurrentMediaTime() - origin) * 1000, layers: layers))
        layers = [:]
    }

    func describe(_ name: String) {
        print("\n  === \(name): \(paints.count) pintados, capas")
        print("      tiempos: \(paints.map { "\(Int($0.time))/\($0.layers.values.reduce(0, +))" }.joined(separator: " "))")
        print("      vueltas largas: \(turns.map { "\(Int($0.start))+\(Int($0.length))" }.joined(separator: " "))")
        var total: [String: (n: Int, first: Double, last: Double)] = [:]
        for paint in paints { for (key, count) in paint.layers { var t = total[key] ?? (0, paint.time, 0); t.n += count; t.last = paint.time; total[key] = t } }
        for (key, value) in total.sorted(by: { $0.value.n > $1.value.n }).prefix(45) { print("      \(value.n)  [\(Int(value.first))–\(Int(value.last))]  \(key)") }
    }
}
