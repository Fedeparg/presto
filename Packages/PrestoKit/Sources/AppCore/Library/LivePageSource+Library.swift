import PrestoUI

/// Lo de la biblioteca que piden las tarjetas y las cabeceras.
extension LivePageSource {
    public var libraryRevision: LibraryRevision? { editor?.revision }

    public func loadFavorite(of card: MediaCard, at index: Int, among cards: [MediaCard]) { favoriteFeed.show(card, at: index, among: cards) }
}
