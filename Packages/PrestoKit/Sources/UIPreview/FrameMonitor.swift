import AppKit
import QuartzCore

/// Mira cómo va el hilo principal mientras algo se mueve: cada vuelta suya que acaba en un fotograma, cuánto dura
/// (con la entrega a Core Animation dentro) y en qué refrescos de la pantalla no había nada nuevo que enseñar.
///
/// Lo que pasa después de entregarlo (el servidor de ventanas y la gráfica) no se ve desde aquí.
@MainActor
final class FrameMonitor: NSObject {
    struct Turn {
        var start: Double
        var end: Double
        var cpu: Double
        /// Millones de instrucciones.
        var instructions = 0.0
        /// Lo que se vigila (el desplazamiento) ha cambiado en esta vuelta.
        var isMoved: Bool

        var milliseconds: Double { (end - start) * 1000 }
    }

    private(set) var turns: [Turn] = []
    /// Los avisos de refresco de la pantalla que ha atendido el hilo principal.
    private(set) var ticks: [Double] = []
    /// Lo que dura un refresco, en segundos.
    private(set) var period = 1.0 / 120

    private var observers: [CFRunLoopObserver] = []
    private var link: CADisplayLink?
    private var open: (start: Double, cpu: Double, instructions: Double)?
    private var hasMoved = false

    nonisolated static var now: Double { CACurrentMediaTime() }
    private static var cpu: Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    func start(in window: NSWindow) {
        turns = []
        ticks = []
        let link = window.displayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        // La vuelta en la que se empieza a mirar ya está en marcha.
        open = (Self.now, Self.cpu, MainInstructions.now)
        observe([.entry, .afterWaiting, .beforeTimers, .beforeSources], order: .min) { [self] in
            if open == nil { open = (Self.now, Self.cpu, MainInstructions.now) }
        }
        observe([.beforeWaiting], order: .max) { [self] in
            guard let open else { return }
            let end = Self.now
            turns.append(Turn(start: open.start, end: end, cpu: Self.cpu - open.cpu, instructions: (MainInstructions.now - open.instructions) / 1e6, isMoved: hasMoved))
            hasMoved = false
            self.open = nil
        }
    }

    func stop() {
        link?.invalidate()
        link = nil
        observers.forEach { CFRunLoopRemoveObserver(CFRunLoopGetMain(), $0, .commonModes) }
        observers = []
    }

    /// Lo que se vigila ha cambiado: el fotograma en curso lo lleva.
    func moved() { hasMoved = true }

    @objc private func tick(_ link: CADisplayLink) {
        ticks.append(link.timestamp)
        if link.duration > 0 { period = link.duration }
    }

    private func observe(_ activities: CFRunLoopActivity, order: CFIndex, _ action: @escaping @MainActor () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities.rawValue, true, order) { _, _ in MainActor.assumeIsolated(action) }!
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        observers.append(observer)
    }
}
