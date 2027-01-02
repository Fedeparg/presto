import Observation

/// Historial de navegación: una pila de páginas con posición, como la de un navegador.
/// La primera entrada es siempre la sección elegida en la barra lateral.
@MainActor
@Observable
public final class NavigationModel {
    /// Visita a una ruta. Dos visitas a la misma ruta son entradas distintas,
    /// cada una con su posición de scroll.
    public struct Entry: Identifiable, Hashable, Sendable {
        public let id: Int
        public let route: Route
    }

    public private(set) var entries: [Entry]
    public private(set) var index = 0
    @ObservationIgnored private var nextID = 1

    /// Entradas que se guardan como mucho; las más antiguas se olvidan (salvo la sección).
    static let maximumEntries = 100

    public init(section: Route = .home) {
        entries = [Entry(id: 0, route: section)]
    }

    public var current: Entry { entries[index] }
    /// Sección de la barra lateral de la que cuelga el historial.
    public var section: Route { entries[0].route }
    public var canGoBack: Bool { index > 0 }
    public var canGoForward: Bool { index < entries.count - 1 }

    /// Abre una página encima de la actual y descarta lo que hubiera por delante.
    /// Devuelve `false` si ya se estaba en esa ruta.
    @discardableResult
    public func open(_ route: Route) -> Bool {
        guard route != current.route else { return false }
        var updated = Array(entries[...index])
        updated.append(makeEntry(route))
        if updated.count > Self.maximumEntries { updated.remove(at: 1) }
        entries = updated
        index = updated.count - 1
        return true
    }

    /// Elige una sección de la barra lateral: el historial empieza de nuevo en ella.
    /// Devuelve `false` si ya se estaba en su primera página.
    @discardableResult
    public func select(section route: Route) -> Bool {
        guard route != section || index > 0 else { return false }
        begin(in: route)
        return true
    }

    /// Forgets everything opened from the section and stays on its first page, which is still the same visit.
    func returnToSection() {
        index = 0
        entries = [entries[0]]
    }

    /// Olvida el historial y empieza en esa sección, aunque ya se estuviera en ella: es una visita nueva.
    public func restart(section route: Route) {
        begin(in: route)
    }

    @discardableResult
    public func goBack() -> Bool {
        guard canGoBack else { return false }
        index -= 1
        return true
    }

    @discardableResult
    public func goForward() -> Bool {
        guard canGoForward else { return false }
        index += 1
        return true
    }

    /// Primero la posición: entre un cambio y otro SwiftUI puede ponerse al día y pedir `current`, y con la pila ya corta
    /// y la posición de antes, la app se cerraba.
    private func begin(in section: Route) {
        index = 0
        entries = [makeEntry(section)]
    }

    private func makeEntry(_ route: Route) -> Entry {
        defer { nextID += 1 }
        return Entry(id: nextID, route: route)
    }
}
