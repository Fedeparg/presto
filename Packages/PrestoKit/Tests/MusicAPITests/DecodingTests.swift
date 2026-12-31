import Foundation
import Testing
@testable import MusicAPI

@Suite struct DecodingTests {
    private func page<T: Decodable & Sendable>(_ name: String, of type: T.Type = Resource.self) throws -> Page<T> {
        let page = try MusicAPIDecoder.decode(Page<T>.self, from: try fixture(name))
        #expect(page.droppedCount == 0)
        return page
    }

    @Test func catalogAlbum() throws {
        let album = try #require(try page("catalog-album", of: Album.self).data.first)
        #expect(album.name == "LUX")
        #expect(album.artistName == "ROSALÍA")
        #expect(album.playParams?.kind == "album")
        #expect(album.artists?.data.first?.name == "ROSALÍA")
        #expect(album.tracks?.data.count == 3)
        guard case .song(let song)? = album.tracks?.data.first else { Issue.record("la primera pista no es una canción"); return }
        #expect(song.trackNumber == 1)
        #expect((song.durationInMillis ?? 0) > 0)
        #expect(song.catalogID == song.id)
        #expect(album.artwork?.bgColor?.count == 6)
        let url = try #require(album.artwork?.url(width: 300, height: 300))
        #expect(url.absoluteString.contains("300x300"))
        #expect(!url.absoluteString.contains("{"))
    }

    @Test func catalogArtistViews() throws {
        let artist = try #require(try page("catalog-artist", of: Artist.self).data.first)
        #expect(artist.views["top-songs"]?.title == "Top canciones")
        #expect(artist.views["top-songs"]?.page.next != nil)
        #expect(artist.views["top-songs"]?.page.data.allSatisfy { $0.type == .songs } == true)
        #expect(artist.views["similar-artists"]?.page.data.first?.type == .artists)
        #expect(artist.albums?.data.isEmpty == false)
    }

    @Test func catalogRest() throws {
        #expect(try page("catalog-playlist", of: Playlist.self).data.first?.tracks?.data.count == 3)
        #expect(try page("catalog-playlist-tracks").data.count == 3)
        #expect(try page("catalog-song", of: Song.self).data.first?.albums?.data.first?.name == "LUX")
        #expect(try page("catalog-songs", of: Song.self).data.map(\.id) == ["1848167530", "1636782444"])
        #expect(try page("catalog-artist-albums", of: Album.self).data.count == 3)
        #expect(try page("catalog-station", of: Station.self).data.first?.isLive == true)
        #expect(try page("catalog-music-video", of: MusicVideo.self).data.first?.durationInMillis != nil)
    }

    @Test func catalogSearch() throws {
        let results = try MusicAPIDecoder.decode(SearchResults.self, from: try fixture("catalog-search"))
        #expect(results.topResults?.data.map(\.type) == [.artists, .albums, .songs])
        #expect(results[.songs]?.data.count == 3)
        #expect(results[.musicVideos]?.data.count == 3)
        #expect(results[.stations] == nil)
        let stations = try MusicAPIDecoder.decode(SearchResults.self, from: try fixture("catalog-search-stations"))
        #expect(stations[.appleCurators]?.data.first?.name != nil)
        #expect(try MusicAPIDecoder.decode(SearchResults.self, from: try fixture("catalog-search-empty")).sections.isEmpty)
    }

    @Test func charts() throws {
        let charts = try MusicAPIDecoder.decode(Charts.self, from: try fixture("catalog-charts"))
        #expect(charts[.songs].first?.name == "Top canciones")
        #expect(charts[.albums].first?.page.data.count == 3)
        #expect(charts[.stations].isEmpty)
    }

    @Test func account() throws {
        let storefront = try #require(try page("me-storefront", of: Storefront.self).data.first)
        #expect(storefront.id == "es")
        #expect(storefront.defaultLanguageTag == "es-ES")
        let account = try MusicAPIDecoder.decode(Account.self, from: try fixture("me-account"))
        #expect(account.hasActiveSubscription == true)
        #expect(account.storefront == "es")
    }

    @Test func recommendations() throws {
        let rows = try page("me-recommendations", of: Recommendation.self).data
        #expect(rows.map(\.title) == ["Escuchado hace poco", "Para ti"])
        try #require(rows.map(\.displayKind) == ["MusicCoverShelf", "MusicNotesHeroShelf"])
        #expect(rows[0].hasSeeAll && !rows[1].hasSeeAll)
        #expect(rows[0].contents?.data.map(\.type) == [.albums, .stations])
        #expect(rows[0].resourceTypes == [.albums, .stations])
    }

    @Test func libraryLists() throws {
        let albums = try page("me-library-albums", of: Album.self)
        #expect(albums.total == 5)
        #expect(albums.next == "/v1/me/library/albums?offset=2")
        #expect(albums.data.first?.dateAdded.flatMap(APIDate.timestamp) != nil)
        #expect(albums.data.first?.releaseDate.flatMap(APIDate.year) == 2020)
        let songs = try page("me-library-songs", of: Song.self).data
        #expect(songs.map(\.catalogID) == ["9000001", nil])
        #expect(try page("me-library-artists", of: Artist.self).data.count == 2)
        #expect(try page("me-recent-played").data.map(\.type) == [.albums, .stations])
    }

    @Test func libraryDetails() throws {
        let album = try #require(try page("me-library-album-detail", of: Album.self).data.first)
        #expect(album.tracks?.data.count == 2)
        #expect(album.catalog?.data.first?.contentRating == .explicit)
        let playlist = try #require(try page("me-library-playlist-detail", of: Playlist.self).data.first)
        #expect(playlist.tracks?.total == 250)
        #expect(playlist.description?.standard == nil)
        #expect(playlist.artwork?.url(width: 10, height: 10)?.absoluteString == "https://example.com/fija/sin-huecos?vkey=1")
        let children = try page("me-library-playlist-folder").data
        #expect(children.map(\.type) == [.libraryPlaylistFolders, .libraryPlaylists])
        #expect(children.map(\.name) == ["Carpeta inventada", "Playlist inventada 2"])
    }

    @Test func librarySearchKeepsAppleOrder() throws {
        let results = try MusicAPIDecoder.decode(SearchResults.self, from: try fixture("me-library-search"))
        #expect(results.sections.map(\.id) == ["library-songs", "library-artists", "library-albums"])
    }

    @Test func badElementsDoNotBreakThePage() throws {
        let page = try MusicAPIDecoder.decode(Page<Resource>.self, from: try fixture("tolerance"))
        try #require(page.data.map(\.id) == ["x1", "s1", "a1", "a2"])
        #expect(page.droppedCount == 4)
        #expect(page.data[0] == .unknown(id: "x1", type: ResourceType(rawValue: "tipo-del-futuro")))
        guard case .song(let song) = page.data[1], case .album(let reference) = page.data[2], case .album(let broken) = page.data[3] else {
            Issue.record("tipos inesperados"); return
        }
        #expect(song.name == "Con campos raros" && song.artistName.isEmpty && song.artwork == nil && song.playParams == nil)
        #expect(!song.isReference)
        #expect(reference.isReference)
        #expect(broken.tracks == nil)
        #expect(broken.artists?.droppedCount == 1)
    }

    @Test func typedPageDropsOtherTypes() throws {
        let page = try MusicAPIDecoder.decode(Page<Album>.self, from: try fixture("tolerance"))
        #expect(page.data.map(\.id) == ["a1", "a2"])
    }

    @Test(arguments: ["{}", "[]", "no es JSON", ""])
    func invalidResponsesThrow(_ text: String) {
        #expect(throws: MusicAPIError.self) { try MusicAPIDecoder.decode(Page<Resource>.self, from: Data(text.utf8)) }
    }

    @Test func playParamsRoundTrip() throws {
        let song = try #require(try page("me-library-songs", of: Song.self).data.first)
        let params = try #require(song.playParams)
        #expect(try JSONDecoder().decode(PlayParams.self, from: try JSONEncoder().encode(params)) == params)
        #expect(params.isLibrary == true && params.reporting == true)
    }
}

/// `spikes/fixtures/me`, junto a la carpeta del repositorio.
private let privateFixtures = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../../spikes/fixtures/me").standardizedFileURL

/// Respuestas reales de la cuenta de quien desarrolla. No están en el repositorio: si la carpeta
/// no existe, estos tests se saltan. Los fallos nunca muestran el contenido.
@Suite(.enabled(if: FileManager.default.fileExists(atPath: privateFixtures.path)))
struct PrivateFixtures {
    private func data(_ name: String) throws -> Data? {
        let file = privateFixtures.appending(path: name + ".json")
        return FileManager.default.fileExists(atPath: file.path) ? try Data(contentsOf: file) : nil
    }

    private func check<T: Decodable & Sendable>(_ name: String, _ type: T.Type) throws {
        guard let data = try data(name) else { return }
        let clock = ContinuousClock()
        var result: Page<T>?
        let time = try clock.measure { result = try MusicAPIDecoder.decode(Page<T>.self, from: data) }
        let page = try #require(result)
        print("\(name): \(data.count / 1024) KB, \(page.data.count) elementos, \(time)")
        let raw = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let expected = (raw["data"] as? [Any])?.count
        let sameCount = page.data.count == expected && page.droppedCount == 0
        #expect(sameCount, "\(name): se han perdido elementos")
    }

    private func unknownCount(_ resources: [Resource]) -> Int {
        resources.count { if case .unknown = $0 { true } else { false } }
    }

    @Test func pages() throws {
        try check("storefront", Storefront.self)
        try check("recommendations", Recommendation.self)
        for name in ["recent-played", "recent-played-tracks", "library-recently-added", "library-playlist-folders-root", "library-album-tracks", "library-playlist-tracks"] {
            try check(name, Resource.self)
            guard let data = try data(name) else { continue }
            let unknown = unknownCount(try MusicAPIDecoder.decode(Page<Resource>.self, from: data).data)
            #expect(unknown == 0, "\(name): tipos desconocidos")
        }
        try check("recent-radio-stations", Station.self)
        for name in ["library-albums", "library-albums-include", "library-album-detail"] { try check(name, Album.self) }
        for name in ["library-songs", "library-songs-include"] { try check(name, Song.self) }
        try check("library-artists", Artist.self)
        for name in ["library-playlists", "library-playlist-detail"] { try check(name, Playlist.self) }
        try check("ratings-probe", Resource.self)
    }

    @Test func relationships() throws {
        if let data = try data("library-songs-include") {
            let songs = try MusicAPIDecoder.decode(Page<Song>.self, from: data).data
            let complete = songs.allSatisfy { $0.catalog != nil && $0.albums != nil && $0.artists != nil && !$0.name.isEmpty && !$0.isReference && $0.playParams != nil }
            #expect(complete)
        }
        if let data = try data("library-playlist-detail") {
            let tracks = try MusicAPIDecoder.decode(Page<Playlist>.self, from: data).data.first?.tracks
            let complete = tracks?.data.isEmpty == false && tracks?.droppedCount == 0 && tracks?.next != nil && tracks?.total != nil
            #expect(complete)
        }
        if let data = try data("recommendations") {
            let rows = try MusicAPIDecoder.decode(Page<Recommendation>.self, from: data).data
            let complete = rows.allSatisfy { $0.title != nil && $0.contents?.data.isEmpty == false && $0.contents?.droppedCount == 0 && unknownCount($0.contents?.data ?? []) == 0 }
            #expect(complete)
        }
    }

    @Test func otherShapes() throws {
        if let data = try data("account") {
            #expect(try MusicAPIDecoder.decode(Account.self, from: data).hasActiveSubscription != nil)
        }
        for name in ["library-search", "catalog-search-with-user"] {
            guard let data = try data(name) else { continue }
            let sections = try MusicAPIDecoder.decode(SearchResults.self, from: data).sections
            let complete = sections.count >= 4 && sections.allSatisfy { !$0.page.data.isEmpty && $0.page.droppedCount == 0 }
            #expect(complete, "\(name)")
        }
    }
}

/// «No lo dice» no es «no tiene»: con lo segundo se apaga el botón de la letra.
@Test func siLaRespuestaNoDiceSiHayLetraNoSeSupone() throws {
    for (json, expected) in [("", nil), ("\"hasLyrics\":false", false), ("\"hasLyrics\":true", true)] as [(String, Bool?)] {
        let song = try MusicAPIDecoder.decode(Song.self, from: Data(#"{"id":"1","type":"songs","attributes":{\#(json)}}"#.utf8))
        #expect(song.hasLyrics == expected)
    }
}
