import SwiftUI

/// Adónde lleva una flecha entre tarjetas colocadas en fila o en rejilla.
enum KeyboardStep {
    /// Posición siguiente, o `nil` si no hay nada en esa dirección. Una fila es una rejilla sin más filas.
    static func target(from index: Int, _ direction: MoveCommandDirection, columns: Int, count: Int) -> Int? {
        let target: Int
        switch direction {
        case .left: target = index - 1
        case .right: target = index + 1
        case .up: target = index - columns
        case .down: target = index + columns
        @unknown default: return nil
        }
        return (0..<count).contains(target) ? target : nil
    }

    /// Desplazamiento de una fila que deja entera a la vista una tarjeta, moviéndola lo mínimo.
    static func offset(revealing index: Int, from offset: CGFloat, step: CGFloat, itemWidth: CGFloat, visibleWidth: CGFloat) -> CGFloat {
        let start = CGFloat(index) * step
        return min(max(offset, start + itemWidth - visibleWidth), start)
    }
}
