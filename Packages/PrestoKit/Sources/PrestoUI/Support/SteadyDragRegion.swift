import SwiftUI

extension View {
    /// Para lo que se mueve solo dentro de la ventana: cuenta como un rectángulo fijo al calcular por qué zona se
    /// arrastra.
    ///
    /// Con la barra de título transparente, AppKit mira también lo que hay debajo, y SwiftUI le contesta con cada vista de
    /// dentro de una lista o de un `ScrollView`, aunque esté lejos de la barra. Desde entonces, quitar o mover una de ellas
    /// (una fila, al pasar de canción) hace que lo calcule otra vez y se lo mande al servidor de ventanas, y lo siguiente
    /// que se pinta espera a que conteste. Al cambiar de canción el servidor tarda hasta un segundo, y eso se quedaba
    /// parada la ventana.
    ///
    /// Con una forma propia, SwiftUI da ese rectángulo y no pregunta por lo de dentro. Ni lo que se ve ni la zona de
    /// arrastre cambian: está medido en `docs/fases/fase-10-paron.md`, y lo vigila `DragRegionSelfTest`.
    func steadyDragRegion() -> some View { contentShape(Rectangle()) }
}
