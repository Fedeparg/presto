import SwiftUI

extension View {
    /// Cristal del sistema para una superficie que no es un botón; los botones usan
    /// `.buttonStyle(.glass)`. Con `PRESTO_FLAT_GLASS=1` pinta un color liso: con la pantalla
    /// bloqueada las capturas no pueden incluir el cristal y su contenido sale con colores falsos.
    @ViewBuilder func floatingGlass(_ shape: some InsettableShape) -> some View {
        if FlatGlass.isEnabled {
            background(.background.secondary, in: shape)
                .overlay { shape.strokeBorder(.primary.opacity(0.15), lineWidth: 0.5) }
        } else {
            glassEffect(.regular, in: shape)
        }
    }

    /// Fondo translúcido de un panel lateral, que llega hasta los bordes de la ventana.
    @ViewBuilder func panelMaterial() -> some View {
        if FlatGlass.isEnabled {
            background { Rectangle().fill(.background.secondary).ignoresSafeArea() }
        } else {
            background { Rectangle().fill(.regularMaterial).ignoresSafeArea() }
        }
    }
}

private enum FlatGlass {
    static let isEnabled = ProcessInfo.processInfo.environment["PRESTO_FLAT_GLASS"] == "1"
}
