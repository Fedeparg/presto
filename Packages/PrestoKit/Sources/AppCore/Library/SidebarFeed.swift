import Foundation
import LibrarySync
import Metrics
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

    init(access: APIAccess, cache: ResponseCache, library: LibraryService) {
        self.access = access
        self.cache = cache
        self.library = library
    }

    func subscribe() -> AsyncStream<[SidebarPlaylist]> {
        let id = nextSubscriber
        nextSubscriber += 1
        let (stream, continuation) = AsyncStream<[SidebarPlaylist]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = Subscriber(continuation: continuation)
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.subscribers.removeValue(forKey: id)?.download?.cancel() }
        }
        if let playlists = read() { continuation.yield(playlists) } else { startDownload(for: id) }
        return stream
    }

    func libraryChanged(_ changes: Set<LibraryChange>) {
        guard changes.contains(.playlists), !subscribers.isEmpty else { return }
        let playlists = read()
        for id in Array(subscribers.keys) {
            if let playlists {
                subscribers[id]?.download?.cancel()
                subscribers[id]?.continuation.yield(playlists)
            } else if subscribers[id]?.download == nil {
                startDownload(for: id)
            }
        }
    }

    /// `nil` mientras la lista no esté entera.
    private func read() -> [SidebarPlaylist]? {
        guard (try? library.store.isComplete([.playlists])) == true, let tree = try? library.store.playlistTree() else { return nil }
        return LibraryMapper.sidebar(tree)
    }

    private func startDownload(for id: Int) {
        guard let continuation = subscribers[id]?.continuation else { return }
        let recipe = SidebarRecipe()
        if let context = access.context, let hit = RecipeRunner.cached(recipe, context: context, cache: cache) { continuation.yield(hit.output) }
        subscribers[id]?.download = Task { [weak self, access, cache] in
            let interval = Metrics.begin("sidebar.fromNetwork")
            do {
                let ready = try await access.ready()
                if let playlists = try await RecipeRunner.load(recipe, client: ready.client, context: ready.context, cache: cache), !Task.isCancelled {
                    continuation.yield(playlists)
                }
                interval.end("ok")
            } catch {
                interval.end("error")
            }
            self?.subscribers[id]?.download = nil
        }
    }
}
