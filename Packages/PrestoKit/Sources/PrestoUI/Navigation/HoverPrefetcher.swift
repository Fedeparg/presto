import Foundation

/// Convierte «el ratón está encima» en avisos de precarga: uno por ruta, y solo si el
/// ratón se queda un instante, para que cruzar la pantalla no lance decenas de peticiones.
@MainActor
final class HoverPrefetcher {
    private let dwell: Duration
    private let repeatAfter: Duration
    private let prefetch: (Route) -> Void
    private var pending: (route: Route, task: Task<Void, Never>)?
    private var lastRequest: [Route: ContinuousClock.Instant] = [:]

    init(dwell: Duration = .milliseconds(50), repeatAfter: Duration = .seconds(60), prefetch: @escaping (Route) -> Void) {
        self.dwell = dwell
        self.repeatAfter = repeatAfter
        self.prefetch = prefetch
    }

    func hover(_ route: Route, isInside: Bool) {
        if isInside {
            pending?.task.cancel()
            pending = nil
            if let last = lastRequest[route], last.duration(to: .now) < repeatAfter { return }
            let task = Task { [weak self, dwell] in
                try? await Task.sleep(for: dwell)
                guard !Task.isCancelled else { return }
                self?.fire(route)
            }
            pending = (route, task)
        } else if pending?.route == route {
            pending?.task.cancel()
            pending = nil
        }
    }

    private func fire(_ route: Route) {
        pending = nil
        if lastRequest.count > 500 { lastRequest.removeAll() }
        lastRequest[route] = .now
        prefetch(route)
    }
}
