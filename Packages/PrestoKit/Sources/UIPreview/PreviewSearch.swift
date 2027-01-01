import Foundation
import PrestoUI

/// Buscador de mentira, sobre los datos inventados de `PreviewData`.
///
/// Textos especiales para probar estados: `zzz` no encuentra nada y la palabra `error` hace fallar
/// al catálogo (la biblioteca busca el resto, así que `mar error` enseña sus resultados).
@MainActor
final class PreviewSearch: SearchSource {
    static let shared = PreviewSearch()

    /// Solo mientras dura: las pruebas empiezan sin nada.
    let recents: RecentSearches? = RecentSearches()

    /// Como tras haber buscado unas cuantas cosas, de las dos formas que hay de encontrarlas.
    func rememberSome() {
        for index in (0..<8).reversed() {
            let card = switch index % 4 {
            case 0: MediaCard(id: "s-song-\(index)", title: PreviewData.title(index), artwork: PreviewData.artwork(index), playable: .track(PreviewData.track(index)))
            case 1: MediaCard(id: "s-artist-\(index)", title: PreviewData.artist(index), artwork: PreviewData.artwork(index), shape: .circle, route: .artist(id: "\(index)", library: false))
            case 2: MediaCard(id: "s-album-\(index)", title: PreviewData.title(index), artwork: PreviewData.artwork(index), isExplicit: true, route: .album(id: "\(index)", library: false))
            default: MediaCard(id: "s-playlist-\(index)", title: PreviewData.title(index), artwork: PreviewData.artwork(index), route: .playlist(id: "\(index)", library: false))
            }
            if let recent = RecentSearch(card, isLibrary: false) { recents?.add(recent) }
            if index < 2, let recent = RecentSearch(card, isLibrary: true) { recents?.add(recent) }
        }
    }

    /// Textos por los que se han pedido sugerencias al «catálogo» (tras la espera).
    private(set) var suggestionRequests: [String] = []
    /// Espera antes de pedir y lo que tarda la «red».
    private let delay: Duration = .milliseconds(80), latency: Duration = .milliseconds(150)
    private var current: Task<[SearchSuggestion], any Error>?

    private struct Offline: LocalizedError {
        var errorDescription: String? { "The Internet connection appears to be offline." }
    }

    /// Una biblioteca del tamaño de una de verdad, preparada una vez para que buscar sea recorrerla.
    private lazy var songs = (0..<3000).map { (key: Self.key("\(PreviewData.track($0).title) \(PreviewData.track($0).artist)"), row: PreviewData.track($0)) }
    private lazy var albums = (0..<800).map { (key: Self.key("\(PreviewData.title($0)) \(PreviewData.artist($0))"), card: PreviewData.album($0, library: true)) }
    private lazy var artists = (0..<300).map { (key: Self.key(PreviewData.artistCard($0).title), card: PreviewData.artistCard($0)) }

    static let librarySearchPrefix = "library-search:"
    static let libraryAlbumsPrefix = "library-search-albums:"
    static let libraryArtistsPrefix = "library-search-artists:"

    func searchLibrary(_ text: String, limitPerKind: Int) -> LibrarySearchContent {
        let words = Self.words(text).filter { $0 != "error" }
        guard !words.isEmpty, !words.contains("zzz") else { return LibrarySearchContent() }
        func matches(_ key: String) -> Bool { words.allSatisfy { key.contains($0) } }
        let found = songs.lazy.filter { matches($0.key) }.prefix(limitPerKind).map(\.row)
        return LibrarySearchContent(
            songs: Array(found),
            albums: Array(albums.lazy.filter { matches($0.key) }.prefix(limitPerKind).map(\.card)),
            artists: Array(artists.lazy.filter { matches($0.key) }.prefix(limitPerKind).map(\.card)),
            playlists: Array(PreviewData.playlists.lazy.filter { $0.route != nil && matches(Self.key($0.name)) }.prefix(limitPerKind).map { MediaCard(id: $0.id, title: $0.name, route: $0.route) }),
            songsRoute: found.isEmpty ? nil : .shelf(id: Self.librarySearchPrefix + text, title: text),
            albumsRoute: .shelf(id: Self.libraryAlbumsPrefix + text, title: text),
            artistsRoute: .shelf(id: Self.libraryArtistsPrefix + text, title: text)
        )
    }

    /// Todas las canciones encontradas: la página de `songsRoute`.
    func librarySongs(_ text: String) -> [TrackRow] {
        let words = Self.words(text).filter { $0 != "error" }
        return songs.filter { song in words.allSatisfy { song.key.contains($0) } }.map(\.row)
    }

    func suggestions(for text: String) async throws -> [SearchSuggestion] {
        current?.cancel()
        let task = Task { [delay, latency] in
            try await Task.sleep(for: delay)
            suggestionRequests.append(text)
            try await Task.sleep(for: latency)
            if Self.words(text).contains("error") { throw Offline() }
            if Self.words(text).contains("zzz") { return [SearchSuggestion]() }
            // Cada texto encuentra otras cosas, como de verdad: con las mismas siempre, no se vería lo que cuesta cambiarlas.
            let seed = text.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 97 }
            let others = (1...4).map { offset -> SearchSuggestion in
                let index = seed + offset * 7
                return offset.isMultiple(of: 2)
                    ? .item(MediaCard(id: "s-album-\(index)", title: PreviewData.title(index), subtitle: "Álbum · \(PreviewData.artist(index))", artwork: PreviewData.artwork(index), isExplicit: offset == 2, route: .album(id: "\(index)", library: false)))
                    : .item(MediaCard(id: "s-song-\(index)", title: PreviewData.title(index), subtitle: "Canción · \(PreviewData.artist(index))", artwork: PreviewData.artwork(index), playable: .track(PreviewData.track(index))))
            }
            return [
                .term(search: text, display: text), .term(search: "\(text) en directo", display: "\(text) en directo"), .term(search: "\(text) 2026", display: "\(text) 2026"),
                .item(MediaCard(id: "s-artist", title: PreviewData.artist(1), subtitle: "Artista", artwork: PreviewData.artwork(4), shape: .circle, route: .artist(id: "1", library: false))),
                .item(MediaCard(id: "s-album", title: PreviewData.title(2), subtitle: "Álbum · \(PreviewData.artist(2))", artwork: PreviewData.artwork(2), route: .album(id: "2", library: false))),
                .item(MediaCard(id: "s-song", title: PreviewData.title(6), subtitle: "Canción · \(PreviewData.artist(6))", artwork: PreviewData.artwork(6), playable: .track(PreviewData.track(6)))),
            ] + others
        }
        current = task
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    func results(for text: String) -> Route? {
        text.isEmpty ? nil : .shelf(id: "search:" + text, title: text)
    }

    private static func key(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    private static func words(_ text: String) -> [String] { key(text).split(separator: " ").map(String.init) }
}
