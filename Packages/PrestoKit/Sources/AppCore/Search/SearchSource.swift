import Foundation
import MusicAPI
import PrestoUI

/// Lo que se ofrece mientras se escribe en el buscador.
public enum SearchSuggestion: Hashable, Sendable {
    /// Texto que buscar (`search`) y cómo enseñarlo (`display`).
    case term(search: String, display: String)
    /// Álbum, artista, canción o playlist al que ir directamente. Una canción no tiene `route`, sino `playable`.
    case item(MediaCard)
}

/// Datos del buscador. Las categorías que se ven antes de escribir son la página `Route.search`, y
/// los resultados, la página que da `results(for:)`: las dos salen de `PageSource` como cualquier otra.
@MainActor
public protocol SearchSource: AnyObject {
    /// Sugerencias para lo que hay escrito. Se puede llamar con cada pulsación: cada llamada cancela
    /// la anterior, que termina con `CancellationError`. Sin texto devuelve una lista vacía y no pide nada.
    func suggestions(for text: String) async throws -> [SearchSuggestion]
    /// Página con los resultados de buscar ese texto, o `nil` si está vacío.
    func results(for text: String) -> Route?
}

@MainActor
public final class LiveSearchSource: SearchSource {
    private struct Key: Hashable { let context: APIContext; let term: String }

    private let access: APIAccess
    /// Pausa antes de pedir, para no lanzar una petición por letra a quien escribe rápido.
    private let delay: Duration
    private var current: Task<[SearchSuggestion], any Error>?
    /// Sugerencias ya recibidas: al borrar letras salen al instante.
    private var known: [Key: [SearchSuggestion]] = [:]
    private static let maximumKnown = 100

    init(access: APIAccess, delay: Duration = .milliseconds(80)) {
        self.access = access
        self.delay = delay
    }

    public func suggestions(for text: String) async throws -> [SearchSuggestion] {
        current?.cancel()
        current = nil
        let term = Self.normalized(text)
        guard !term.isEmpty else { return [] }
        if let context = access.context, let saved = known[Key(context: context, term: term)] { return saved }

        let task = Task { [access, delay] in
            try await Task.sleep(for: delay)
            let ready = try await access.ready()
            let suggestions = DisplayMapper.suggestions(try await ready.client.fetch(.searchSuggestions(term: term)))
            try Task.checkCancellation()
            self.remember(suggestions, for: Key(context: ready.context, term: term))
            return suggestions
        }
        current = task
        let suggestions = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        // Puede haber llegado otra llamada justo después de terminar esta.
        guard !task.isCancelled else { throw CancellationError() }
        return suggestions
    }

    public func results(for text: String) -> Route? {
        let term = Self.normalized(text)
        return term.isEmpty ? nil : ShelfSource.search(term: term).route(title: term)
    }

    private func remember(_ suggestions: [SearchSuggestion], for key: Key) {
        if known.count >= Self.maximumKnown { known = [:] }
        known[key] = suggestions
    }

    /// Sin espacios sobrantes: «  la   perla » y «la perla» son la misma búsqueda.
    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
