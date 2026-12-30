import SwiftUI

extension View {
    /// Cristal del sistema para una superficie que no es un botón; los botones usan
    /// `.buttonStyle(.glass)`. `isInteractive`, para el que ya trae su propio estilo (la estrella).
    /// Con `PRESTO_FLAT_GLASS=1` pinta un color liso: con la pantalla bloqueada las capturas no
    /// pueden incluir el cristal y su contenido sale con colores falsos.
    @ViewBuilder func floatingGlass(_ shape: some InsettableShape, isInteractive: Bool = false) -> some View {
        if FlatGlass.isEnabled {
            background(.background.secondary, in: shape)
                .overlay { shape.strokeBorder(.primary.opacity(0.15), lineWidth: 0.5) }
        } else {
            glassEffect(isInteractive ? .regular.interactive() : .regular, in: shape)
        }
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
