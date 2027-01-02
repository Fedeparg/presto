import Foundation
import Metrics
import MusicAPI
import PrestoUI
import Store

/// Which songs stand out in the albums opened from the library.
///
/// The library does not know: only the songs of a catalog album carry it. So the first time each album is seen Apple is asked for that alone,
/// and the answer is kept. The page never waits for it: the dots come later, through `marks`, without touching the rows.
@MainActor
final class PopularityFeed {
    /// What the page of an album needs to place its dots.
    struct Album: Sendable {
        /// In the catalog.
        let id: String
        /// The rows of each catalog song. An album with only some of its songs in the library has only those.
        let rows: [String: [String]]
        /// What was kept the last time.
        let saved: Saved?
    }

    struct Saved: Sendable {
        /// Catalog songs with a dot.
        let songs: Set<String>
        let age: TimeInterval
    }

    /// Among the account's things, although it is the same for everyone: which albums there are says what is in the library.
    nonisolated static let keyPrefix = RawRequest.personalCatalogPrefix + "popular/"
    /// What is popular, and which albums there are, changes from one country to another.
    nonisolated static func cacheKey(_ id: String, storefront: String) -> String { "\(keyPrefix)\(storefront)/\(id)" }

    /// Reads what is kept of an album, together with its page: in any thread.
    struct Reader: Sendable {
        let cache: ResponseCache
        /// `nil` if it is not known yet: then nothing that is kept can be trusted.
        let storefront: String?

        /// `nil` if the catalog does not have the album or any of its songs.
        func read(_ tracks: [TrackRow], of catalogID: String, in store: LibraryStore) -> Album? {
            guard let songs = try? store.catalogIDs(ofSongs: Set(tracks.map(\.id))), !songs.isEmpty else { return nil }
            let response = storefront.flatMap { try? cache.response(forKey: cacheKey(catalogID, storefront: $0)) }
            let saved = response.flatMap { response in (try? JSONDecoder().decode(Set<String>.self, from: response.body)).map { Saved(songs: $0, age: response.age) } }
            return Album(id: catalogID, rows: Dictionary(grouping: songs.keys) { songs[$0] ?? "" }, saved: saved)
        }
    }

    var reader: Reader { Reader(cache: cache, storefront: access.context?.storefront) }

    private let marks: FavoriteMarks
    private let access: APIAccess
    private let cache: ResponseCache
    /// What is popular within an album changes slowly.
    private let lifetime: Duration
    /// How long to wait before asking again after a failure.
    private let retryDelay: Duration

    /// What Apple has answered since the app was opened. It wins over `Album.saved`, which may have been read before.
    private var known: [String: Set<String>] = [:]
    /// Until when not to ask about each album.
    private var fresh: [String: ContinuousClock.Instant] = [:]
    /// The albums being asked about, as they were last read.
    private var asked: [String: Album] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]

    init(marks: FavoriteMarks, access: APIAccess, cache: ResponseCache, lifetime: Duration = .seconds(7 * 86400), retryDelay: Duration = .seconds(30)) {
        (self.marks, self.access, self.cache, self.lifetime, self.retryDelay) = (marks, access, cache, lifetime, retryDelay)
    }

    /// The page is going to be shown, or has been read again: what is known is there from the first frame.
    func prepare(_ album: Album) {
        if asked[album.id] != nil { asked[album.id] = album }
        if let saved = album.saved, fresh[album.id] == nil { fresh[album.id] = .now + lifetime - .seconds(saved.age) }
        if let songs = known[album.id] ?? album.saved?.songs { paint(album, songs) }
    }

    /// Its songs are on screen. Called with every row that appears.
    ///
    /// Leaving the page does not cancel the request: it is tiny, and its answer serves for the next time.
    func show(_ album: Album) {
        guard tasks[album.id] == nil, fresh[album.id].map({ $0 < .now }) ?? true else { return }
        asked[album.id] = album
        tasks[album.id] = Task { [weak self, access, cache] in
            let ticket = cache.ticket()
            let ready = try? await access.ready()
            let answer = if let ready { await Self.ask(album.id, ready.client) } else { Answer.failure }
            // Another account or another country: `reset` has already forgotten this request.
            guard !Task.isCancelled, let self else { return }
            let album = asked.removeValue(forKey: album.id) ?? album
            tasks[album.id] = nil
            let songs: Set<String>? = switch answer {
            case .popular(let songs): songs
            // Apple may have stopped saying it: what was known stays. It is kept again, with today's date, so as not to ask in every launch.
            case .silence: known[album.id] ?? album.saved?.songs ?? []
            case .failure: nil
            }
            fresh[album.id] = .now + (songs == nil ? retryDelay : lifetime)
            guard let ready, let songs else { return }
            known[album.id] = songs
            paint(album, songs)
            if let body = try? JSONEncoder().encode(songs.sorted()) { try? await cache.store(body, forKey: Self.cacheKey(album.id, storefront: ready.context.storefront), ticket: ticket) }
        }
    }

    /// Another account or another country. The marks are emptied by their owner, `FavoriteFeed`.
    func reset() {
        tasks.values.forEach { $0.cancel() }
        (tasks, asked, known, fresh) = ([:], [:], [:], [:])
    }

    private func paint(_ album: Album, _ songs: Set<String>) {
        for (song, rows) in album.rows { for row in rows { marks.setPopular(track: row, songs.contains(song)) } }
    }

    private enum Answer {
        case popular(Set<String>)
        /// The songs have come, and none says how popular it is.
        case silence
        /// It is not worth telling anyone: they are only the dots.
        case failure
    }

    @concurrent
    private nonisolated static func ask(_ id: String, _ client: MusicAPIClient) async -> Answer {
        let interval = Metrics.begin("popularity.fetch")
        do {
            let tracks = try await client.fetch(.catalogAlbumPopularity(id: id)).data
            let songs = Set(tracks.filter { DisplayMapper.isPopular($0.popularity) }.map(\.id))
            interval.end("\(songs.count) of \(tracks.count)")
            return tracks.contains { $0.popularity != nil } ? .popular(songs) : .silence
        } catch MusicAPIError.http(status: 404, _) {
            // The catalog no longer has it: there is nothing to ask again.
            interval.end("gone")
            return .popular([])
        } catch {
            interval.end("error")
            return .failure
        }
    }
}

private extension Resource {
    var popularity: Double? {
        switch self {
        case .song(let song): song.popularity
        case .musicVideo(let video): video.popularity
        default: nil
        }
    }
}
