import Foundation
import MusicAPI
import PrestoUI
import Store

/// «Sugerir menos», solo en canciones del catálogo: es lo que se ha comprobado con Apple.
///
/// Es lo contrario de un favorito y no pueden estar los dos. Qué hace Apple al poner uno sobre el otro no se ha
/// comprobado, así que se quita antes el que hubiera: son dos órdenes seguidas, de las que se dice una sola cosa.
/// Si Apple acepta quitarlo pero no lo que venía detrás, se vuelve a poner: nadie había pedido perderlo.
extension LibraryEditor {
    func suggestLess(_ song: LibraryItemKey, _ isLess: Bool) {
        guard isEnabled, song.catalogID != nil, (try? store.isSuggestedLess(song)) != isLess else { return }
        let batch = current?.batch ?? UUID()
        let first = isLess && (try? store.isFavorite(.song, song)) == true ? clearFavorite(song, batch: batch) : nil
        rate(song, isLess, after: first, spoken: .suggestLessChanged(isLess), batch: batch, failure: "edit.suggestLess")
    }

    /// Lo primero de dos órdenes. Si Apple no lo acepta, la segunda ni se envía.
    @MainActor
    final class FirstHalf {
        private(set) var isAccepted = false
        private let isLess: Bool
        private let song: LibraryItemKey

        struct Refused: Error {}

        /// - Parameter isLess: lo que quita: «Sugerir menos» o el favorito.
        fileprivate init(_ song: LibraryItemKey, isLess: Bool) { (self.song, self.isLess) = (song, isLess) }

        fileprivate func accept() { isAccepted = true }

        func check() throws { if !isAccepted { throw Refused() } }

        /// Vuelve a poner lo que quitó, porque la segunda no ha salido.
        ///
        /// - Parameters:
        ///   - isInDoubt: puede que Apple sí hiciera la segunda. Se deshace antes: las dos no pueden estar a la vez.
        ///   - notice: lo que se dice de la segunda. Va cuando se sabe cómo ha quedado la canción, para decirlo todo junto.
        func putBack(in editor: LibraryEditor, isInDoubt: Bool, saying notice: LibraryNotice, batch: UUID?) {
            guard let catalogID = song.catalogID else { return }
            let failure = isLess ? "edit.suggestLessLost" : "edit.favoriteLost"
            editor.enqueue(
                [isLess ? .suggestLess(song, true) : .setFavorite(.song, song, true)], subject: "favorite:song:\(catalogID)", changes: [], failure: failure, unconfirmed: failure,
                favorite: Favorite(kind: .song, item: song), spoken: notice, batch: batch
            ) { [isLess] editor in
                if isLess {
                    if isInDoubt { try await editor.write(.removeFavorite(.songs, id: catalogID, isLibraryID: false)) }
                    try await editor.write(.suggestLess(.songs, id: catalogID))
                } else {
                    if isInDoubt { try await editor.write(.removeRating(.songs, id: catalogID)) }
                    try await editor.write(.addFavorite(.songs, id: catalogID, isLibraryID: false))
                }
                return nil
            }
        }
    }

    /// Lo quita, si lo tiene, porque se va a marcar como favorita.
    func clearSuggestLess(_ song: LibraryItemKey, batch: UUID, failure: String) -> FirstHalf? {
        guard song.catalogID != nil, (try? store.isSuggestedLess(song)) == true else { return nil }
        return rate(song, false, spoken: nil, batch: batch, failure: failure)
    }

    private func clearFavorite(_ song: LibraryItemKey, batch: UUID) -> FirstHalf? {
        guard let catalogID = song.catalogID else { return nil }
        let half = FirstHalf(song, isLess: false)
        enqueue(
            [.setFavorite(.song, song, false)], subject: "favorite:song:\(catalogID)", changes: [], failure: "edit.suggestLess", favorite: Favorite(kind: .song, item: song), batch: batch
        ) { editor in
            try await editor.write(.removeFavorite(.songs, id: catalogID, isLibraryID: false))
            half.accept()
            return nil
        }
        return half
    }

    @discardableResult
    private func rate(_ song: LibraryItemKey, _ isLess: Bool, after first: FirstHalf? = nil, spoken: LibraryNotice?, batch: UUID, failure: String) -> FirstHalf? {
        guard let catalogID = song.catalogID else { return nil }
        let half = FirstHalf(song, isLess: true)
        enqueue(
            [.suggestLess(song, isLess)], subject: "favorite:song:\(catalogID)", changes: [], failure: failure, favorite: Favorite(kind: .song, item: song), after: first, spoken: spoken,
            batch: batch
        ) { editor in
            try first?.check()
            if isLess {
                try await editor.write(.suggestLess(.songs, id: catalogID))
            } else {
                try await editor.write(.removeRating(.songs, id: catalogID))
            }
            half.accept()
            return nil
        }
        return half
    }
}
