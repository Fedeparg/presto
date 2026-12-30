import AppKit
import SwiftUI

/// Distingue el segundo toque de un doble clic del primero de otro.
///
/// `TapGesture(count: 2)` no vale para esto en macOS: caduca siempre a los 300–330 ms, mientras que
/// el doble clic del sistema llega por defecto a los 500 y se cambia en Ajustes del Sistema.
struct DoubleTapDetector {
    /// El de todas las listas. Es uno solo para que un clic en otra fila, aunque sea de otra lista,
    /// corte el doble clic: con uno por fila, A, B y otra vez A reproducía A.
    @MainActor static var shared = DoubleTapDetector()

    /// Lo que deja el sistema entre los dos clics. SwiftUI no ofrece este ajuste.
    @MainActor static var systemInterval: TimeInterval { NSEvent.doubleClickInterval }

    /// Cuándo se ha dado el clic que se está atendiendo, en segundos desde el arranque.
    ///
    /// No vale la hora actual: si la app se atasca entre los dos clics, atiende el segundo tarde, y
    /// un doble clic bueno parecería lento.
    @MainActor static var clickTime: TimeInterval {
        if let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp].contains(event.type) { return event.timestamp }
        return ProcessInfo.processInfo.systemUptime
    }

    private var last: (target: AnyHashable, time: TimeInterval)?

    /// Apunta un toque. `true` si completa un doble clic: el anterior fue en el mismo sitio y dentro
    /// del plazo. El siguiente empieza otro.
    mutating func tap(on target: AnyHashable, at time: TimeInterval, within interval: TimeInterval) -> Bool {
        if let last, last.target == target, time >= last.time, time - last.time <= interval {
            self.last = nil
            return true
        }
        last = (target, time)
        return false
    }
}

extension View {
    /// Clic y doble clic como en una lista de macOS: el primero actúa en el acto, sin esperar a
    /// saber si viene otro.
    ///
    /// Va sobre la fila entera, no en un fondo aparte: en un fondo, el repintado que provoca el
    /// primer clic hacía que se perdiera el segundo. Los botones de dentro tienen prioridad.
    ///
    /// - Parameter target: qué fila es, distinta de las de las demás listas.
    func onTap(_ target: some Hashable, select: @escaping () -> Void, doubleTap: @escaping () -> Void) -> some View {
        modifier(DoubleTapModifier(target: target, select: select, doubleTap: doubleTap))
    }
}

private struct DoubleTapModifier: ViewModifier {
    let target: AnyHashable
    let select: () -> Void
    let doubleTap: () -> Void

    func body(content: Content) -> some View {
        content.gesture(TapGesture().onEnded {
            if DoubleTapDetector.shared.tap(on: target, at: DoubleTapDetector.clickTime, within: DoubleTapDetector.systemInterval) { doubleTap() } else { select() }
        })
    }
}
