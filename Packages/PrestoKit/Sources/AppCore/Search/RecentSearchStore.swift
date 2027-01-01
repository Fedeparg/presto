import PrestoUI
import Store

extension StateKey where Value == [RecentSearch] {
    /// Lo último abierto desde Buscar. Es de la cuenta: se borra con ella.
    static let recentSearches = StateKey("search.recents", default: [])
}

extension RecentSearches {
    /// Lo guardado en la base de Presto. Leerlo y prepararlo para guardar van fuera del hilo principal; a la red no sale nada.
    static func stored(in state: StateStore) -> RecentSearches {
        var saving: Task<Void, Never>?
        let recents = RecentSearches(load: { state.value(for: .recentSearches) }) { items in
            // De una en una: que una lista antigua no llegue detrás de otra más nueva.
            saving = Task.detached(priority: .utility) { [saving] in
                await saving?.value
                if items.isEmpty { state.remove(.recentSearches) } else { try? state.set(items, for: .recentSearches) }
            }
        }
        Task.detached(priority: .utility) { [weak recents] in
            let saved = state.value(for: .recentSearches)
            await recents?.warmUp(saved)
        }
        return recents
    }
}
