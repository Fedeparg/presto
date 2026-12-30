import Testing
@testable import MusicAPI

@Suite struct LibrarySyncEndpointsTests {
    /// Los mismos parámetros con los que se midió la API.
    @Test func requests() {
        func text(_ request: APIRequest<some Decodable & Sendable>) -> String? { request.cacheKey.removingPercentEncoding }
        #expect(text(.librarySyncAlbums(offset: 200)) == "/v1/me/library/albums?fields[albums]=artwork,contentRating&include=catalog&limit=100&offset=200&sort=-dateAdded")
        #expect(text(.librarySyncSongs()) == "/v1/me/library/songs?fields[library-albums]=name&fields[library-artists]=name&include=albums,artists&limit=100&sort=-dateAdded")
        #expect(text(.librarySyncArtists(limit: 1)) == "/v1/me/library/artists?fields[artists]=artwork&include=catalog&limit=1&sort=name")
        #expect(text(.libraryNewestAlbum) == "/v1/me/library/albums?limit=1&sort=-dateAdded")
        #expect(text(.libraryNewestSong) == "/v1/me/library/songs?limit=1&sort=-dateAdded")
        #expect(text(.libraryPlaylistRevisions()) == "/v1/me/library/playlists?fields[library-playlists]=canEdit,dateAdded,lastModifiedDate,name,playParams&limit=100")
        #expect(APIRequest.librarySyncSongs().requiresUserToken)
    }
}
