import Foundation
import MusicAPI
import PrestoUI
import Store

/// «Sugerir menos», solo en canciones del catálogo: es lo que se ha comprobado con Apple.
///
/// Es lo contrario de un favorito y no pueden estar los dos. Qué hace Apple al poner uno sobre el otro no se ha
/// comprobado, así que se quita antes el que hubiera: son dos órdenes seguidas, de las que se dice una sola cosa.
extension LibraryEditor {
    func suggestLess(_ song: LibraryItemKey, _ isLess: Bool) {
        guard isEnabled, song.catalogID != nil, (try? store.isSuggestedLess(song)) != isLess else { return }
        let batch = current?.batch ?? UUID()
        let first = isLess && (try? store.isFavorite(.song, song)) == true ? clearFavorite(song, batch: batch) : nil
        rate(song, isLess, after: first, spoken: .suggestLessChanged(isLess), batch: batch, failure: "edit.suggestLess")
    }

    /// Lo primero de dos órdenes. Si Apple no lo acepta, la segunda ni se envía.
    final class FirstHalf {
        fileprivate(set) var isAccepted = false

        struct Refused: Error {}

        func check() throws { if !isAccepted { throw Refused() } }
    }

    /// Lo quita, si lo tiene, porque se va a marcar como favorita.
    func clearSuggestLess(_ song: LibraryItemKey, batch: UUID, failure: String) -> FirstHalf? {
        guard song.catalogID != nil, (try? store.isSuggestedLess(song)) == true else { return nil }
        return rate(song, false, spoken: nil, batch: batch, failure: failure)
    }

    private func clearFavorite(_ song: LibraryItemKey, batch: UUID) -> FirstHalf? {
        guard let catalogID = song.catalogID else { return nil }
        let half = FirstHalf()
        enqueue(
            [.setFavorite(.song, song, false)], subject: "favorite:song:\(catalogID)", changes: [], failure: "edit.suggestLess", favorite: Favorite(kind: .song, item: song), batch: batch
        ) { editor in
            try await editor.write(.removeFavorite(.songs, id: catalogID, isLibraryID: false))
            half.isAccepted = true
            return nil
        }
        return half
    }

    @discardableResult
    private func rate(_ song: LibraryItemKey, _ isLess: Bool, after first: FirstHalf? = nil, spoken: LibraryNotice?, batch: UUID, failure: String) -> FirstHalf? {
        guard let catalogID = song.catalogID else { return nil }
        let half = FirstHalf()
        enqueue(
            [.suggestLess(song, isLess)], subject: "favorite:song:\(catalogID)", changes: [], failure: failure, favorite: Favorite(kind: .song, item: song), spoken: spoken, batch: batch
        ) { editor in
            try first?.check()
            if isLess {
                try await editor.write(.suggestLess(.songs, id: catalogID))
            } else {
                try await editor.write(.removeRating(.songs, id: catalogID))
            }
            half.isAccepted = true
            return nil
        }
        return half
    }
}
