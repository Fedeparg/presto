import Foundation
import MusicAPI
import PrestoUI

/// Qué receta monta cada destino de navegación.
enum Recipes {
    /// La biblioteca cambia cuando el usuario añade o quita algo, quizá desde otro dispositivo.
    static let libraryFreshness = Duration.seconds(120)
    /// Cuál es la playlist de favoritas no cambia mientras exista.
    static let favoritesFreshness = Duration.seconds(86_400)
    /// Nadie se cambia el nombre a menudo.
    static let accountFreshness = Duration.seconds(86_400)
    /// Las recomendaciones cambian pocas veces al día.
    static let homeFreshness = Duration.seconds(300)
    /// Álbumes, playlists, artistas y salas: cambian como mucho unas pocas veces al día.
    static let catalogFreshness = Duration.seconds(3600)
    /// Novedades se renueva a diario, y a fondo los viernes.
    static let browseFreshness = Duration.seconds(3600)
    /// Radio cambia más: episodios nuevos cada día y las emisoras que el usuario acaba de escuchar.
    static let radioFreshness = Duration.seconds(600)
    /// Repetir una búsqueda poco después sirve para volver a los mismos resultados.
    static let searchFreshness = Duration.seconds(900)
    /// Las categorías de la búsqueda son casi siempre las mismas.
    static let landingFreshness = Duration.seconds(86_400)

    /// Elementos que se cargan como mucho en «Ver todo». Pasados unos cientos nadie sigue
    /// bajando, y cada página de más alarga la lectura desde la caché.
    static let maximumSeeAll = 500
    static let maximumViewItems = 200

    static func recipe(for route: Route) -> any PageRecipe<PageContent> { recipe(for: route) { nil } }

    /// - Parameter concerts: dónde buscar conciertos ahora mismo. `nil`: en ningún sitio.
    static func recipe(for route: Route, concerts: @escaping @Sendable () -> ConcertSearch?) -> any PageRecipe<PageContent> {
        switch route {
        case .home:
            return HomeRecipe(search: concerts, title: Strings.text("page.home"))
        case .concert(let id):
            return SingleRecipe(request: .catalogConcert(id: id), freshness: catalogFreshness) {
                guard let concert = $0.data.first(where: { !$0.isReference }) else { throw RecipeError.notFound }
                return DisplayMapper.concert(concert)
            } isSaved: { context, cache in
                // It says where the concert is: what was saved of an earlier place, or before turning concerts off, has been deleted and must not come back.
                concerts()?.hasSaved(concert: id, context: context, in: cache) ?? false
            }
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
        case .libraryPlaylists:
            let title = Strings.text("page.allPlaylists")
            return ListRecipe(first: .libraryPlaylists(limit: 100), freshness: libraryFreshness) { DisplayMapper.grid($0.map(Resource.playlist), title: title) }
        case .pins:
            let title = Strings.text("page.pins")
            return ListRecipe(first: .libraryPins, freshness: libraryFreshness) { DisplayMapper.grid($0, title: title) }
        case .libraryMusicVideos:
            let title = Strings.text("page.musicVideos")
            return ListRecipe(first: .libraryMusicVideos(limit: 100), freshness: libraryFreshness) { DisplayMapper.musicVideos($0, title: title) }
        case .madeForYou:
            let title = Strings.text("page.madeForYou")
            return ListRecipe(first: .libraryMadeForYou(limit: 100), freshness: libraryFreshness) { DisplayMapper.grid($0.map(Resource.playlist), title: title) }
        case .album(let id, let library):
            return CollectionRecipe(
                head: library ? .libraryAlbum(id: id) : .catalogAlbumPage(id: id),
                formerHead: library ? nil : .catalogAlbumPage(id: id, popularity: false),
                freshness: library ? libraryFreshness : catalogFreshness,
                embeddedTracks: \.tracks,
                render: DisplayMapper.album
            )
        case .playlist(let id, let library):
            return CollectionRecipe(
                head: library ? .libraryPlaylist(id: id) : .catalogPlaylistPage(id: id),
                freshness: library ? libraryFreshness : catalogFreshness,
                embeddedTracks: \.tracks,
                render: DisplayMapper.playlist
            )
        case .search:
            let title = Strings.text("page.search")
            return SingleRecipe(request: .searchLanding, freshness: landingFreshness) { DisplayMapper.landing($0, title: title) }
        case .browse:
            return editorial(.editorialBrowse, title: Strings.text("page.browse"), freshness: browseFreshness)
        case .radio:
            return RadioRecipe(freshness: radioFreshness, title: Strings.text("page.radio"))
        case .artist(let id, library: true):
            // Un artista de la biblioteca enseña lo que hay suyo en la biblioteca, que es lo que
            // sale de SQLite en cuanto está sincronizada. Esta receta solo se usa antes de eso.
            // `ArtistRecipe` sabe llevarlo a su página del catálogo; falta decidir desde dónde.
            return SingleRecipe(request: .libraryArtist(id: id), freshness: libraryFreshness) {
                guard let page = $0.data.first.flatMap(DisplayMapper.libraryArtist) else { throw RecipeError.notFound }
                return page
            }
        case .artist(let id, library: false):
            return ArtistRecipe(id: id, isLibrary: false, freshness: catalogFreshness)
        case .station:
            // Una emisora no tiene página: se reproduce. La ruta dice cuál es y `MediaCard.playable`, cómo.
            return placeholder(Strings.text("kind.station"))
        case .shelf(let id, let title):
            return ShelfSource(id: id).map { recipe(for: $0, title: title, concerts: concerts) } ?? placeholder(title)
        }
    }

    /// Identificador de la playlist de favoritas. Vacío si la cuenta aún no tiene.
    static let favorites = ListRecipe<Playlist, [String]>(first: .libraryPlaylistTags(), freshness: favoritesFreshness) { $0.filter(\.isFavorites).map(\.id) }

    /// Lo fijado, para la barra lateral. Es la misma respuesta que la de su página.
    static let pins = ListRecipe<Resource, [SidebarPin]>(first: .libraryPins, freshness: libraryFreshness) { $0.compactMap(DisplayMapper.pin) }

    /// La cuenta, al pie de la barra lateral. Hay perfiles sin nombre.
    static let account = ListRecipe<SocialProfile, SidebarAccount>(first: .socialProfile, freshness: accountFreshness) { profiles in
        SidebarAccount(name: profiles.first?.name ?? "", artwork: DisplayMapper.artwork(profiles.first?.artwork))
    }

    private static func recipe(for source: ShelfSource, title: String, concerts: @escaping @Sendable () -> ConcertSearch?) -> any PageRecipe<PageContent> {
        switch source {
        case .concerts:
            return ConcertListRecipe(search: concerts, title: title)
        case .recommendation(let id):
            return CollectionRecipe<Recommendation>(
                head: .recommendationSeeAll(id: id), maximumTracks: maximumSeeAll, freshness: homeFreshness,
                embeddedTracks: { $0.sections.isEmpty ? $0.contents : nil },
                render: { DisplayMapper.seeAll($0, contents: $1, title: title) }
            )
        case .room(let id):
            return CollectionRecipe<EditorialRoom>(
                head: .editorialRoom(id: id), maximumTracks: maximumSeeAll, pageSize: 100, freshness: catalogFreshness,
                embeddedTracks: \.contents,
                render: { DisplayMapper.room($0, contents: $1, title: title) }
            )
        case .multiroom(let id):
            return editorial(.editorialMultiroom(id: id), title: title, freshness: catalogFreshness)
        case .editorialPage(let id):
            return editorial(.editorialPage(id: id), title: title, freshness: browseFreshness)
        case .curator(let id):
            return SingleRecipe(request: .curatorPage(id: id), freshness: catalogFreshness) {
                guard let page = $0.data.first?.grouping?.data.first else { throw RecipeError.notFound }
                return DisplayMapper.editorial(page, title: title)
            }
        case .charts(let genre):
            return SingleRecipe(request: .catalogCharts(genre: genre, limit: 50), freshness: catalogFreshness) { DisplayMapper.charts($0, title: title) }
        case .artistView(let id, let view):
            return viewList(.catalogArtistView(id: id, view: view, limit: 100), view: view, title: title)
        case .albumView(let id, let view):
            return viewList(.catalogAlbumView(id: id, view: view, limit: 100), view: view, title: title)
        case .playlistView(let id, let view):
            return viewList(.catalogPlaylistView(id: id, view: view, limit: 100), view: view, title: title)
        case .search(let term):
            return SingleRecipe(request: .searchPage(term: term), freshness: searchFreshness) { DisplayMapper.results($0, term: term) }
        case .searchType(let type, let term):
            // Los mejores resultados mezclados sobran aquí.
            let request = APIRequest.searchPage(term: term, types: [type], limit: 50).setting("with", to: nil)
            return SearchTypeRecipe(type: type, first: request, freshness: searchFreshness) { DisplayMapper.list($0, title: title) }
        }
    }

    private static func editorial(_ request: APIRequest<Page<EditorialPage>>, title: String, freshness: Duration) -> SingleRecipe<Page<EditorialPage>> {
        SingleRecipe(request: request, freshness: freshness) {
            guard let page = $0.data.first else { throw RecipeError.notFound }
            return DisplayMapper.editorial(page, title: title)
        }
    }

    private static func viewList(_ request: APIRequest<Page<Resource>>, view: String, title: String) -> ListRecipe<Resource, PageContent> {
        ListRecipe(first: request, maximumItems: maximumViewItems, freshness: catalogFreshness) { DisplayMapper.list($0, title: title, view: view) }
    }

    private static func placeholder(_ title: String) -> StaticRecipe {
        StaticRecipe(content: .placeholder(title: title, message: Strings.text("placeholder.later")))
    }
}
