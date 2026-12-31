import SwiftUI

extension RootModel {
    /// En Artistas, a dos columnas, la página del elegido.
    var shownArtist: PageModel? { navigation.current.route == .libraryArtists ? artists.detail : nil }

    /// De qué es la página que se ve: en Artistas, a dos columnas, la del elegido. Con ella los menús no ofrecen ir
    /// adonde ya se está.
    var shownRoute: Route { shownArtist?.route ?? navigation.current.route }

    /// La página cuya lista de canciones se ve y esa lista, en su orden: en Buscar, la de los
    /// resultados; en Artistas, la del elegido; en las demás, la de la página abierta.
    var shownList: (page: PageModel, tracks: [TrackRow])? {
        let entry = navigation.current
        if entry.route == .search { return search.resultsPage.map { ($0, search.songRows) } }
        let page = shownArtist ?? page(for: entry)
        return (page, page.state.content?.tracks ?? [])
    }

    /// Las canciones de la lista de una página, en su orden.
    func tracks(listedIn page: PageModel) -> [TrackRow] {
        page === search.resultsPage ? search.songRows : page.state.content?.tracks ?? []
    }

    /// Las canciones elegidas en la página que se ve, o en los resultados del buscador, en el orden
    /// de su lista, y esa lista. `nil` sin ninguna.
    var selectedTracks: (tracks: [TrackRow], route: Route)? {
        guard let list = shownList else { return nil }
        let chosen = list.page.selection.tracks(in: list.tracks)
        return chosen.isEmpty ? nil : (chosen, list.page.route)
    }

    /// La canción seleccionada, si es una sola, y su lista.
    var selectedTrack: (track: TrackRow, route: Route)? {
        guard let chosen = selectedTracks, chosen.tracks.count == 1 else { return nil }
        return (chosen.tracks[0], chosen.route)
    }

    /// Sobre qué actúa el menú de una fila: si es una de varias elegidas, todas ellas, en su orden;
    /// si no, `nil`: solo esa fila, y lo elegido se queda como está.
    func selectedTracks(around row: Int, in page: PageModel) -> [TrackRow]? {
        let selection = page.selection
        guard selection.count > 1, selection.contains(row) else { return nil }
        let chosen = selection.tracks(in: tracks(listedIn: page))
        return chosen.count > 1 ? chosen : nil
    }
}

extension TrackSelection {
    /// Las canciones elegidas de una lista, en el orden de la lista.
    func tracks(in list: [TrackRow]) -> [TrackRow] {
        // Todas: no hace falta mirar fila por fila.
        if rows.count == list.count, rows.first == 0, rows.last == list.count - 1 { return list }
        return rows.compactMap { list.indices.contains($0) ? list[$0] : nil }
    }
}
