import Foundation
import LibrarySync
import Metrics
import MusicAPI
import PrestoUI
import Store

/// Playlists de la barra lateral: de la biblioteca local y, hasta que estén guardadas, de la API.
@MainActor
final class SidebarFeed {
    private struct Subscriber {
        let continuation: AsyncStream<[SidebarPlaylist]>.Continuation
        var download: Task<Void, Never>?
    }

    private let access: APIAccess
    private let cache: ResponseCache
    private let library: LibraryService
    private var subscribers: [Int: Subscriber] = [:]
    private var nextSubscriber = 0
    private let favorites: SidebarDetail<ListRecipe<Playlist, [String]>>
    /// La lectura en marcha tras un cambio, y si hay que repetirla porque ha llegado otro.
    private var reading: Task<Void, Never>?
    private var mustReadAgain = false
    /// Lo último que se ha enseñado, tal como llegó.
    private var latest: [SidebarPlaylist]?

    init(access: APIAccess, cache: ResponseCache, library: LibraryService) {
        self.access = access
        self.cache = cache
        self.library = library
        favorites = SidebarDetail(name: "favorites", recipe: Recipes.favorites, empty: [], access: access, cache: cache)
        // Cuál es no cambia: solo se vuelve a preguntar mientras no la haya.
        favorites.isFinal = { !$0.isEmpty }
        favorites.onChange = { [weak self] in self?.favoritesChanged() }
    }

    /// Averigua otra vez cuál es la playlist de favoritas, si hace tiempo que no se pregunta.
    func refresh() { favorites.refresh() }

    /// Hay que olvidar la cuenta. Lo que se esté pidiendo es de la anterior: se cancela.
    func reset(_ change: LibraryService.AccountChange) {
        for id in subscribers.keys {
            subscribers[id]?.download?.cancel()
            subscribers[id]?.download = nil
        }
        favorites.reset()
        reading?.cancel()
        reading = nil
        latest = nil
        let playlists = read()
        for id in Array(subscribers.keys) {
            subscribers[id]?.continuation.yield(playlists.map(arranged) ?? [])
            if playlists == nil, change != .closed { startDownload(for: id) }
        }
    }

    func subscribe() -> AsyncStream<[SidebarPlaylist]> {
        let id = nextSubscriber
        nextSubscriber += 1
        let (stream, continuation) = AsyncStream<[SidebarPlaylist]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = Subscriber(continuation: continuation)
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.subscribers.removeValue(forKey: id)?.download?.cancel() }
        }
        if let playlists = read() { continuation.yield(arranged(playlists)) } else { startDownload(for: id) }
        return stream
    }

    /// Lo guardado, sin red. Vacío la primera vez que se abre la app.
    func cached() -> [SidebarPlaylist] {
        if let playlists = read() { return arranged(playlists) }
        guard let context = access.context, let hit = RecipeRunner.cached(SidebarRecipe(), context: context, cache: cache) else { return [] }
        return arranged(hit.output)
    }

    func libraryChanged(_ changes: Set<LibraryChange>) {
        guard changes.contains(.playlists), !subscribers.isEmpty else { return }
        // Apple crea la playlist de favoritas al marcar la primera canción. Si se está preguntando por ella, la
        // pregunta salió antes de este cambio y puede volver sin verla.
        switch favorites.current()?.isEmpty {
        case true?: favorites.refresh(force: true)
        case nil: favorites.askAgainIfDownloading()
        case false?: break
        }
        mustReadAgain = true
        guard reading == nil else { return }
        reading = Task(priority: .userInitiated) { [weak self, store = library.store] in
            while self?.mustReadAgain == true {
                self?.mustReadAgain = false
                let playlists = await Self.readInBackground(store)
                guard let self, !Task.isCancelled else { return }
                show(playlists)
            }
            self?.reading = nil
        }
    }

    private func show(_ playlists: [SidebarPlaylist]?) {
        for id in Array(subscribers.keys) {
            if let playlists {
                subscribers[id]?.download?.cancel()
                subscribers[id]?.download = nil
                subscribers[id]?.continuation.yield(arranged(playlists))
            } else if subscribers[id]?.download == nil {
                startDownload(for: id)
            }
        }
    }

    /// `nil` mientras la lista no esté entera.
    private func read() -> [SidebarPlaylist]? { Self.read(library.store) }

    private nonisolated static func read(_ store: LibraryStore) -> [SidebarPlaylist]? {
        guard (try? store.isComplete([.playlists])) == true, let tree = try? store.playlistTree() else { return nil }
        return LibraryMapper.sidebar(tree)
    }

    @concurrent
    private static func readInBackground(_ store: LibraryStore) async -> [SidebarPlaylist]? { read(store) }

    private func startDownload(for id: Int) {
        guard let continuation = subscribers[id]?.continuation else { return }
        let recipe = SidebarRecipe()
        if let context = access.context, let hit = RecipeRunner.cached(recipe, context: context, cache: cache) { continuation.yield(arranged(hit.output)) }
        subscribers[id]?.download = Task { [weak self, access, cache] in
            let interval = Metrics.begin("sidebar.fromNetwork")
            do {
                let ready = try await access.ready()
                if let playlists = try await RecipeRunner.load(recipe, client: ready.client, context: ready.context, cache: cache), !Task.isCancelled, let self {
                    continuation.yield(arranged(playlists))
                }
                interval.end("ok")
            } catch {
                interval.end("error")
            }
            // Cancelada: puede haber ya otra en su sitio.
            if !Task.isCancelled { self?.subscribers[id]?.download = nil }
        }
    }

    private func favoritesChanged() {
        guard let latest else { return }
        let playlists = arranged(latest)
        subscribers.values.forEach { $0.continuation.yield(playlists) }
    }

    /// Pone la playlist de favoritas la primera, esté donde esté.
    private func arranged(_ playlists: [SidebarPlaylist]) -> [SidebarPlaylist] {
        latest = playlists
        return LibraryMapper.favoritesFirst(playlists, ids: Set(favorites.current() ?? []))
    }
}
