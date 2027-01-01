import PrestoUI

/// Lo de la biblioteca que piden las tarjetas y las cabeceras.
extension LivePageSource {
    public var libraryRevision: LibraryRevision? { editor?.revision }

    public func loadFavorite(of card: MediaCard, at index: Int, among cards: [MediaCard]) { favoriteFeed.show(card, at: index, among: cards) }

    public var plays: PlayCounts? { playCounts.marks }

    /// Con la sesión de Presto cerrada, lo que sabe el Mac es de una cuenta que no se está usando.
    public func loadPlays() { if hasSession { playCounts.show() } }

    public func songFacts(_ kind: SongFacts.Kind, of tracks: [TrackRow]) -> AsyncStream<SongFacts> {
        switch kind {
        case .favorites: favoriteFeed.favorites(among: tracks).each { SongFacts(favorites: $0) }
        case .plays: playCounts.counts().each { SongFacts(plays: $0) }
        }
    }
}

private extension AsyncStream where Element: Sendable {
    func each<New: Sendable>(_ transform: @escaping @Sendable (Element) -> New) -> AsyncStream<New> {
        AsyncStream<New> { continuation in
            let task = Task {
                for await element in self { continuation.yield(transform(element)) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
