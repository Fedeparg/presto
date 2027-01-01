import SwiftUI

/// Se ha pedido una canción y tarda en sonar.
///
/// Casi todas suenan en menos de dos segundos, y ahí no sale nada: que ya se vea la canción nueva es la respuesta al
/// clic. Una señal que aparece y se va con cada una distrae, y al irse fundiéndose decía «cargando» con la música sonando.
struct LoadingSign: View {
    var body: some View {
        ProgressView()
            .controlSize(.mini)
            // Es una vista de AppKit: sin esto se queda los clics.
            .allowsHitTesting(false)
            // Ya lo dice la canción.
            .accessibilityHidden(true)
            // Entra fundiéndose y se va de golpe: en cuanto suena, deja de ser verdad.
            .transition(.asymmetric(insertion: .opacity, removal: .identity))
    }
}

/// Lo que se espera antes de decir que tarda. Es una espera y no una duración para que las pruebas decidan cuándo acaba.
struct LoadingPatience: Sendable {
    let wait: @MainActor @Sendable () async -> Void

    /// La primera canción tras abrir la app llega a tardar 1,5 s (medido): con ese plazo, la señal saldría justo para irse.
    static let standard = LoadingPatience { try? await Task.sleep(for: .seconds(2)) }
}

extension EnvironmentValues {
    @Entry var loadingPatience = LoadingPatience.standard
}

extension View {
    /// Pone `isLong` cuando la carga se alarga. Que haya acabado lo sabe antes quien pinta: hay que mirar las dos cosas.
    ///
    /// Cuenta desde que dejó de sonar algo, no desde cada canción: de la tarjeta pulsada a su primera canción, o pasando
    /// varias seguidas, la espera es una.
    func noticesLongWait(_ isLoading: Bool, isLong: Binding<Bool>) -> some View { modifier(LongWaitNotice(isLoading: isLoading, isLong: isLong)) }
}

private struct LongWaitNotice: ViewModifier {
    let isLoading: Bool
    @Binding var isLong: Bool
    @Environment(\.loadingPatience) private var patience
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.task(id: isLoading) {
            isLong = false
            guard isLoading else { return }
            await patience.wait()
            // Al salir le quita algo de sitio al título.
            if !Task.isCancelled { withAnimation(PlayerMotion.moving(PlayerMotion.control, reduceMotion: reduceMotion)) { isLong = true } }
        }
    }
}
