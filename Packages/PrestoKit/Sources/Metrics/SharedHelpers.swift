import CoreGraphics
import Foundation

extension Duration {
    /// En milisegundos, con decimales: la unidad de todas las medidas.
    public var milliseconds: Double { Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15 }
}

public enum ScreenLock {
    /// La sesión está bloqueada (nadie delante): las ventanas no se componen en pantalla y las animaciones no avanzan.
    public static var isLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
