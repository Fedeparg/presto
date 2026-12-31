import AppKit

/// Desplaza con los mismos eventos que manda un trackpad: el gesto con sus fases.
///
/// Salen de otro hilo y a su hora, 120 por segundo, atienda o no el principal: como los de verdad, si la app se
/// atasca se acumulan. No mueven el puntero ni salen de la app.
@MainActor
enum ScrollDriver {
    enum Gesture {
        /// Los dedos sin soltarse, a tantos puntos por segundo.
        case drag(speed: Double, seconds: Double)
        /// Un golpe: acelera una décima de segundo y sigue cada vez más despacio. Va todo como dedos sin soltarse: AppKit
        /// no hace caso del impulso de un evento hecho aquí. Para la página es lo mismo, una posición nueva por fotograma.
        case flick(speed: Double)
    }

    private struct Step: Sendable {
        var at: Double
        var delta: Double
        var phase: Int64 = 0
    }

    private struct Box: @unchecked Sendable {
        let event: NSEvent
        let app: NSObject
    }

    private static let rate = 120.0
    /// Lo que tarda el impulso en bajar a un tercio.
    private static let decay = 0.4
    /// Fases de un evento de desplazamiento.
    private static let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4

    private static func steps(_ gesture: Gesture) -> [Step] {
        var steps: [Step] = []
        func add(_ delta: Double, phase: Int64 = 0) { steps.append(Step(at: Double(steps.count) / rate, delta: delta, phase: phase)) }
        switch gesture {
        case .drag(let speed, let seconds):
            for index in 0..<Int(seconds * rate) { add(speed / rate, phase: index == 0 ? began : changed) }
            add(0, phase: ended)
        case .flick(let speed):
            let count = Int(0.1 * rate)
            for index in 0..<count { add(speed / rate * Double(index + 1) / Double(count), phase: index == 0 ? began : changed) }
            var current = speed
            while abs(current) > 60 {
                add(current / rate, phase: changed)
                current *= exp(-1 / rate / decay)
            }
            add(0, phase: ended)
        }
        return steps
    }

    /// Manda el gesto entero y vuelve cuando ha salido el último evento.
    /// - Parameters:
    ///   - place: dónde está el puntero, desde arriba a la izquierda de la ventana.
    ///   - isUp: hacia el principio de la página.
    /// - Returns: el instante en el que salió el primero.
    static func run(_ gesture: Gesture, at place: CGPoint, in window: NSWindow, isUp: Bool = false) async -> Double {
        let content = window.contentView!
        let inWindow = CGPoint(x: place.x, y: content.bounds.height - place.y)
        let onScreen = window.convertPoint(toScreen: inWindow)
        // Los eventos del sistema cuentan desde arriba de la primera pantalla.
        let location = CGPoint(x: onScreen.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - onScreen.y)
        let steps = steps(gesture), number = window.windowNumber
        let first = FrameMonitor.now + 0.02
        let boxes = steps.compactMap { step in event(step, isUp: isUp, location: location, inWindow: CGPoint(x: place.x, y: place.y), window: number).map { (step.at, Box(event: $0, app: NSApp)) } }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let thread = Thread {
                for (at, box) in boxes {
                    let wait = first + at - CACurrentMediaTime()
                    if wait > 0 { usleep(UInt32(wait * 1_000_000)) }
                    // `postEvent(_:atStart: false)`, que se puede llamar desde cualquier hilo aunque Swift lo crea del principal.
                    _ = box.app.perform(#selector(NSApplication.postEvent(_:atStart:)), with: box.event, with: nil)
                }
                done.resume()
            }
            thread.qualityOfService = .userInteractive
            thread.start()
        }
        return first
    }

    /// Dónde cae dentro de la ventana, desde arriba. En un evento de verdad lo pone el servidor de ventanas; en uno hecho
    /// aquí no hay función pública, y sin él AppKit lo da por caído fuera. Solo existe en esta app de pruebas.
    private static let setWindowLocation: (@convention(c) (CGEvent, CGPoint) -> Void)? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation").map {
        unsafeBitCast($0, to: (@convention(c) (CGEvent, CGPoint) -> Void).self)
    }

    private static func event(_ step: Step, isUp: Bool, location: CGPoint, inWindow: CGPoint, window: Int) -> NSEvent? {
        let delta = isUp ? step.delta : -step.delta
        guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(delta.rounded()), wheel2: 0, wheel3: 0) else { return nil }
        event.location = location
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: delta / 10)
        event.setDoubleValueField(.scrollWheelEventPointDeltaAxis1, value: delta)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: step.phase)
        // La ventana de debajo del puntero, que es a la que van.
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window))
        if let field = CGEventField(rawValue: 51) { event.setIntegerValueField(field, value: Int64(window)) }
        setWindowLocation?(event, inWindow)
        return NSEvent(cgEvent: event)
    }
}
