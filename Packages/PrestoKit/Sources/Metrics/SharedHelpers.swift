#if !PRESTO_PUBLICA
import CoreGraphics
#endif
import Foundation

extension Duration {
    /// En milisegundos, con decimales: la unidad de todas las medidas.
    public var milliseconds: Double { Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15 }
}

// Solo lo preguntan los modos de prueba y de medida: en la compilación de publicación no hace falta.
#if !PRESTO_PUBLICA
public enum ScreenLock {
    /// La sesión está bloqueada (nadie delante): las ventanas no se componen en pantalla y las animaciones no avanzan.
    public static var isLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
#endif
