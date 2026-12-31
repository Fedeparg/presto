import SwiftUI

/// Una página o una lista sin nada dentro: porque aún no hay nada, y entonces dice cómo se llena, o porque no
/// hay nada con lo que se ha buscado en ella.
struct EmptyListNotice: View {
    let page: PageModel

    var body: some View {
        let notice = EmptyNotice(page.route, filter: page.request.isFiltering ? page.request.filter : nil)
        ContentUnavailableView {
            Label { Text(verbatim: notice.title).prestoFont(.unavailable) } icon: { Image(systemName: notice.symbol) }
        } description: {
            if let hint = notice.hint { Text(verbatim: hint).prestoFont(.unavailable) }
        } actions: {
            // Que Apple no mande nada en una de sus páginas no es lo normal: puede ser cosa de un momento.
            if notice.canRetry { Button { page.reload() } label: { Text(verbatim: L10n.retry.text).prestoFont(.body) } }
        }
        .frame(maxWidth: .infinity, minHeight: page.route.isList ? 220 : 300)
        .padding(.horizontal, PageLayout.margin)
    }
}

/// Lo que se dice en cada caso. Aparte de la vista, para poder probarlo.
struct EmptyNotice: Equatable {
    var title: String
    var hint: String?
    var symbol = "music.note"
    var canRetry = false

    /// - Parameter filter: lo que se ha buscado en la página, si se está buscando.
    init(_ route: Route, filter: String? = nil) {
        if let filter {
            title = L10n.searchNoResults.text(filter.trimmingCharacters(in: .whitespaces))
            hint = L10n.searchNoResultsHint.text
            symbol = "magnifyingglass"
            return
        }
        switch route {
        case .librarySongs: (title, hint) = (L10n.emptySongs.text, L10n.emptyLibraryHint.text)
        case .libraryAlbums: (title, hint, symbol) = (L10n.emptyAlbums.text, L10n.emptyLibraryHint.text, "square.stack")
        case .libraryArtists: (title, hint, symbol) = (L10n.emptyArtists.text, L10n.emptyLibraryHint.text, "music.microphone")
        case .recentlyAdded, .libraryMusicVideos: (title, hint) = (L10n.emptyPage.text, L10n.emptyLibraryHint.text)
        // Las de Apple Music se llenan desde sus propias apps: aquí no se puede añadir nada a una ajena.
        case .playlist(_, let isLibrary): (title, hint, symbol) = (L10n.emptyPlaylist.text, isLibrary ? L10n.emptyPlaylistHint.text : nil, "music.note.list")
        case .home, .browse, .radio, .madeForYou, .shelf: (title, canRetry) = (L10n.emptyPage.text, true)
        default: title = L10n.emptyPage.text
        }
    }
}

private extension Route {
    /// Lleva una cabecera grande encima.
    var isList: Bool { switch self { case .album, .playlist: true; default: false } }
}

/// El principio de la página, para volver a él.
enum ListTop {
    static let id = "principio de la página"
}

/// Al ordenar o buscar en la página, lo que se veía ya no está donde estaba: se va a lo elegido o, si no hay nada
/// o se está buscando, al principio.
struct ArrangementReveal<ID: Hashable>: ViewModifier {
    let page: PageModel
    let reader: ScrollViewProxy
    /// La vista de cada fila.
    let row: (Int) -> ID?

    func body(content: Content) -> some View {
        content.onChange(of: page.arrangements) {
            if !page.request.isFiltering, let selected = page.selectedTrack, let id = row(selected) {
                reader.scrollTo(id, anchor: .center)
            } else {
                reader.scrollTo(ListTop.id, anchor: .top)
            }
        }
    }
}
