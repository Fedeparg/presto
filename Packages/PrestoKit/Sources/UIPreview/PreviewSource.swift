import Foundation
import PrestoUI

/// Fuente de datos de mentira. La primera visita a una página tarda, como la red; las
/// siguientes salen de la caché y se revalidan.
///
/// Identificadores especiales para probar estados: `album:slow` tarda 60 s, `album:error`
/// falla y `album:stale` tiene caché pero no se puede actualizar.
@MainActor
final class PreviewSource: PageSource {
    static let shared = PreviewSource()

    private(set) var prefetched: [Route] = []
    private(set) var played: [String] = []
    private var cache: [Route: PageContent] = [:]
    /// Simula una red de unos 400 ms.
    var latency: Duration = .milliseconds(400)

    func cachedState(for route: Route) -> PageState? {
        if case .album("stale", _) = route { return PageState(content: PreviewData.albumPage("3"), isRefreshing: true) }
        return cache[route].map { PageState(content: $0, isRefreshing: true) }
    }

    func states(for route: Route) -> AsyncStream<PageState> {
        AsyncStream { continuation in
            let task = Task {
                if let cached = cachedState(for: route) { continuation.yield(cached) }
                switch route {
                case .album("slow", _): try await Task.sleep(for: .seconds(60))
                case .album("error", _), .album("stale", _):
                    try await Task.sleep(for: latency)
                    continuation.yield(PageState(errorMessage: "The Internet connection appears to be offline."))
                    continuation.finish()
                    return
                default: try await Task.sleep(for: latency)
                }
                if route == .librarySongs, cache[route] == nil {
                    // La biblioteca llega por partes.
                    for count in [100, 1000] {
                        continuation.yield(PageState(content: PreviewData.songs(count), isRefreshing: true))
                        try await Task.sleep(for: .milliseconds(150))
                    }
                }
                let content = content(for: route)
                cache[route] = content
                continuation.yield(PageState(content: content))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func prefetch(_ route: Route) {
        prefetched.append(route)
        guard cache[route] == nil else { return }
        Task {
            try? await Task.sleep(for: latency)
            cache[route] = content(for: route)
        }
    }

    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> {
        AsyncStream { continuation in
            continuation.yield(PreviewData.playlists)
            continuation.finish()
        }
    }

    func play(_ track: TrackRow, in route: Route) {
        played.append(track.id)
        print("reproducir «\(track.title)» en \(route.name)")
    }

    private func content(for route: Route) -> PageContent {
        switch route {
        case .home: PreviewData.home
        case .browse: .shelves(title: PreviewText.browse, (20..<30).map { PreviewData.shelf($0, title: "Selección \($0 - 19)") })
        case .radio: .placeholder(title: PreviewText.radio, message: "La radio llega en la fase 6.")
        case .search: .placeholder(title: PreviewText.search, message: "La búsqueda llega en la fase 4.")
        case .recentlyAdded: .grid(title: PreviewText.recentlyAdded, (0..<60).map { PreviewData.album($0, library: true) })
        case .libraryArtists: .grid(title: PreviewText.artists, (0..<300).map(PreviewData.artistCard))
        case .libraryAlbums: .grid(title: PreviewText.albums, (0..<800).map { PreviewData.album($0, library: true) })
        case .librarySongs: PreviewData.songs(3000)
        case .album(let id, _): PreviewData.albumPage(id)
        case .playlist(let id, _): PreviewData.playlistPage(id)
        case .artist(let id, _): .shelves(title: PreviewData.artist(Int(id) ?? 0), (60..<64).map { PreviewData.shelf($0, title: ["Álbumes", "Sencillos", "Apariciones", "Artistas similares"][$0 % 4]) })
        case .station: .placeholder(title: "Emisora", message: "Las emisoras llegan en la fase 6.")
        case .shelf(let id, let title): .grid(title: title, (0..<40).map { PreviewData.album((Int(id) ?? 0) * 31 + $0) })
        }
    }
}

@MainActor
enum PreviewPlayer {
    static func make() -> PlayerBarModel {
        let player = PlayerBarModel(nowPlaying: NowPlaying(
            id: "now", title: "Neón de madrugada", artist: "Los Faros", album: "Cassette", artwork: PreviewData.artwork(2),
            isPlaying: true, position: 74, duration: 246
        ))
        player.actions = PlayerBarActions(
            togglePlayPause: { [weak player] in
                guard let player, var now = player.nowPlaying else { return }
                now.position = now.progress(at: .now) * (now.duration ?? 0)
                now.positionDate = .now
                now.isPlaying.toggle()
                player.nowPlaying = now
            },
            next: {}, previous: {},
            toggleShuffle: { [weak player] in player?.nowPlaying?.isShuffled.toggle() },
            cycleRepeat: { [weak player] in player?.nowPlaying?.repeatMode = player?.nowPlaying?.repeatMode == .off ? .all : .off },
            seek: { [weak player] part in
                player?.nowPlaying?.position = part * (player?.nowPlaying?.duration ?? 0)
                player?.nowPlaying?.positionDate = .now
            },
            showLyrics: {}, showQueue: {}, showOutput: {}, showVolume: {}, showMore: {}
        )
        return player
    }
}
