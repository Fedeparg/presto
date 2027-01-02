import Foundation
import Testing
@testable import MusicAPI

/// Respuestas de las páginas de Novedades, Radio, «Ver todo», artista, búsqueda, álbum y playlist.
@Suite struct PageDecodingTests {
    /// Único recurso de una respuesta, comprobando que no se ha perdido nada.
    private func single<T: Decodable & Sendable>(_ name: String, as type: T.Type = T.self) throws -> T {
        let page = try MusicAPIDecoder.decode(Page<T>.self, from: try fixture(name))
        #expect(page.droppedCount == 0 && page.data.count == 1)
        return try #require(page.data.first)
    }

    // MARK: Inicio

    @Test func home() throws {
        let page = try MusicAPIDecoder.decode(Page<Recommendation>.self, from: try fixture("me-home"))
        #expect(page.droppedCount == 0 && page.data.allSatisfy { $0.contents?.droppedCount == 0 })
        try #require(page.data.map(\.title) == ["Top Picks for You", "Recently Played", "Concerts", "Playlists Made for You", nil, "Replay: Your Top Music"])
        #expect(page.data.map(\.showsReasons) == [true, false, false, false, false, false])
        #expect(page.data.map(\.isHighlighted) == [true, false, false, true, true, true])
        #expect(page.data[4].isSingleHighlight)
        // Las filas corrientes no enseñan nada de esto: no se lee.
        #expect(page.data[1].placements.isEmpty)

        let picks = page.data[0]
        #expect((picks.contents?.data ?? []).map { picks.placements[$0.id]?.reason } == ["We Recommend", "Mood for You", "Made for You", "New Release", "Featuring Kobo Lane", "Trending"])
        // La tarjeta que nombra `meta`, y ninguna si no viene.
        #expect(picks.placements["ra.900"]?.card?.artwork?.urlTemplate.contains("fin-tall") == true)
        #expect(picks.placements["ra.q-FAKE"]?.card == nil)
        // Si nombra una que no está, la que haya.
        #expect(page.data[4].placements["102"]?.card?.notes?.tagline == "Exclusive DJ Mix")
    }

    @Test func homeStationsAndPlaylists() throws {
        let page = try MusicAPIDecoder.decode(Page<Recommendation>.self, from: try fixture("me-home"))
        let picks = try #require(page.data[0].contents?.data)
        guard case .station(let live) = picks[0], case .station(let mood) = picks[1], case .playlist(let mix) = picks[2] else { Issue.record("no es lo que tocaba"); return }
        // `inflectionPoints`, que Apple mantiene al día, antes que `airTime`.
        let start = try #require(APIDate.timestamp("2026-06-15T08:00:00Z")), end = try #require(APIDate.timestamp("2026-06-15T18:00:00Z"))
        #expect(live.airing == DateInterval(start: start, end: end))
        #expect(mood.airing == nil)
        #expect(mood.editorialNotes?.short == "Music to stay in the zone.")
        #expect(mix.artistNames == "Night Tram, Kobo Lane and more")
        guard case .station(let always) = page.data[1].contents?.data.last else { Issue.record("no es una emisora"); return }
        #expect(always.isLive && always.airing == nil && always.stationProviderName == "Apple Music")
        guard case .editorialItem(let item) = page.data[2].contents?.data.first else { Issue.record("no es un enlace"); return }
        #expect(item.name == "Find Concerts Nearby" && item.link?.destination == .web)
    }

    // MARK: Editorial

    @Test func editorialBrowse() throws {
        let page: EditorialPage = try single("editorial-grouping-music")
        #expect(page.id == "651")
        #expect(page.droppedCount == 0)
        #expect(page.shelves.map(\.kind) == [.heroShelf, .shelf, .trackShelf, .shelf, .shelf, .shelf, .shelf, .shelf])
        try #require(page.shelves.map(\.title) == [
            nil, "Best of 2026", "Best New Songs", "New This Week", "Everyone’s Listening To...", "New Radio Episodes", "Watch Interviews", "New Music Videos",
        ])
        #expect(page.shelves.allSatisfy { ($0.contents?.droppedCount ?? 0) == 0 && ($0.children?.droppedCount ?? 0) == 0 })

        let hero = try #require(page.shelves[0].children?.data.first)
        #expect(hero.kind == .hero)
        #expect(hero.badge == "UPDATED PLAYLIST")
        #expect(hero.contents?.data.first?.name == "Today’s Hits")
        #expect(page.shelves[0].roomID == nil && page.shelves[0].contents == nil)

        #expect(page.shelves[2].roomID == "6851889945")
        guard case .song(let song)? = page.shelves[2].contents?.data.first else { Issue.record("no es una canción"); return }
        #expect(song.name == "Solamente Tú (Sinfønico)" && song.durationInMillis == 211_015)
        #expect(page.shelves[5].displayStyle == "expanded")
    }

    @Test func editorialShelvesMixTypes() throws {
        let page: EditorialPage = try single("editorial-grouping-music")
        let videos = try #require(page.shelves.dropFirst(6).first?.contents?.data)
        try #require(videos.map(\.type) == [.uploadedVideos, .musicVideos])
        guard case .musicVideo(let uploaded) = videos[0] else { Issue.record("no es un vídeo"); return }
        #expect(uploaded.name == "Kings of Leon on performing at Apple Music Hall")
        #expect(uploaded.artistName == "Kings of Leon")
        #expect(uploaded.durationInMillis == 1_531_819)
        #expect(uploaded.playParams?.kind == "uploadedVideo")
        #expect(uploaded.artwork != nil)
    }

    @Test func editorialRadio() throws {
        let page: EditorialPage = try single("editorial-grouping-radio")
        try #require(page.shelves.map(\.kind) == [.heroShelf, .liveStationShelf, .shelf, .shelf, .shelf, .shelf, .linkList])

        let heroes = try #require(page.shelves[0].children?.data)
        #expect(heroes.map(\.kind) == [.appleMusicOneHero, .customHero])
        try #require(heroes.map(\.badge) == ["EXCLUSIVE", "LISTEN NOW"])
        #expect(heroes[0].artwork == nil && heroes[1].artwork != nil)
        #expect(heroes[1].tagline == "In between there are eleven small stories about.")

        let live = page.shelves[1]
        #expect(live.title == "On Air Now")
        #expect(live.children?.data.map(\.kind) == [.liveStation, .liveStation])
        #expect(live.children?.data.compactMap { $0.contents?.data.first?.name } == ["Apple Music 1", "Apple Música Uno"])

        guard case .curator(let show)? = page.shelves[5].contents?.data.last else { Issue.record("no es un programa"); return }
        #expect(show.kind == "Show" && show.name == "Rocket Hour")

        let links = page.shelves[6].links
        #expect(links.map(\.label) == ["Acoustic", "African", "Alternative & Indie"])
        #expect(links.map(\.destination) == [.room(id: "6737578234"), .room(id: "6751006840"), .room(id: "6737577917")])
    }

    @Test func editorialMultiroom() throws {
        let page: EditorialPage = try single("editorial-multiroom")
        #expect(page.type == .multirooms)
        #expect(page.name == "New Year’s Eve 2027: Soulection")
        try #require(page.shelves.map(\.kind) == [.paragraph, .roomShelf, .roomShelf])
        #expect(page.shelves[0].text?.hasPrefix("Anyone reading this") == true)
        #expect(page.shelves[1].title == "Trailer")
        #expect(page.shelves[1].contents?.data.first?.type == .musicVideos)
    }

    @Test func editorialRooms() throws {
        let albums: EditorialRoom = try single("editorial-room-albums")
        #expect(albums.title == "New This Week" && albums.kind == .shelf)
        #expect(albums.contents?.data.count == 4)
        #expect(albums.contents?.data.first?.name == "HOMELESS")
        #expect(albums.contents?.next == "/v1/editorial/es/rooms/6851889799/contents?l=en-GB&offset=100")
        let songs: EditorialRoom = try single("editorial-room-songs")
        #expect(songs.kind == .trackShelf && songs.contents?.data.allSatisfy { $0.type == .songs } == true)
        let stations: EditorialRoom = try single("editorial-room-stations")
        #expect(stations.title == "Alternative & Indie" && stations.contents?.data.first?.name == "Alternative Station")
        #expect(stations.contents?.next == nil)

        let second = try MusicAPIDecoder.decode(Page<Resource>.self, from: try fixture("editorial-room-contents-page2"))
        #expect(second.data.map(\.name) == ["2026. July-November", "CODE NOIR", "Garden of Light", "A Little Closer"])
        #expect(second.next?.hasSuffix("offset=40") == true)
    }

    /// La fixture real está recortada y su pestaña no trae estanterías; aquí solo se comprueba la forma.
    @Test func curatorPage() throws {
        let curator: Curator = try single("curator-genre")
        #expect(curator.shortName == "Spanish Pop" && curator.kind == "Genre")
        #expect(curator.grouping?.data.first?.name == "Spanish Pop")
        #expect(curator.grouping?.data.first?.shelves.isEmpty == true)
    }

    @Test func curatorPageUsesTheEditorialModel() throws {
        let grouping = String(decoding: try fixture("editorial-grouping-music"), as: UTF8.self)
        let json = #"{"data":[{"id":"1","type":"apple-curators","attributes":{"name":"Apple Music Pop"},"relationships":{"grouping":\#(grouping)}}]}"#
        let curator = try #require(try MusicAPIDecoder.decode(Page<Curator>.self, from: Data(json.utf8)).data.first)
        #expect(curator.grouping?.data.first?.shelves.count == 8)
    }

    @Test func oddEditorialElementsDoNotBreakThePage() throws {
        let page: EditorialPage = try single("editorial-tolerance")
        // Se descartan el elemento de otro tipo y el que no tiene identificador.
        #expect(page.droppedCount == 2)
        #expect(page.shelves.map(\.id) == ["e1", "e2", "e4", "e5"])
        try #require(page.shelves.map(\.kind) == [.unknown("9999"), .shelf, .unknown(""), .linkList])
        #expect(page.shelves[0].contents?.data.count == 1)
        #expect(page.shelves[1].contents?.data.map(\.id) == ["x1", "9100002"])
        #expect(page.shelves[1].contents?.droppedCount == 2)
        #expect(page.shelves[1].roomID == nil)
        #expect(page.shelves[3].title == nil)
        #expect(page.shelves[3].links.map(\.destination) == [.web])
    }

    @Test func editorialKinds() {
        let known: [(String, EditorialKind)] = [
            ("382", .tab), ("316", .heroShelf), ("317", .hero), ("320", .customHero), ("326", .shelf), ("327", .trackShelf), ("332", .recentlyPlayedStations),
            ("345", .roomShelf), ("383", .appleMusicOneHero), ("391", .linkList), ("488", .liveStationShelf), ("489", .liveStation), ("404", .paragraph),
        ]
        for (code, kind) in known { #expect(EditorialKind(code: code) == kind) }
        #expect(EditorialKind(code: "385") == .unknown("385"))
    }

    // MARK: Radio

    @Test(arguments: [
        ("stations-live", Station.Playback.live, "streaming"),
        ("station-broadcaster", .live, "streaming"),
        ("station-episode", .episode, "streaming"),
        ("station-editorial", .songs, "editorial"),
        ("station-artist-seeded", .songs, "artistSeeded"),
        ("station-song-seeded", .songs, "songSeeded"),
        ("me-personal-station", .songs, "user"),
    ])
    func stationPlayback(_ name: String, _ playback: Station.Playback, _ kind: String) throws {
        let page = try MusicAPIDecoder.decode(Page<Station>.self, from: try fixture(name))
        #expect(page.droppedCount == 0 && !page.data.isEmpty)
        #expect(page.data.allSatisfy { $0.playback == playback && $0.kind == kind })
        #expect(page.data.allSatisfy { $0.isPersonal == (name == "me-personal-station") })
    }

    @Test func stationDetails() throws {
        let episode: Station = try single("station-episode")
        #expect(episode.streamingRadioSubType == "Episode" && episode.durationInMillis == 3_640_000)
        let external: Station = try single("station-broadcaster")
        #expect(external.stationProviderName == "TuneIn" && external.playParams?.hasDrm == false)
    }

    /// Las páginas editoriales no traen `kind`: basta con `isLive` y el formato.
    @Test func stationPlaybackWithoutKind() throws {
        func station(_ attributes: String) throws -> Station {
            let json = #"{"id":"ra.1","type":"stations","attributes":{\#(attributes)}}"#
            return try MusicAPIDecoder.decode(Station.self, from: Data(json.utf8))
        }
        #expect(try station(#""isLive":true"#).playback == .live)
        #expect(try station(#""isLive":false"#).playback == .unknown)
        #expect(try station(#""playParams":{"id":"ra.1","kind":"radioStation","format":"stream"}"#).playback == .episode)
        #expect(try station(#""playParams":{"id":"ra.1","kind":"radioStation","format":"otro"}"#).playback == .unknown)
    }

    @Test func recentStations() throws {
        let page = try MusicAPIDecoder.decode(Page<Station>.self, from: try fixture("me-recent-radio-stations"))
        #expect(page.data.map(\.playback) == [.songs, .live, .episode])
        #expect(page.next != nil)
    }

    // MARK: Inicio

    @Test func seeAll() throws {
        let row: Recommendation = try single("me-see-all")
        #expect(row.title == "Escuchado hace poco")
        #expect(row.sections.isEmpty)
        #expect(row.contents?.data.map(\.type) == [.libraryAlbums, .albums, .stations, .libraryPlaylists])
    }

    @Test func seeAllWithSections() throws {
        let row: Recommendation = try single("me-see-all-sections")
        #expect(row.isGroupRecommendation)
        #expect(row.sections.map(\.title) == ["Sección inventada A", "Sección inventada B"])
        #expect(row.sections.map { $0.contents?.data.count } == [2, 1])
    }

    // MARK: Artista

    @Test func artistPage() throws {
        let artist: Artist = try single("artist-detail")
        #expect(artist.name == "ROSALÍA" && artist.genreNames == ["Pop"])
        #expect(artist.wideArtwork?.width == 4320 && artist.wideArtwork?.height == 1080)
        #expect(artist.artwork?.width == artist.artwork?.height)
        #expect(artist.viewOrder == [
            ViewName.latestRelease, ViewName.topSongs, ViewName.fullAlbums, ViewName.topMusicVideos,
            ViewName.playlists, ViewName.singles, ViewName.appearsOnAlbums, ViewName.similarArtists,
        ])
        #expect(Set(artist.viewOrder) == Set(artist.views.keys))
        #expect(artist.views[ViewName.singles]?.title == "Singles & EPs")
        #expect(artist.views[ViewName.latestRelease]?.page.data.first?.name == "Where Is Gone? - Single")
        #expect(artist.views[ViewName.topMusicVideos]?.page.data.first?.type == .musicVideos)
        #expect(artist.albums == nil)
        guard case .artist(let similar)? = artist.views[ViewName.similarArtists]?.page.data.first else { Issue.record("no es un artista"); return }
        #expect(similar.name == "Nathy Peluso" && similar.wideArtwork == nil)
    }

    @Test func wideArtworkFallsBack() throws {
        let json = #"{"id":"1","type":"artists","attributes":{"name":"A","editorialArtwork":{"vipSquare":{"url":"cuadrada"},"subscriptionHero":{},"bannerUber":{"url":"banner"}}}}"#
        #expect(try MusicAPIDecoder.decode(Artist.self, from: Data(json.utf8)).wideArtwork?.urlTemplate == "banner")
    }

    @Test func artistViewAndLibraryArtist() throws {
        let songs = try MusicAPIDecoder.decode(Page<Resource>.self, from: try fixture("artist-view-top-songs"))
        #expect(songs.data.map(\.name) == ["La Yugular", "DESPECHÁ", "Antes de Morirme (feat. ROSALÍA)", "Omega (feat. Ralphie Choo)"])
        let artist: Artist = try single("me-library-artist-catalog")
        #expect(artist.id == "9200001" && artist.type == .artists && artist.artwork != nil)
    }

    // MARK: Búsqueda

    @Test func suggestions() throws {
        let result = try MusicAPIDecoder.decode(SearchSuggestions.self, from: try fixture("search-suggestions"))
        try #require(result.droppedCount == 0 && result.suggestions.count == 8)
        #expect(result.suggestions[1] == .term(search: "rosalia lux", display: "rosalia lux"))
        let resources = result.suggestions.compactMap { if case .resource(let value) = $0 { value } else { nil } }
        #expect(resources.map(\.type) == [.artists, .albums, .albums, .songs, .playlists])
        #expect(resources.map(\.name) == ["ROSALÍA", "LUX", "LUX (Complete Works)", "La Perla", "ROSALÍA Essentials"])
    }

    @Test func oddSuggestionsAreDropped() throws {
        let json = #"{"results":{"suggestions":[{"kind":"futura"},{"kind":"terms"},{"kind":"topResults"},7,{"kind":"terms","searchTerm":"a"}]}}"#
        let result = try MusicAPIDecoder.decode(SearchSuggestions.self, from: Data(json.utf8))
        #expect(result.suggestions == [.term(search: "a", display: "a")])
        #expect(result.droppedCount == 4)
        #expect(try MusicAPIDecoder.decode(SearchSuggestions.self, from: Data(#"{"results":{}}"#.utf8)).suggestions.isEmpty)
        #expect(throws: MusicAPIError.self) { try MusicAPIDecoder.decode(SearchSuggestions.self, from: Data("{}".utf8)) }
    }

    @Test func searchResults() throws {
        let results = try MusicAPIDecoder.decode(SearchResults.self, from: try fixture("search-top-results"))
        // En el JSON los tipos van por orden alfabético; el bueno está en `meta.results.order`.
        #expect(results.sections.map(\.id) == ["topResults", "artists", "songs", "albums", "playlists", "music-videos"])
        #expect(results.sections.allSatisfy { $0.page.droppedCount == 0 })
        #expect(results.topResults?.data.map(\.type) == [.artists, .albums, .songs])
        #expect(results[.stations] == nil)
        let second = try MusicAPIDecoder.decode(SearchResults.self, from: try fixture("search-songs-page2"))
        #expect(second.sections.map(\.id) == ["songs"])
        #expect(second[.songs]?.data.first?.name == "BAGDAD (Cap.7: Liturgia)")
    }

    @Test func searchLanding() throws {
        let landing = try MusicAPIDecoder.decode(SearchLanding.self, from: try fixture("search-landing"))
        #expect(landing.sections.map(\.title) == ["Browse Categories", nil, nil])
        #expect(landing.sections.map(\.contents.data.count) == [1, 1, 5])
        #expect(landing.sections.allSatisfy { $0.contents.droppedCount == 0 })
        let items = landing.sections.flatMap(\.contents.data)
        try #require(items.map(\.name) == ["DJ Mixes", "Dance", "Spatial Audio", "Spanish Pop", "Flamenco", "Charts", "Spanish Rock"])
        #expect(items.allSatisfy { $0.artwork != nil && $0.artwork?.width == $0.artwork?.height })
        guard case .link(let charts) = items[5] else { Issue.record("no es un enlace"); return }
        #expect(charts.link?.destination == .charts(genre: "34"))
    }

    @Test(arguments: [
        ("https://itunes.apple.com/es/collection/alternative-indie/id171952?fcId=6737577917&l=en-GB&mt=14", EditorialLink.Destination.room(id: "6737577917")),
        ("https://music.apple.com/es/multi-room/6845254117?l=en-GB", .multiroom(id: "6845254117")),
        ("https://itunes.apple.com/WebObjects/MZStore.woa/wa/viewGrouping?cc=es&id=132342", .page(id: "132342")),
        ("https://itunes.apple.com/WebObjects/MZStore.woa/wa/viewTop", .charts(genre: nil)),
        ("https://music.apple.com/concerts", .web),
        ("https://music.apple.com/es/album/1?fcId=", .web),
        ("", .web),
    ])
    func linkDestinations(_ url: String, _ destination: EditorialLink.Destination) throws {
        let link = try MusicAPIDecoder.decode(EditorialLink.self, from: try JSONEncoder().encode(["url": url]))
        #expect(link.destination == destination)
    }

    // MARK: Álbum y playlist

    @Test func albumPage() throws {
        let album: Album = try single("album-detail")
        #expect(album.name == "LUX" && album.releaseDate == "2025-11-07")
        #expect(album.copyright?.hasPrefix("℗ 2025 Columbia Records") == true)
        #expect(album.recordLabel?.isEmpty == false)
        #expect(album.upc == "196873722672" && album.audioTraits == ["hi-res-lossless", "lossless", "lossy-stereo"])
        #expect(album.artists?.data.first?.name == "ROSALÍA")
        guard case .song(let song)? = album.tracks?.data.last else { Issue.record("no es una canción"); return }
        #expect(song.trackNumber == 2 && song.discNumber == 1)
        #expect(song.popularity == nil, "this answer did not ask for it")
        #expect(album.viewOrder == [ViewName.otherVersions, ViewName.relatedVideos, ViewName.moreByArtist, ViewName.appearsOn, ViewName.youMightAlsoLike])
        #expect(album.views[ViewName.moreByArtist]?.title == "More by ROSALÍA")
        #expect(album.views[ViewName.youMightAlsoLike]?.page.data.map(\.name) == ["VERANO SAUDADE - EP", "EUSEXUA"])
        #expect(album.views[ViewName.otherVersions]?.page.data.isEmpty == true)

        let single: Album = try single("album-detail-single")
        #expect(single.isSingle)
        guard case .song(let only)? = single.tracks?.data.first else { Issue.record("not a song"); return }
        #expect(only.popularity == 1)
        #expect(single.upc == "00602508574665", "los ceros de delante son parte del código")
        #expect(single.views[ViewName.otherVersions]?.page.data.first?.name == "Blinding Lights - EP")
        #expect(single.views["audio-extras"]?.title == "More to Hear")
    }

    /// Made up. A value that is not a number is as if it were missing: the song is still there.
    @Test(arguments: [(#""meta": {"popularity": 0.25},"#, 0.25), (#""meta": {"popularity": 0},"#, 0), (#""meta": {},"#, nil), (#""meta": {"popularity": "high"},"#, nil), ("", nil)] as [(String, Double?)])
    func popularity(meta: String, expected: Double?) throws {
        let json = #"{"id": "1", "type": "songs", \#(meta) "attributes": {"name": "Uno", "artistName": "Ana"}}"#
        let song = try MusicAPIDecoder.decode(Song.self, from: Data(json.utf8))
        #expect(song.popularity == expected && song.name == "Uno")
        let video = try MusicAPIDecoder.decode(MusicVideo.self, from: Data(json.replacingOccurrences(of: #""songs""#, with: #""music-videos""#).utf8))
        #expect(video.popularity == expected && video.name == "Uno")
    }

    @Test func playlistPage() throws {
        let playlist: Playlist = try single("playlist-detail")
        #expect(playlist.name == "ROSALÍA Essentials" && playlist.trackCount == 26)
        #expect(playlist.playlistType == "editorial" && playlist.lastModifiedDate != nil)
        #expect(playlist.tracks?.data.count == 4)
        #expect(playlist.viewOrder == [ViewName.moreByCurator, ViewName.featuredArtists])
        let artists = try #require(playlist.views[ViewName.featuredArtists])
        #expect(artists.title == "Featured Artists")
        #expect(artists.page.data.map(\.name) == ["ROSALÍA", "Björk", "Yves Tumor", "Yahritza Y Su Esencia"])
        #expect(playlist.views[ViewName.moreByCurator]?.page.data.isEmpty == true)
    }

    @Test func resourcesWithoutViewsHaveNoOrder() throws {
        let album: Album = try single("catalog-album")
        #expect(album.views.isEmpty && album.viewOrder.isEmpty)
    }
}
