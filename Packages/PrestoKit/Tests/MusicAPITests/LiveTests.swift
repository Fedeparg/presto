import Foundation
import Testing
@testable import MusicAPI

/// Prueba contra los servidores de Apple. Desactivada por defecto: `PRESTO_LIVE_TESTS=1 swift test`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PRESTO_LIVE_TESTS"] == "1"))
struct LiveTests {
    @Test func tokenAndCatalog() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "presto-live-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ContinuousClock()
        let tokens = WebDeveloperTokenProvider(cacheFile: folder.appending(path: "token.json"))
        let tokenTime = try await clock.measure { _ = try await tokens.developerToken() }
        let client = MusicAPIClient(developerTokens: tokens, userTokens: nil, storefront: "es", language: "es-ES")

        var album: Album?
        let albumTime = try await clock.measure { album = try await client.fetch(.catalogAlbum(id: "1848167516")).data.first }
        #expect(album?.name == "LUX")
        #expect((album?.tracks?.data.count ?? 0) > 10)
        print("token: \(tokenTime) · álbum: \(albumTime), \(album?.tracks?.data.count ?? 0) pistas")

        async let artist = client.fetch(.catalogArtist(id: "313845115"))
        async let search = client.fetch(.catalogSearch(term: "rosalía & co", limit: 2))
        async let charts = client.fetch(.catalogCharts(limit: 2))
        async let playlist = client.fetch(.catalogPlaylist(id: "pl.e88ddddd4fca4fa2bdc7ed276c7d9b35"))
        async let song = client.fetch(.catalogSong(id: "1848167530"))
        async let station = client.fetch(.catalogStation(id: "ra.978194965"))
        #expect(try await artist.data.first?.views.count == 6)
        #expect(try await !search.sections.isEmpty)
        #expect(try await charts[.songs].first?.page.data.count == 2)
        #expect(try await playlist.data.first?.tracks?.data.isEmpty == false)
        #expect(try await song.data.first?.name == "La Perla")
        #expect(try await station.data.first?.isLive == true)

        let first = APIRequest.catalogArtistAlbums(id: "313845115", limit: 3)
        let page = try await client.fetch(first)
        let second = try #require(first.next(after: page))
        #expect(second["limit"] == "3")
        let next = try await client.fetch(second)
        #expect(next.data.count == 3)
        #expect(Set(next.data.map(\.id)).isDisjoint(with: page.data.map(\.id)))

        // Sin token de usuario válido, Apple responde 403 y el cliente lo distingue.
        let withoutUser = MusicAPIClient(developerTokens: tokens, userTokens: InvalidUserToken())
        await #expect { try await withoutUser.storefront() } throws: { error in
            if case MusicAPIError.unauthorized(.userToken, _) = error { true } else { false }
        }
    }

    private struct InvalidUserToken: UserTokenProviding {
        func userToken(developerToken: String, forceRefresh: Bool) -> String { "no-valido" }
    }
}
