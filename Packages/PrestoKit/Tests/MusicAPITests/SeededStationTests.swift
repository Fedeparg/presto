import Foundation
import Testing
@testable import MusicAPI

@Suite("Emisora de una canción o de un artista")
struct SeededStationTests {
    @Test func lasRutas() {
        #expect(APIRequest.songStation(catalogID: "11").cacheKey == "/v1/catalog/{storefront}/songs/11/station")
        #expect(APIRequest.artistStation(catalogID: "7").cacheKey == "/v1/catalog/{storefront}/artists/7/station")
        #expect(APIRequest.seededStation(catalogID: "11").cacheKey == "/v1/catalog/{storefront}/stations/ra.11")
        #expect(!APIRequest.songStation(catalogID: "11").requiresUserToken)
    }

    /// Es la emisora que se puede poner a sonar: con su `playParams`, y de canciones.
    @Test(arguments: ["station-song-seeded", "station-artist-seeded"])
    func laRespuestaEsUnaEmisoraDeCanciones(name: String) throws {
        let station = try #require(try APIRequest.songStation(catalogID: "11").decode(try fixture(name)).data.first)
        #expect(station.id.hasPrefix("ra.") && station.playParams != nil && station.playback == .songs)
    }
}
