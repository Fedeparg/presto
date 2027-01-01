import Foundation
import MusicAPI
import PrestoUI

/// El buscador de verdad: la biblioteca local al momento y el catálogo por la API.
@MainActor
public final class LiveSearchSource: SearchSource {
    private struct Key: Hashable { let context: APIContext; let term: String }

    public let recents: RecentSearches?
    private let access: APIAccess
    /// Pausa antes de pedir, para no lanzar una petición por letra a quien escribe rápido.
    private let delay: Duration
    private var current: Task<[SearchSuggestion], any Error>?
    /// Busca en la biblioteca local.
    private let library: @MainActor (String, Int) -> LibrarySearchContent
    /// Sugerencias ya recibidas: al borrar letras salen al instante.
    private var known: [Key: [SearchSuggestion]] = [:]
    private static let maximumKnown = 100

    init(access: APIAccess, recents: RecentSearches? = nil, delay: Duration = .milliseconds(80), library: @escaping @MainActor (String, Int) -> LibrarySearchContent = { _, _ in LibrarySearchContent() }) {
        self.library = library
        self.access = access
        self.recents = recents
        self.delay = delay
    }

    public func searchLibrary(_ text: String, limitPerKind: Int) -> LibrarySearchContent {
        let term = Self.normalized(text)
        guard !term.isEmpty else { return LibrarySearchContent() }
        var found = library(term, limitPerKind)
        if !found.songs.isEmpty { found.songsRoute = LibraryPage.searchRoute(term: term) }
        if !found.albums.isEmpty { found.albumsRoute = LibraryPage.searchAlbumsRoute(term: term) }
        if !found.artists.isEmpty { found.artistsRoute = LibraryPage.searchArtistsRoute(term: term) }
        if !found.playlists.isEmpty { found.playlistsRoute = LibraryPage.searchPlaylistsRoute(term: term) }
        return found
    }

    public func suggestions(for text: String) async throws -> [SearchSuggestion] { try await suggestions(for: text, isRepeat: false) }

    public func suggestions(for text: String, isRepeat: Bool) async throws -> [SearchSuggestion] {
        current?.cancel()
        current = nil
        let term = Self.normalized(text)
        guard !term.isEmpty else { return [] }
        if !isRepeat, let context = access.context, let saved = known[Key(context: context, term: term)] { return saved }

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
