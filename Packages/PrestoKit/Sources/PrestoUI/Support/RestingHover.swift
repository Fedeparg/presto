import SwiftUI

extension View {
    /// Como `onHover`, pero lo que pasa por debajo del ratón mientras la página se mueve no cuenta: se avisa de lo que
    /// queda debajo al pararse.
    ///
    /// Para desplazarse hay que tener el ratón encima. Con `onHover`, cada fila que cruzaba por debajo montaba sus
    /// botones, su menú y sus enlaces, y los quitaba en el fotograma siguiente: en una playlist se perdía la mitad de
    /// los fotogramas (`docs/fases/fase-10-fluidez.md`).
    func onRestingHover(perform action: @escaping @MainActor (Bool) -> Void) -> some View { modifier(RestingHover(action: action)) }
}

private struct RestingHover: ViewModifier {
    let action: @MainActor (Bool) -> Void
    /// El `body` no lo lee, así que usarlo no repinta nada.
    @State private var gate = HoverGate()

    func body(content: Content) -> some View {
        content
            .onHover { gate.hover($0, perform: action) }
            // Si la fila se va con el ratón encima, el aviso que esperaba ya no es de nadie.
            .onDisappear { gate.forget() }
    }
}

/// Cuándo se dice que el ratón está encima de algo.
@MainActor
final class HoverGate {
    /// Lo que tiene que llevar parada la página.
    static let pause = Duration.milliseconds(100)

    private let isMoving: @MainActor () -> Bool
    private let stop: @MainActor () async -> Void
    private var wait: Task<Void, Never>?
    /// Se ha dicho que está encima y aún no que se ha ido.
    private var isInside = false

    nonisolated init(
        isMoving: @escaping @MainActor () -> Bool = { MotionSettings.shared.hasScrolled(within: HoverGate.pause) },
        stop: @escaping @MainActor () async -> Void = { await MotionSettings.shared.settled(for: HoverGate.pause) }
    ) { (self.isMoving, self.stop) = (isMoving, stop) }

    func hover(_ inside: Bool, perform action: @escaping @MainActor (Bool) -> Void) {
        forget()
        guard inside else {
            if isInside { action(false) }
            isInside = false
            return
        }
        guard isMoving() else { return enter(action) }
        wait = Task { [weak self, stop] in
            await stop()
            if !Task.isCancelled { self?.enter(action) }
        }
    }

    func forget() {
        wait?.cancel()
        wait = nil
    }

    private func enter(_ action: @MainActor (Bool) -> Void) {
        isInside = true
        action(true)
    }
}
