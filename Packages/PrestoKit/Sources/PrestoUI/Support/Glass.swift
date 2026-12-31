import SwiftUI

extension View {
    /// El cristal del sistema (`Glass.regular`) para una superficie de la app que flota y no es un botón; los botones
    /// usan `.buttonStyle(.glass)`. `isInteractive`, para el que ya trae su propio estilo (la estrella).
    ///
    /// Lo transparente que se ve lo decide quien usa el Mac, en Ajustes del Sistema > Aspecto: el sistema se lo aplica
    /// solo a este material y no hay API para leerlo. Por eso todo lo que flota pasa por aquí y nada lleva detrás un
    /// desenfoque ni un tinte propios: taparían lo que se ha elegido.
    /// https://developer.apple.com/design/human-interface-guidelines/materials
    func floatingGlass(_ shape: some InsettableShape, isInteractive: Bool = false) -> some View {
        modifier(FloatingGlass(shape: shape, isInteractive: isInteractive))
    }

    /// Fondo de un panel lateral. Lo pone la columna del sistema (`inspector`): esto solo sirve
    /// para las capturas sin cristal.
    @ViewBuilder func panelMaterial() -> some View {
        if FlatGlass.isEnabled {
            background { Rectangle().fill(.background.secondary).ignoresSafeArea() }
        } else {
            self
        }
    }
}

private enum FlatGlass {
#if PRESTO_PUBLICA
    static let isEnabled = false
#else
    static let isEnabled = ProcessInfo.processInfo.environment["PRESTO_FLAT_GLASS"] == "1"
#endif
}

/// Con «Reducir transparencia», opaco: el sistema solo promete adaptar los componentes estándar, y estas superficies
/// son de la app. Con `PRESTO_FLAT_GLASS=1`, un color liso: con la pantalla bloqueada las capturas no pueden incluir
/// el cristal y su contenido sale con colores falsos.
private struct FloatingGlass<Surface: InsettableShape>: ViewModifier {
    let shape: Surface
    let isInteractive: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency || FlatGlass.isEnabled {
            content
                .background(.background.secondary, in: shape)
                .overlay { shape.strokeBorder(.separator, lineWidth: 1) }
        } else {
            content.glassEffect(isInteractive ? .regular.interactive() : .regular, in: shape)
        }
    }
}
