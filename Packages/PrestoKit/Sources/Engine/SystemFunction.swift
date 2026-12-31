import Foundation
import ObjectiveC

/// Mira que una función interna del sistema siga siendo como se espera, antes de llamarla.
///
/// No basta con que exista: si devolviera un número, tomarlo por un objeto cerraría la app; y leer una variable con
/// `value(forKey:)` lanza una excepción de Objective-C, que Swift no puede recoger, en cuanto deja de ser un objeto.
enum SystemFunction {
    /// No recibe nada y devuelve un objeto.
    static let getter = "@@:"

    static func has(_ method: Method?, _ signature: String) -> Bool {
        guard let method, let encoding = method_getTypeEncoding(method) else { return false }
        // Los números son dónde va cada parámetro, no de qué tipo es.
        return String(cString: encoding).filter { !$0.isNumber } == signature
    }

    static func has(_ object: NSObject, _ selector: Selector, _ signature: String) -> Bool {
        has(class_getInstanceMethod(object_getClass(object), selector), signature)
    }

    /// El objeto que da una función de la clase, como `applicationMusicPlayer`.
    static func object(from type: NSObject.Type, _ selector: Selector) -> NSObject? {
        guard has(class_getClassMethod(type, selector), getter) else { return nil }
        return type.perform(selector)?.takeUnretainedValue() as? NSObject
    }

    /// El objeto que hay en una variable. `nil` si no la tiene o es de otro tipo; las de Swift no dicen de cuál son.
    static func object(in owner: NSObject, variable: String) -> NSObject? {
        guard let variable = class_getInstanceVariable(object_getClass(owner), variable), let encoding = ivar_getTypeEncoding(variable),
              String(cString: encoding).hasPrefix("@")
        else { return nil }
        return object_getIvar(owner, variable) as? NSObject
    }
}
