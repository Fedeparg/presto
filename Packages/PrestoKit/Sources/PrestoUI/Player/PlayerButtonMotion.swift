import SwiftUI

/// Un círculo oscuro detrás del botón mientras se aprieta, como en la barra de Música.
struct PressedCircleStyle: ButtonStyle {
    let side: CGFloat

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed
        configuration.label
            // Lo mismo que hace `.plain`.
            .opacity(isEnabled ? 1 : 0.5)
            .background {
                Circle().fill(.black.opacity(colorScheme == .dark ? 0.35 : 0.12))
                    .frame(width: side, height: side)
                    .opacity(isPressed ? 1 : 0)
                    .animation(UIAutomation.disablesAnimations ? nil : .easeOut(duration: isPressed ? 0.07 : 0.12), value: isPressed)
            }
    }
}

enum SkipDirection {
    case forward, backward
}

/// Las dos flechas de «siguiente» o «anterior» avanzan una posición: la de delante se va, la otra ocupa su sitio y detrás
/// nace una. Ningún efecto de símbolo del sistema hace eso. Quieto, es el símbolo sin tocar.
struct SkipSlide: ViewModifier, Animatable {
    let direction: SkipDirection?
    /// Posiciones avanzadas: con varias pulsaciones seguidas, las flechas siguen corriendo.
    private var position: Double

    init(direction: SkipDirection?, presses: Int) {
        (self.direction, position) = (direction, Double(presses))
    }

    nonisolated var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    /// Lo que lleva hecho del paso en el que está, de 0 a 1.
    nonisolated static func part(of position: Double) -> Double { position - position.rounded(.down) }

    func body(content: Content) -> some View {
        let part = direction == nil ? 0 : Self.part(of: position)
        let isForward = direction != .backward
        ZStack {
            content.opacity(part == 0 ? 1 : 0)
            if part > 0 {
                // La que nace, la que avanza y la que se va.
                arrow(content, isLeading: isForward).scaleEffect(part, anchor: UnitPoint(x: isForward ? 0.25 : 0.75, y: 0.5)).opacity(part)
                arrow(content, isLeading: isForward).modifier(ArrowShift(part: isForward ? part : -part))
                arrow(content, isLeading: !isForward).scaleEffect(1 - part, anchor: UnitPoint(x: isForward ? 0.75 : 0.25, y: 0.5)).opacity(1 - part)
            }
        }
    }

    private func arrow(_ content: Content, isLeading: Bool) -> some View { content.clipShape(HalfShape(isLeading: isLeading)).accessibilityHidden(true) }
}

/// Una de las dos flechas: cada una ocupa la mitad del símbolo.
private struct HalfShape: Shape {
    let isLeading: Bool

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: isLeading ? rect.minX : rect.midX, y: rect.minY, width: rect.width / 2, height: rect.height))
    }
}

/// Mueve tantas posiciones. De una flecha a la otra hay el 45 % del ancho del símbolo, medido sobre él.
private struct ArrowShift: GeometryEffect {
    let part: Double

    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: size.width * 0.45 * part, y: 0)) }
}
