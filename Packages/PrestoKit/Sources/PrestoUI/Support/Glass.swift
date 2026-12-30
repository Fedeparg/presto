import SwiftUI

extension View {
    /// Cristal del sistema. Con `PRESTO_FLAT_GLASS=1` pinta un color liso: con la pantalla
    /// bloqueada las capturas no pueden incluir el cristal y su contenido sale con colores falsos.
    @ViewBuilder func floatingGlass(_ shape: some InsettableShape, isInteractive: Bool = false) -> some View {
        if FlatGlass.isEnabled {
            background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay { shape.strokeBorder(.primary.opacity(0.15), lineWidth: 0.5) }
        } else {
            glassEffect(isInteractive ? .regular.interactive() : .regular, in: shape)
        }
    }

    /// Fondo translúcido de un panel lateral, que llega hasta los bordes de la ventana.
    @ViewBuilder func panelMaterial() -> some View {
        if FlatGlass.isEnabled {
            background { Rectangle().fill(Color(nsColor: .controlBackgroundColor)).ignoresSafeArea() }
        } else {
            background { Rectangle().fill(.regularMaterial).ignoresSafeArea() }
        }
    }
}

private enum FlatGlass {
    static let isEnabled = ProcessInfo.processInfo.environment["PRESTO_FLAT_GLASS"] == "1"
}
