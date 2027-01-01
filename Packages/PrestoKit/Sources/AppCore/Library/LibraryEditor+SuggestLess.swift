import Foundation
import MusicAPI
import PrestoUI
import Store

/// «Sugerir menos» en canciones, álbumes y playlists del catálogo. Con una canción se ha comprobado con Apple; con un
/// álbum y una playlist es lo que dice su documentación («Add a Personal Album Rating» y «… Playlist Rating»).
///
/// Es lo contrario de un favorito y no pueden estar los dos. Qué hace Apple al poner uno sobre el otro no se ha
/// comprobado, así que se quita antes el que hubiera: son dos órdenes seguidas, de las que se dice una sola cosa.
/// Si Apple acepta quitarlo pero no lo que venía detrás, se vuelve a poner: nadie había pedido perderlo.
extension LibraryEditor {
    func suggestLess(_ kind: LibraryFavoriteKind, _ item: LibraryItemKey, _ isLess: Bool) async {
        guard isEnabled, item.catalogID != nil, (try? store.isSuggestedLess(kind, item)) != isLess else { return }
        let rated = Favorite(kind: kind, item: item)
        let batch = EditBatch.current?.id ?? UUID()
        let first = isLess && (try? store.isFavorite(kind, item)) == true ? await clearFavorite(rated, batch: batch) : nil
        let earlier = isLess && first == nil ? clearing(rated, isLess: false) : nil
        await rate(rated, isLess, after: first, behind: earlier, spoken: .suggestLessChanged(isLess), batch: batch, failure: "edit.suggestLess")
    }

    /// Lo primero de dos órdenes. Si Apple no lo acepta, la segunda ni se envía.
    @MainActor
    final class FirstHalf {
        private(set) var isAccepted = false
        let isLess: Bool
        private let rated: Favorite

        struct Refused: Error {}

        /// - Parameter isLess: lo que quita: «Sugerir menos» o el favorito.
        init(_ rated: Favorite, isLess: Bool) { (self.rated, self.isLess) = (rated, isLess) }

        func accept() { isAccepted = true }

        func check() throws { if !isAccepted { throw Refused() } }

        /// Vuelve a poner lo que quitó, porque la segunda no ha salido.
        ///
        /// - Parameters:
        ///   - isInDoubt: puede que Apple sí hiciera la segunda. Se deshace antes: las dos no pueden estar a la vez.
        ///   - notice: lo que se dice de la segunda. Va cuando se sabe cómo ha quedado, para decirlo todo junto.
        func putBack(in editor: LibraryEditor, isInDoubt: Bool, saying notice: LibraryNotice, batch: UUID?) async {
            guard let catalogID = rated.item.catalogID else { return }
            let (kind, item, type) = (rated.kind, rated.item, rated.kind.itemType)
            let failure = isLess ? "edit.suggestLessLost" : "edit.favoriteLost"
            await editor.enqueue(
                [isLess ? .suggestLess(kind, item, true) : .setFavorite(kind, item, true)], subject: rated.subject, changes: [], failure: failure, unconfirmed: failure,
                favorite: rated, spoken: notice, batch: batch
            ) { [isLess] editor in
                if isLess {
                    if isInDoubt { try await editor.write(.removeFavorite(type, id: catalogID, isLibraryID: false)) }
                    try await editor.write(.suggestLess(type, id: catalogID))
                } else {
                    if isInDoubt { try await editor.write(.removeRating(type, id: catalogID)) }
                    try await editor.write(.addFavorite(type, id: catalogID, isLibraryID: false))
                }
                return nil
            }
        }
    }

    /// Lo quita, si lo tiene, porque se va a marcar como favorito.
    func clearSuggestLess(_ kind: LibraryFavoriteKind, _ item: LibraryItemKey, batch: UUID, failure: String) async -> FirstHalf? {
        guard item.catalogID != nil, (try? store.isSuggestedLess(kind, item)) == true else { return nil }
        return await rate(Favorite(kind: kind, item: item), false, spoken: nil, batch: batch, failure: failure)
    }

    private func clearFavorite(_ rated: Favorite, batch: UUID) async -> FirstHalf? {
        guard let catalogID = rated.item.catalogID else { return nil }
        let half = FirstHalf(rated, isLess: false), type = rated.kind.itemType
        var rated = rated
        rated.clears = half
        await enqueue(
            [.setFavorite(rated.kind, rated.item, false)], subject: rated.subject, changes: [], failure: "edit.suggestLess", favorite: rated, batch: batch
        ) { editor in
            try await editor.write(.removeFavorite(type, id: catalogID, isLibraryID: false))
            half.accept()
            return nil
        }
        return half
    }

    /// - Parameters:
    ///   - first: la orden que va delante por esta, y que se deshace si esta no sale.
    ///   - earlier: la que ya se había pedido por su cuenta. Sin ella, esta no sale, pero no se deshace.
    @discardableResult
    private func rate(_ rated: Favorite, _ isLess: Bool, after first: FirstHalf? = nil, behind earlier: FirstHalf? = nil, spoken: LibraryNotice?, batch: UUID, failure: String) async -> FirstHalf? {
        guard let catalogID = rated.item.catalogID else { return nil }
        let half = FirstHalf(rated, isLess: true), type = rated.kind.itemType
        var rated = rated
        if !isLess { rated.clears = half }
        await enqueue(
            [.suggestLess(rated.kind, rated.item, isLess)], subject: rated.subject, changes: [], failure: failure, favorite: rated, after: first, spoken: spoken,
            batch: batch
        ) { editor in
            try (first ?? earlier)?.check()
            if isLess {
                try await editor.write(.suggestLess(type, id: catalogID))
            } else {
                try await editor.write(.removeRating(type, id: catalogID))
            }
            half.accept()
            return nil
        }
        return half
    }
}
