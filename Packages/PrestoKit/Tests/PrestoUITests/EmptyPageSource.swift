import Foundation
@testable import PrestoUI

// Lo que un doble no necesita decir: cada prueba escribe solo lo que mira. Vive aquí, y no en la app, para
// que a una fuente de verdad no le pueda faltar una orden sin que se note.

extension PageFeed {
    func reload(_ route: Route) {}
    func cachedSidebar() -> SidebarContents { SidebarContents() }
    func sidebarPins() -> AsyncStream<[SidebarPin]> { AsyncStream { $0.finish() } }
    func sidebarAccount() -> AsyncStream<SidebarAccount?> { AsyncStream { $0.finish() } }
    func motionVideo(for source: MotionSource) async -> URL? { nil }
    func pageResets() -> AsyncStream<Void> { AsyncStream { $0.finish() } }
    var pageGeneration: Int { 0 }
}

extension PlaybackOrders {
    func prepare(_ track: TrackRow, in route: Route) {}
    func cancelPreparation(of track: TrackRow) {}
    func playAll(in route: Route, shuffled: Bool) {}
    func play(_ card: MediaCard) {}
    func play(_ card: MediaCard, orElse others: [MediaCard]) { play(card) }
    func shuffle(_ card: MediaCard) {}
    func playNext(_ track: TrackRow, in route: Route) {}
    func playLast(_ track: TrackRow, in route: Route) {}
    func enqueue(_ card: MediaCard, next: Bool) {}
    func enqueue(_ card: MediaCard, at place: QueuePlace) { enqueue(card, next: place == .next) }
    func createStation(from seed: MusicLinks.StationSeed, of target: LibraryTarget) {}
    func play(_ tracks: [TrackRow], from track: TrackRow?, shuffled: Bool, in route: Route, as arrangement: ListArrangement) {}
    func play(_ tracks: [TrackRow], in route: Route) {}
    func enqueue(_ tracks: [TrackRow], in route: Route, next: Bool) {}
    func enqueue(_ tracks: [TrackRow], in route: Route, at place: QueuePlace) { enqueue(tracks, in: route, next: place == .next) }
}

extension LibraryOrders {
    func links(of target: LibraryTarget) -> MusicLinks {
        guard case .track(let track, _) = target else { return MusicLinks() }
        return MusicLinks(album: track.albumRoute, artists: track.artists)
    }
    func findLinks(of target: LibraryTarget) async -> MusicLinks? { links(of: target) }
    func completeInfo(_ info: ItemInfo, of target: LibraryTarget) async -> ItemInfo { info }
    func credits(of target: LibraryTarget) -> CreditsRequest? { nil }
    var canEditLibrary: Bool { false }
    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? { nil }
    /// Preguntando por cada una.
    func librarySelection(of tracks: [TrackRow], in route: Route) -> LibrarySelection {
        LibrarySelection(of: tracks) { libraryMenu(for: .track($0, route: route)) }
    }
    func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) {}
    func editLibrary(_ command: LibraryCommand, on tracks: [TrackRow], in route: Route) {}
    func organizeSidebar(_ command: SidebarCommand) {}
    func moveTracks(at places: IndexSet, to destination: Int, of shown: [TrackRow], in route: Route) -> Bool { false }
    func canReorderTracks(in route: Route) -> Bool { false }
    var libraryRevision: LibraryRevision? { nil }
    func libraryNotices() -> AsyncStream<LibraryNotice> { AsyncStream { $0.finish() } }
}

extension SongFactOrders {
    var plays: PlayCounts? { nil }
    func loadPlays() {}
    func songFacts(_ kind: SongFacts.Kind, of tracks: [TrackRow]) -> AsyncStream<SongFacts> { AsyncStream { $0.finish() } }
}

extension FavoriteOrders {
    var favorites: FavoriteMarks? { nil }
    func loadFavorite(of track: TrackRow, at index: Int, in route: Route) {}
    func loadFavorite(ofArtist id: String) {}
    func loadFavorite(of card: MediaCard, at index: Int, among cards: [MediaCard]) {}
}

extension SearchSource {
    var recents: RecentSearches? { nil }
}
