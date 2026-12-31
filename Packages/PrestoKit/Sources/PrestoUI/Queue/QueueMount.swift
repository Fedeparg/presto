import Foundation
import Observation

/// Si la lista de la cola está creada, en la ventana principal o en el minirreproductor.
///
/// Se quita en dos pasos: primero se queda sin filas y, cuando eso ya se ha pintado, se desmonta. Al quitar una lista
/// del sistema, AppKit puede dar por acabado un cambio de tamaño a medias y volver a pedirle las filas a SwiftUI, que
/// ya las ha soltado: ahí se cerró la app una vez (`ViewListTree.visitItem`). Sin filas no hay nada que pedir.
@MainActor
@Observable
final class QueueMount {
    enum Phase { case none, loaded, draining }

    private(set) var phase = Phase.none
    @ObservationIgnored private var removal: Task<Void, Never>?

    var isLoaded: Bool { phase != .none }
    /// También mientras se desmonta: SwiftUI pinta el panel una última vez, y las filas volverían justo entonces.
    var isEmptied: Bool { phase != .loaded }

    /// Si se estaba quitando, se queda.
    func load() {
        removal?.cancel()
        removal = nil
        if phase != .loaded { phase = .loaded }
    }

    /// - Parameter retention: cuánto se conserva antes de empezar, por si se vuelve a pedir.
    func unload(after retention: Duration = .zero) {
        guard isLoaded else { return }
        removal?.cancel()
        removal = nil
        guard retention > .zero else { return phase = .draining }
        removal = Task { [weak self] in
            try? await Task.sleep(for: retention)
            if !Task.isCancelled { self?.phase = .draining }
        }
    }

    /// La lista ya no tiene filas. Lo dice ella, y no un plazo: con la ventana tapada puede tardar.
    func emptied() {
        guard phase == .draining else { return }
        AfterCommit.run { [weak self] in
            if self?.phase == .draining { self?.phase = .none }
        }
    }
}
