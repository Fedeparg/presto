import Foundation
import Testing
@testable import Metrics

/// Lo que se apunta de una petición no puede decir de quién es ni qué escucha.
@Suite struct NetworkLogTests {
    @Test(arguments: [
        ("https://amp-api.music.apple.com/v1/catalog/es/albums/1234567890?l=es-ES", "/v1/catalog/{tienda}/albums/{id}"),
        ("https://amp-api.music.apple.com/v1/me/library/playlists/p.AbCdEf123/tracks?limit=100", "/v1/me/library/playlists/{id}/tracks"),
        ("https://amp-api.music.apple.com/v1/me/library/playlist-folders/p.playlistsroot/children", "/v1/me/library/playlist-folders/{id}/children"),
        ("https://amp-api.music.apple.com/v1/catalog/es/search/suggestions?term=algo%20privado", "/v1/catalog/{tienda}/search/suggestions"),
        ("https://amp-api.music.apple.com/v1/catalog/es/artists/12/view/top-songs", "/v1/catalog/{tienda}/artists/{id}/view/top-songs"),
        ("https://amp-api.music.apple.com/v1/recommendations/es?name=search-landing", "/v1/recommendations/{tienda}"),
        ("https://amp-api.music.apple.com/v1/me/recommendations/6-27s5hU6azhJY/view/see-all", "/v1/me/recommendations/{id}/view/see-all"),
        ("https://is1-ssl.mzstatic.com/image/thumb/Music/aa/bb/foto%20de%20Ana.jpg/300x300bb.webp", "imagen 300x300bb.webp"),
        ("https://store-033.blobstore.apple.com/foto-de-ana?firma=secreta", "otra"),
    ]) func onlyTheShapeOfTheAddressIsKept(address: String, shape: String) throws {
        #expect(NetworkLog.shape(of: try #require(URL(string: address))) == shape)
    }

    @Test(arguments: [
        ("/v1/me/library/albums/l.AbC12?include=tracks · HTTP 200, 12 B", "/v1/me/library/albums/{id} · HTTP 200, 12 B"),
        ("DELETE /v1/me/ratings/songs/99", "DELETE /v1/me/ratings/songs/{id}"),
        ("library-album:l.AbC12 · hit", "library-album · hit"),
        ("home · ok", "home · ok"),
    ]) func detailsLoseWhatIdentifies(detail: String, shape: String) {
        #expect(NetworkLog.shape(ofDetail: detail) == shape)
    }
}
