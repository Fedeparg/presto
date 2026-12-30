import SwiftUI

extension RootModel {
    /// La canción seleccionada en la página que se ve, o en los resultados del buscador, y su lista.
    var selectedTrack: (track: TrackRow, route: Route)? {
        let entry = navigation.current
        if entry.route == .search {
            guard let results = search.resultsPage, let index = results.selectedTrack, search.songRows.indices.contains(index) else { return nil }
            return (search.songRows[index], results.route)
        }
        let page = page(for: entry)
        guard let index = page.selectedTrack, let tracks = page.state.content?.tracks, tracks.indices.contains(index) else { return nil }
        return (tracks[index], page.route)
    }
}
