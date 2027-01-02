import Foundation
import Testing
@testable import MusicAPI

/// Peticiones de las páginas de Novedades, Radio, «Ver todo», artista, búsqueda, álbum y playlist.
@Suite struct PageRequestTests {
    /// Ruta y parámetros sin codificar, con los `fields` aparte, que son largos.
    private func parts<T>(_ request: APIRequest<T>) -> (path: String, own: [String: String], fields: Set<String>) {
        let all = Dictionary(uniqueKeysWithValues: request.parameters.map { ($0.name, $0.value) })
        let fields = all.keys.filter { $0.hasPrefix("fields[") }
        return (request.path, all.filter { !$0.key.hasPrefix("fields[") }, Set(fields.map { String($0.dropFirst(7).dropLast()) }))
    }

    private let cards: Set<String> = ["albums", "playlists", "songs", "stations", "music-videos"]

    /// Comprueba que la clave es estable, se puede usar como URL y no cambia al leerla de vuelta.
    private func checkKey<T>(_ request: APIRequest<T>) {
        let resolved = request.resolved(storefront: "es", language: "en-GB")
        #expect(!resolved.needsStorefront && resolved["l"] == "en-GB")
        #expect(URL(string: "https://example.com" + resolved.cacheKey) != nil)
        #expect(APIRequest<T>(relativeURL: resolved.cacheKey) == resolved)
    }

    @Test func editorialPages() {
        for (request, name) in [(APIRequest.editorialBrowse, "music"), (APIRequest.editorialRadio, "radio")] {
            checkKey(request)
            let (path, own, fields) = parts(request)
            #expect(path == "/v1/editorial/{storefront}/groupings")
            // Con `omit` Apple devuelve la página vacía.
            #expect(own == ["name": name, "platform": "web", "tabs": "subscriber"])
            #expect(fields == cards.union(["uploaded-videos", "apple-curators"]))
            #expect(!request.requiresUserToken)
        }
        #expect(APIRequest.editorialRadio["fields[stations]"] == "artwork,durationInMillis,editorialNotes,isLive,kind,name,playParams,streamingRadioSubType")
        let videos = parts(APIRequest.editorialPage(id: "132342"))
        #expect(videos.path == "/v1/editorial/{storefront}/groupings/132342" && videos.own == ["platform": "web", "tabs": "subscriber"])
        let multiroom = parts(APIRequest.editorialMultiroom(id: "7"))
        #expect(multiroom.path == "/v1/editorial/{storefront}/multirooms/7" && multiroom.own == ["platform": "web"])
        checkKey(.editorialPage(id: "132342"))
        checkKey(.editorialMultiroom(id: "7"))
    }

    @Test func rooms() {
        let room = parts(APIRequest.editorialRoom(id: "9"))
        #expect(room.path == "/v1/editorial/{storefront}/rooms/9" && room.own == ["platform": "web"])
        #expect(room.fields == cards.union(["uploaded-videos", "apple-curators"]))
        let contents = APIRequest.editorialRoomContents(id: "9", limit: 20, offset: 100)
        #expect(parts(contents).path == "/v1/editorial/{storefront}/rooms/9/contents")
        #expect(parts(contents).own == ["platform": "web", "limit": "20", "offset": "100"])
        checkKey(.editorialRoom(id: "9"))
        checkKey(contents)
    }

    @Test func curatorPage() {
        let request = APIRequest.curatorPage(id: "988984973")
        checkKey(request)
        let (path, own, fields) = parts(request)
        #expect(path == "/v1/catalog/{storefront}/apple-curators/988984973")
        #expect(own == ["platform": "web", "include": "grouping"])
        #expect(!fields.contains("apple-curators"))
    }

    @Test func radio() {
        let personal = APIRequest.personalStation.resolved(storefront: "es", language: "en-GB")
        #expect(personal.cacheKey == "/v1/catalog/es/stations?filter%5Bidentity%5D=personal&l=en-GB")
        #expect(personal.requiresUserToken)
        #expect(APIRequest.recentRadioStations(limit: 30).cacheKey == "/v1/me/recent/radio-stations?limit=30")
    }

    /// Con lo que se sigue al acabarse la cola: nada de la cuenta, y ninguna emisora.
    @Test func similarSongs() {
        let signers = APIRequest.catalogSongArtists(ids: ["1", "2"])
        checkKey(signers)
        #expect(parts(signers).path == "/v1/catalog/{storefront}/songs" && signers["ids"] == "1,2" && signers["include"] == "artists")
        let songs = APIRequest.catalogArtistsSongs(ids: ["3", "4"]), similar = APIRequest.catalogArtistsSongs(ids: ["3"], similar: true)
        checkKey(songs)
        #expect(parts(songs).path == "/v1/catalog/{storefront}/artists" && songs["ids"] == "3,4" && songs["views"] == "top-songs" && songs["limit[top-songs]"] == "20")
        #expect(similar["views"] == "similar-artists,top-songs" && similar["fields[artists]"] == "name" && similar["omit[resource]"] == "autos")
        #expect(![signers.requiresUserToken, songs.requiresUserToken, similar.requiresUserToken].contains(true))
    }

    @Test func seeAll() throws {
        let madrid = try #require(TimeZone(identifier: "Europe/Madrid"))
        let winter = try #require(APIDate.timestamp("2026-12-30T00:00:00Z")), summer = try #require(APIDate.timestamp("2026-07-01T00:00:00Z"))
        let request = APIRequest.recommendationSeeAll(id: "7-x", timeZone: madrid, date: winter)
        checkKey(request)
        let (path, own, fields) = parts(request)
        #expect(path == "/v1/me/recommendations/7-x/view/see-all")
        #expect(own == [
            "name": "listen-now", "platform": "web", "timezone": "+01:00", "with": "library",
            "types": "albums,artists,editorial-items,library-albums,library-playlists,playlists,stations",
            "limit[contents]": "100", "include[personal-recommendation]": "contents",
        ])
        #expect(fields == cards)
        #expect(request.requiresUserToken)
        #expect(request.cacheKey.contains("timezone=%2B01"))
        #expect(APIRequest.recommendationSeeAll(id: "7-x", timeZone: madrid, date: summer)["timezone"] == "+02:00")
        let newfoundland = try #require(TimeZone(identifier: "America/St_Johns"))
        #expect(APIRequest.recommendationSeeAll(id: "7-x", timeZone: newfoundland, date: winter)["timezone"] == "-03:30")
        #expect(APIRequest.recommendationSeeAll(id: "7-x", timeZone: .gmt, date: winter)["timezone"] == "+00:00")
    }

    /// Lo que pide la app de Apple para su portada: sin `platform` y la zona horaria contesta un 400, y sin
    /// `name` faltan «Recomendaciones» y otras seis filas.
    @Test func home() throws {
        let madrid = try #require(TimeZone(identifier: "Europe/Madrid"))
        let winter = try #require(APIDate.timestamp("2026-12-30T00:00:00Z"))
        let request = APIRequest.home(timeZone: madrid, date: winter)
        checkKey(request)
        let (path, own, fields) = parts(request)
        #expect(path == "/v1/me/recommendations")
        #expect(own == [
            "name": "listen-now", "platform": "desktop", "timezone": "+01:00", "omit[resource]": "autos",
            "types": "albums,apple-curators,artists,editorial-items,music-videos,playlists,songs,stations",
            "extend": "plainEditorialCard,plainEditorialNotes", "extend[playlists]": "artistNames",
            "extend[stations]": "airTime,supportsAirTimeUpdates", "meta[stations]": "inflectionPoints",
        ])
        #expect(request.requiresUserToken)
        #expect(request["fields[playlists]"]?.contains("playlistType") == true)
        // La reseña de cada álbum pesa más que todo lo demás de la respuesta.
        #expect(request["fields[albums]"]?.contains("plainEditorialNotes") == false)
        #expect(!fields.isEmpty)
    }

    @Test func artist() {
        let request = APIRequest.catalogArtistPage(id: "313845115")
        checkKey(request)
        let (path, own, fields) = parts(request)
        #expect(path == "/v1/catalog/{storefront}/artists/313845115")
        #expect(own == [
            "platform": "web", "omit[resource]": "autos", "extend": "editorialArtwork", "include": "default-playable-content,station",
            "include[songs]": "artists", "include[music-videos]": "artists",
            "limit[top-songs]": "24", "views": "appears-on-albums,featured-release,full-albums,latest-release,playlists,similar-artists,singles,top-music-videos,top-songs",
        ])
        #expect(fields == cards.union(["artists"]))
        #expect(request["fields[artists]"] == "artwork,editorialArtwork,genreNames,name,url")

        let view = APIRequest.catalogArtistView(id: "1", view: ViewName.topSongs, limit: 100)
        checkKey(view)
        #expect(view.path == "/v1/catalog/{storefront}/artists/1/view/top-songs")
        #expect(parts(view).own == ["platform": "web", "omit[resource]": "autos", "limit": "100"])
        #expect(APIRequest.libraryArtistCatalog(id: "r.x").cacheKey == "/v1/me/library/artists/r.x/catalog")
        #expect(APIRequest.libraryArtistCatalog(id: "r.x").requiresUserToken)
    }

    @Test func search() {
        let suggestions = APIRequest.searchSuggestions(term: "rosalía & co")
        checkKey(suggestions)
        #expect(suggestions.path == "/v1/catalog/{storefront}/search/suggestions")
        #expect(parts(suggestions).own == [
            "platform": "web", "omit[resource]": "autos", "term": "rosalía & co", "kinds": "terms,topResults",
            "types": "albums,artists,playlists,songs", "limit[results:terms]": "5", "limit[results:topResults]": "8",
        ])
        let results = APIRequest.searchPage(term: "a")
        checkKey(results)
        #expect(results.path == "/v1/catalog/{storefront}/search")
        #expect(parts(results).own == [
            "platform": "web", "omit[resource]": "autos", "term": "a", "with": "topResults", "limit": "10", "include[songs]": "artists", "include[music-videos]": "artists",
            "types": "albums,artists,music-videos,playlists,songs,stations",
        ])
        let landing = APIRequest.searchLanding
        checkKey(landing)
        #expect(landing.path == "/v1/recommendations/{storefront}")
        #expect(parts(landing).own == ["platform": "web", "omit[resource]": "autos", "name": "search-landing", "types": "apple-curators,editorial-items"])
        #expect(parts(landing).fields == ["apple-curators", "editorial-items"])
        #expect(!landing.requiresUserToken)
    }

    @Test func albumAndPlaylist() {
        let album = APIRequest.catalogAlbumPage(id: "1")
        checkKey(album)
        #expect(album.path == "/v1/catalog/{storefront}/albums/1")
        #expect(parts(album).own == [
            "platform": "web", "omit[resource]": "autos", "include": "artists,tracks", "include[songs]": "artists", "include[music-videos]": "artists",
            "meta[albums:tracks]": "popularity",
            "views": "appears-on,more-by-artist,other-versions,related-videos,you-might-also-like",
        ])
        // Recortar los álbumes quitaría al principal la fecha, el sello y el copyright.
        #expect(parts(album).fields == ["songs", "artists", "playlists", "music-videos"])
        #expect(album["fields[songs]"]?.contains("trackNumber") == true)
        #expect(album["fields[music-videos]"]?.contains("trackNumber") == true)

        let playlist = APIRequest.catalogPlaylistPage(id: "pl.1")
        checkKey(playlist)
        #expect(parts(playlist).own == [
            "platform": "web", "omit[resource]": "autos", "include": "tracks", "limit[tracks]": "300", "include[songs]": "artists", "include[music-videos]": "artists",
            "extend": "trackCount", "views": "featured-artists,more-by-curator",
        ])
        #expect(playlist["fields[playlists]"]?.contains("trackCount") == true)
        #expect(APIRequest.catalogAlbumView(id: "1", view: ViewName.moreByArtist).path == "/v1/catalog/{storefront}/albums/1/view/more-by-artist")
        #expect(APIRequest.catalogPlaylistView(id: "pl.1", view: ViewName.featuredArtists).path == "/v1/catalog/{storefront}/playlists/pl.1/view/featured-artists")
    }

    /// What was saved before popularity was asked for is found with the same key as then.
    @Test func theFormerAlbumPageOnlyLacksPopularity() {
        let now = APIRequest.catalogAlbumPage(id: "1"), former = APIRequest.catalogAlbumPage(id: "1", popularity: false)
        #expect(former == now.setting("meta[albums:tracks]", to: nil) && former != now)
        #expect(!former.cacheKey.contains("meta"))
    }

    /// For an album shown from the library: the value, the identifiers and as little else as Apple allows. It is the same for every account.
    @Test func thePopularityOfAnAlbumAloneAsksForNothingElse() {
        let request = APIRequest.catalogAlbumPopularity(id: "1")
        #expect(request.path == "/v1/catalog/{storefront}/albums/1/tracks" && !request.requiresUserToken)
        #expect(parts(request).own == ["omit[resource]": "autos", "limit": "300", "meta[albums:tracks]": "popularity"])
        #expect(parts(request).fields == ["songs", "music-videos"] && request["fields[songs]"] == "name" && request["fields[music-videos]"] == "name")
    }

    /// The songs that do not fit in the album's answer carry it only if it is asked for again.
    @Test func theRestOfALongAlbumAlsoAsksForPopularity() throws {
        let page = Page<Resource>(data: [], next: "/v1/catalog/es/albums/1/tracks?offset=300")
        let next = try #require(APIRequest.catalogAlbumPage(id: "1").next(within: page))
        #expect(next["meta[albums:tracks]"] == "popularity")
        #expect(APIRequest.catalogAlbumPage(id: "1", popularity: false).next(within: page)?["meta[albums:tracks]"] == nil)
    }

    /// Las peticiones de antes conservan su clave: lo guardado en caché sigue valiendo.
    @Test func existingKeysDoNotChange() {
        #expect(APIRequest.catalogAlbum(id: "1").cacheKey == "/v1/catalog/{storefront}/albums/1?include=artists")
        #expect(APIRequest.catalogPlaylist(id: "pl.1", include: ["curator", "tracks"]).cacheKey == "/v1/catalog/{storefront}/playlists/pl.1?include=curator,tracks")
        #expect(APIRequest.recommendations().cacheKey == "/v1/me/recommendations")
    }

    // MARK: Paginación

    @Test func nextPageKeepsFieldsAndPlatform() throws {
        let first = APIRequest.catalogArtistView(id: "313845115", view: ViewName.topSongs, limit: 20).resolved(storefront: "es", language: "en-GB")
        let page = try MusicAPIDecoder.decode(Page<Resource>.self, from: try fixture("artist-view-top-songs"))
        let second = try #require(first.next(after: page))
        #expect(second == first.at(offset: 30))
        let third = try #require(second.next(after: Page(data: [], next: "/v1/catalog/es/artists/313845115/view/top-songs?l=en-GB&offset=48")))
        #expect(third == first.at(offset: 48))
    }

    @Test func roomContinuesInItsContents() throws {
        let request = APIRequest.editorialRoom(id: "6851889799").resolved(storefront: "es", language: "en-GB")
        let room = try #require(try request.decode(try fixture("editorial-room-albums")).data.first)
        let contents = try #require(room.contents)
        let second = try #require(request.next(within: contents))
        #expect(second == APIRequest.editorialRoomContents(id: "6851889799", offset: 100).resolved(storefront: "es", language: "en-GB"))
        let page = try second.decode(try fixture("editorial-room-contents-page2"))
        #expect(second.next(after: page) == second.at(offset: 40))
        #expect(request.next(within: contents, limit: 50)?["limit"] == "50")
    }

    @Test func viewContinuesWithoutTheParametersOfTheArtist() throws {
        let request = APIRequest.catalogArtistPage(id: "313845115").resolved(storefront: "es", language: "en-GB")
        let artist = try #require(try request.decode(try fixture("artist-detail")).data.first)
        let songs = try #require(artist.views[ViewName.topSongs])
        let next = try #require(request.next(within: songs.page))
        let (path, own, fields) = parts(next)
        #expect(path == "/v1/catalog/es/artists/313845115/view/top-songs")
        #expect(own == ["l": "en-GB", "offset": "10", "platform": "web", "omit[resource]": "autos", "include[songs]": "artists", "include[music-videos]": "artists"])
        #expect(fields == cards.union(["artists"]))
        let albums = try #require(artist.views[ViewName.fullAlbums])
        #expect(request.next(within: albums.page) == nil)
    }

    @Test func nestedPagesKeepOnlyTypedIncludes() throws {
        let request = APIRequest<Page<Playlist>>(path: "/v1/x", parameters: [
            "include": "tracks", "include[songs]": "albums", "limit": "5", "limit[tracks]": "300", "extend": "trackCount", "views": "a", "filter[x]": "1",
        ])
        let next = try #require(request.next(within: Page<Resource>(data: [], next: "/v1/x/tracks?offset=300")))
        #expect(next.cacheKey == "/v1/x/tracks?include%5Bsongs%5D=albums&offset=300")
    }

    @Test func searchContinuesByType() throws {
        let first = APIRequest.searchPage(term: "rosalia").resolved(storefront: "es", language: "en-GB")
        let results = try first.decode(try fixture("search-top-results"))
        let second = try #require(first.next(of: .songs, after: results))
        #expect(second.path == "/v1/catalog/es/search")
        #expect(parts(second).own == [
            "l": "en-GB", "offset": "10", "term": "rosalia", "types": "songs", "limit": "10", "platform": "web", "omit[resource]": "autos",
            "include[songs]": "artists", "include[music-videos]": "artists",
        ])
        #expect(parts(second).fields == parts(first).fields)
        let third = second.next(of: .songs, after: try second.decode(try fixture("search-songs-page2")))
        #expect(third?["offset"] == "50" && third?["limit"] == "10")
        // Sin más páginas, y un tipo que no está en los resultados.
        #expect(first.next(of: .artists, after: results) == nil)
        #expect(first.next(of: .stations, after: results) == nil)
    }
}
