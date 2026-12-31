import Foundation
import Testing
@testable import MusicAPI

@Suite struct APIRequestTests {
    typealias Request = APIRequest<Page<Resource>>

    @Test func equivalentRequestsShareTheKey() {
        let a = Request(path: "/v1/x", parameters: ["limit": "25", "include": "tracks,artists", "offset": "0"])
        let b = Request(path: "/v1/x", parameters: ["include": "artists,tracks,artists"]).setting("limit", to: "25")
        #expect(a == b)
        #expect(a.cacheKey == b.cacheKey)
        #expect(a.cacheKey == "/v1/x?include=artists,tracks&limit=25")
        #expect(Request(path: "/v1/x").cacheKey == "/v1/x")
    }

    @Test func differentRequestsHaveDifferentKeys() {
        #expect(Request(path: "/v1/x", parameters: ["offset": "25"]).cacheKey != Request(path: "/v1/x").cacheKey)
        // El orden de `ids` fija el orden de la respuesta.
        #expect(APIRequest.catalogSongs(ids: ["2", "1"]).cacheKey != APIRequest.catalogSongs(ids: ["1", "2"]).cacheKey)
    }

    @Test func keyEncodesReservedCharacters() {
        let request = Request(path: "/v1/x", parameters: ["term": "a&b=c d+é", "include[songs]": "albums"])
        #expect(request.cacheKey == "/v1/x?include%5Bsongs%5D=albums&term=a%26b%3Dc%20d%2B%C3%A9")
        #expect(URL(string: "https://example.com" + request.cacheKey) != nil)
        #expect(Request(relativeURL: request.cacheKey) == request)
    }

    @Test func parsesPlusAsSpace() throws {
        let request = try #require(Request(relativeURL: "/v1/catalog/es/search?offset=3&term=apple+music+1&types=stations"))
        #expect(request["term"] == "apple music 1")
    }

    @Test(arguments: ["https://example.com/v1", "//example.com/v1", "@example.com", ""])
    func rejectsForeignURLs(_ text: String) {
        #expect(Request(relativeURL: text) == nil)
    }

    @Test func nextPageKeepsWhatAppleDrops() throws {
        let first = APIRequest.libraryAlbums(limit: 50, include: ["catalog"]).resolved(storefront: "es", language: "es-ES")
        let second = try #require(first.next(after: Page(data: [], next: "/v1/me/library/albums?offset=50")))
        #expect(second == first.at(offset: 50))
        #expect(first.next(after: Page(data: [])) == nil)
    }

    /// Sin `name`, `timezone`, `types` y `meta[stations]` la página siguiente sería la de otra portada.
    @Test func theNextPageOfHomeIsStillHome() throws {
        let first = APIRequest.home().resolved(storefront: "es", language: "es-ES")
        #expect(try #require(first.following("/v1/me/recommendations?offset=24")) == first.at(offset: 24))
    }

    @Test func nextSearchPageNarrowsTypes() throws {
        let first = APIRequest.catalogSearch(term: "rosalia", limit: 3).resolved(storefront: "es", language: nil)
        let second = try #require(first.following("/v1/catalog/es/search?offset=3&term=rosalia&types=albums"))
        #expect(second.cacheKey == "/v1/catalog/es/search?limit=3&offset=3&term=rosalia&types=albums")
    }

    @Test func resolvesStorefrontAndLanguage() {
        let request = APIRequest.catalogAlbum(id: "1", include: [])
        #expect(request.needsStorefront)
        #expect(!request.requiresUserToken)
        let resolved = request.resolved(storefront: "es", language: "es-ES")
        #expect(resolved.cacheKey == "/v1/catalog/es/albums/1?l=es-ES")
        #expect(!resolved.needsStorefront)
        #expect(resolved.resolved(storefront: "us", language: "en-US") == resolved)
        #expect(APIRequest.librarySongs().requiresUserToken)
    }

    @Test func builders() {
        #expect(APIRequest.libraryPlaylistFolderChildren().cacheKey == "/v1/me/library/playlist-folders/p.playlistsroot/children")
        #expect(APIRequest.recommendations(limit: 5).cacheKey == "/v1/me/recommendations?limit=5")
        #expect(APIRequest.libraryPlaylist(id: "p.1").cacheKey == "/v1/me/library/playlists/p.1?include=catalog,tracks")
        #expect(APIRequest.librarySearch(term: "a", types: [.librarySongs], limit: 5).cacheKey == "/v1/me/library/search?limit=5&term=a&types=library-songs")
        #expect(APIRequest.syllableLyrics(songID: "1").cacheKey == "/v1/catalog/{storefront}/songs/1/syllable-lyrics")
        let localized = APIRequest.syllableLyrics(songID: "1", language: "ja")
        #expect(localized["extend"] == "ttmlLocalizations" && localized["l[lyrics]"] == "ja" && localized["l[script]"] == "ja-Jpan")
        #expect(APIRequest.catalogStation(id: "a/b").cacheKey == "/v1/catalog/{storefront}/stations/a%2Fb")
    }

    /// Sin el token de usuario la letra da 404, como una canción sin letra. Así llegó a la
    /// primera prueba contra la API de verdad: todas las canciones «sin letra».
    @Test func laLetraNecesitaElTokenDeUsuario() {
        #expect(APIRequest.syllableLyrics(songID: "1").requiresUserToken)
        #expect(APIRequest.lyrics(songID: "1").requiresUserToken)
        #expect(APIRequest.syllableLyrics(songID: "1").resolved(storefront: "es", language: "es-ES").requiresUserToken)
        #expect(APIRequest.librarySongCatalog(id: "i.x").requiresUserToken)
    }
}
