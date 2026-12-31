import Foundation
@testable import PrestoUI

/// Espera a que se cumpla algo que depende de otras tareas. Devuelve si se ha cumplido.
///
/// El plazo son vueltas y no segundos, y cada una pasa por la cola de lo menos urgente: con el Mac ocupado tardan
/// más las dos cosas a la vez.
@MainActor
@discardableResult
func eventually(turns: Int = 500, _ condition: () -> Bool) async -> Bool {
    for _ in 0..<turns {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
        await withCheckedContinuation { turn in Task.detached(priority: .background) { turn.resume() } }
    }
    return condition()
}

/// Unas preferencias que solo viven en la memoria de la prueba.
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]

    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
}

extension UserDefaults {
    static func temporary() -> UserDefaults { MemoryDefaults() }
}

/// Una fuente que no le pide nada a nadie: cada página es `content`, o ninguna ha llegado. Apunta lo que se le
/// manda reproducir.
@MainActor
final class EmptySource: PageSource {
    private let content: PageContent?
    private(set) var played: [(id: String, route: Route)] = []

    init(_ content: PageContent? = nil) { self.content = content }

    func cachedState(for route: Route) -> PageState? { content.map { PageState(content: $0) } }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) { played.append((track.id, route)) }
}
