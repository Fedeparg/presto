import AppKit
import SwiftUI

/// Distingue el segundo toque de un doble clic del primero de otro.
///
/// `TapGesture(count: 2)` no vale para esto en macOS: caduca siempre a los 300–330 ms, mientras que
/// el doble clic del sistema llega por defecto a los 500 y se cambia en Ajustes del Sistema.
struct DoubleTapDetector {
    /// Lo que deja el sistema entre los dos clics. SwiftUI no ofrece este ajuste.
    @MainActor static var systemInterval: TimeInterval { NSEvent.doubleClickInterval }

    private var last: Date?

    /// Apunta un toque. `true` si completa un doble clic; el siguiente empieza otro.
    mutating func tap(at date: Date = .now, within interval: TimeInterval) -> Bool {
        if let last, date >= last, date.timeIntervalSince(last) <= interval {
            self.last = nil
            return true
        }
        last = date
        return false
    }
}

extension View {
    /// Clic y doble clic como en una lista de macOS: el primero actúa en el acto, sin esperar a
    /// saber si viene otro.
    ///
    /// Va sobre la fila entera, no en un fondo aparte: en un fondo, el repintado que provoca el
    /// primer clic hacía que se perdiera el segundo. Los botones de dentro tienen prioridad.
    func onTap(select: @escaping () -> Void, doubleTap: @escaping () -> Void) -> some View {
        modifier(DoubleTapModifier(select: select, doubleTap: doubleTap))
    }
}

private struct DoubleTapModifier: ViewModifier {
    let select: () -> Void
    let doubleTap: () -> Void
    @State private var detector = DoubleTapDetector()

    func body(content: Content) -> some View {
        content.gesture(TapGesture().onEnded {
            if detector.tap(within: DoubleTapDetector.systemInterval) { doubleTap() } else { select() }
        })
    }
}
