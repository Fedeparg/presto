import AppKit

/// Un elemento del árbol de accesibilidad de la propia app: lo mismo que recibe VoiceOver, leído
/// desde dentro del proceso, sin permisos ni ponerse delante. Lo que no dice es cómo suena.
@MainActor
struct AccessibleElement {
    let object: NSObject

    var role: String { string("accessibilityRole") }
    var label: String { string("accessibilityLabel") }
    /// Con el estilo que tenga el texto fuera.
    var title: String { (read("accessibilityTitle") as? NSAttributedString)?.string ?? string("accessibilityTitle") }
    var value: String { string("accessibilityValue") }
    var actions: [NSAccessibilityCustomAction] { read("accessibilityCustomActions") as? [NSAccessibilityCustomAction] ?? [] }
    var children: [AccessibleElement] { (read("accessibilityChildren") as? [NSObject] ?? []).map(AccessibleElement.init) }
    var isSelected: Bool {
        object.responds(to: #selector(NSAccessibilityProtocol.isAccessibilitySelected)) && (object.value(forKey: "accessibilitySelected") as? NSNumber)?.boolValue == true
    }
    var frame: CGRect { (object.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue ?? .zero }

    /// La acción por defecto: la de VO-Espacio.
    func press() { object.perform(#selector(NSAccessibilityProtocol.accessibilityPerformPress)) }

    func perform(_ action: NSAccessibilityCustomAction) {
        if let handler = action.handler { _ = handler() } else if let target = action.target, let selector = action.selector { _ = target.perform(selector, with: action) }
    }

    var description: String { "[\(role)] «\(label)», «\(value)», acciones: \(actions.map(\.name))" }

    static func find(in window: NSWindow, _ matches: (AccessibleElement) -> Bool) -> [AccessibleElement] {
        window.contentView.map { find(in: $0, matches) } ?? []
    }

    static func find(in view: NSView, _ matches: (AccessibleElement) -> Bool) -> [AccessibleElement] {
        var found: [AccessibleElement] = []
        func visit(_ element: AccessibleElement, _ depth: Int) {
            guard depth < 60 else { return }
            if matches(element) { found.append(element) }
            for child in element.children { visit(child, depth + 1) }
        }
        visit(AccessibleElement(object: view), 0)
        return found
    }

    /// SwiftUI no monta el árbol hasta que alguien lo pide. Es lo que pone VoiceOver al arrancar.
    static func enable() {
        NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber, with: "AXEnhancedUserInterface")
    }

    private func read(_ name: String) -> Any? {
        let selector = NSSelectorFromString(name)
        return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
    }

    private func string(_ name: String) -> String { read(name).map { "\($0)" } ?? "" }
}

/// El mismo árbol por la API que usan las tecnologías de asistencia, que es por donde lo lee VoiceOver.
extension AXUIElement {
    func value(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success ? value : nil
    }

    /// Él y lo que cuelga de él, en orden de lectura. Con `visit` a `false` no se baja a sus hijos.
    func walk(depth: Int = 0, _ visit: (AXUIElement) -> Bool) {
        guard depth < 60, visit(self) else { return }
        for child in value(kAXChildrenAttribute) as? [AXUIElement] ?? [] { child.walk(depth: depth + 1, visit) }
    }
}
