import Foundation
import MusicAPI
import PrestoUI

/// Qué receta monta cada destino de navegación.
enum Recipes {
    /// La biblioteca cambia cuando el usuario añade o quita algo, quizá desde otro dispositivo.
    static let libraryFreshness = Duration.seconds(120)
    /// Las recomendaciones cambian pocas veces al día.
    static let homeFreshness = Duration.seconds(300)
    /// El catálogo casi no cambia.
    static let catalogFreshness = Duration.seconds(3600)

    static func recipe(for route: Route) -> any PageRecipe<PageContent> {
        switch route {
        case .home:
            let title = Strings.text("page.home")
            return ListRecipe(first: .recommendations(), freshness: homeFreshness) { DisplayMapper.home($0, title: title) }
        case .recentlyAdded:
            let title = Strings.text("page.recentlyAdded")
            // Apple no da el total y solo deja pedir 25 de cada vez, así que van de una en una.
            return ListRecipe(first: .libraryRecentlyAdded(limit: 25), maximumItems: 100, freshness: libraryFreshness) { DisplayMapper.grid($0, title: title) }
        case .libraryAlbums:
            let title = Strings.text("page.albums")
            return ListRecipe(first: .libraryAlbums(limit: 100), freshness: libraryFreshness) { DisplayMapper.grid($0.map(Resource.album), title: title) }
        case .libraryArtists:
            let title = Strings.text("page.artists")
            // Los artistas de la biblioteca solo traen el nombre: la foto viene del catálogo.
            return ListRecipe(first: .libraryArtists(limit: 100, include: ["catalog"]), freshness: libraryFreshness) { DisplayMapper.grid($0.map(Resource.artist), title: title) }
        case .librarySongs:
            let title = Strings.text("page.songs")
            return ListRecipe(first: .librarySongs(limit: 100), freshness: libraryFreshness) { DisplayMapper.songs($0, title: title) }
        case .album(let id, let library):
            return CollectionRecipe(
                head: library ? .libraryAlbum(id: id) : .catalogAlbum(id: id),
                freshness: library ? libraryFreshness : catalogFreshness,
                embeddedTracks: \.tracks,
                render: DisplayMapper.album
            )
        case .playlist(let id, let library):
            return CollectionRecipe(
                head: library ? .libraryPlaylist(id: id) : .catalogPlaylist(id: id, include: ["curator", "tracks"]),
                freshness: library ? libraryFreshness : catalogFreshness,
                embeddedTracks: \.tracks,
                render: DisplayMapper.playlist
            )
        case .search:
            return placeholder("page.search")
        case .browse:
            return placeholder("page.browse")
        case .radio:
            return placeholder("page.radio")
        case .artist(let id, library: true):
            return ListRecipe(first: .libraryArtist(id: id), freshness: libraryFreshness) { artists in
                DisplayMapper.grid(artists.first?.albums?.data.map(Resource.album) ?? [], title: artists.first?.name ?? "")
            }
        case .artist:
            return placeholder("page.artist")
        case .station:
            return placeholder("page.station")
        case .shelf(_, let title):
            return StaticRecipe(content: .placeholder(title: title, message: Strings.text("placeholder.later")))
        }
    }

    private static func placeholder(_ titleKey: String) -> StaticRecipe {
        StaticRecipe(content: .placeholder(title: Strings.text(titleKey), message: Strings.text("placeholder.later")))
    }
}
