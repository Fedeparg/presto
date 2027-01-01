import Foundation
import MusicAPI
import PrestoUI
import Store
import Testing
@testable import AppCore

/// Páginas de catálogo montadas con respuestas reales.
@Suite struct EditorialPageTests {
    private func page(_ name: String) throws -> EditorialPage {
        try #require(try MusicAPIDecoder.decode(Page<EditorialPage>.self, from: try fixture(name)).data.first)
    }

    @Test func browseIsOneRequestAndKeepsAppleOrder() throws {
        let recipe = try #require(Recipes.recipe(for: .browse) as? SingleRecipe<Page<EditorialPage>>)
        let (output, keys) = try run(recipe) { _ in try fixture("editorial-grouping-music") }
        #expect(keys.count == 1 && keys[0].hasPrefix("/v1/editorial/es/groupings?") && keys[0].contains("name=music") && keys[0].contains("l=en-GB"))
        let content = try #require(output)
        #expect(content.title == Strings.text("page.browse"))
        #expect(content.shelves.map(\.title) == [
            "", "Best of 2026", "Best New Songs", "New This Week", "Everyone’s Listening To...", "New Radio Episodes", "Watch Interviews", "New Music Videos",
        ])
        try #require(content.shelves.map(\.style) == [.largeCards] + Array(repeating: .cards, count: 7))
        #expect(content.shelves[0].seeAll == nil)
        #expect(content.shelves[3].seeAll == .shelf(id: "room:6851889799", title: "New This Week"))
    }

    @Test func heroCardsCarryBadgeAndTagline() throws {
        let browse = DisplayMapper.editorial(try page("editorial-grouping-music"), title: "New")
        let hero = try #require(browse.shelves.first?.items.first)
        #expect(hero.badge == "UPDATED PLAYLIST")
        #expect(hero.title == "Today’s Hits" && hero.subtitle == "Apple Music Hits")
        #expect(hero.route == .playlist(id: "pl.f4d106fed2bd41149aaacabb233eb5eb", library: false))

        // Una con frase e imagen propias.
        let radio = try page("editorial-grouping-radio")
        let source = try #require(radio.shelves.first)
        let custom = try #require(DisplayMapper.shelf(source)?.items.last)
        #expect(custom.badge == "LISTEN NOW")
        #expect(custom.subtitle == "In between there are eleven small stories about.")
        #expect(custom.artwork?.urlTemplate == source.children?.data.last?.artwork?.urlTemplate)
    }

    @Test func songCardsCanBePlayed() throws {
        let songs = try #require(DisplayMapper.editorial(try page("editorial-grouping-music"), title: "").shelves.dropFirst(2).first)
        let card = try #require(songs.items.first)
        #expect(card.title == "Solamente Tú (Sinfønico)" && card.subtitle == "Pablo Alborán" && card.route == nil)
        guard case .track(let row)? = card.playable else { Issue.record("no se puede reproducir"); return }
        #expect(row.id == "6841688907" && row.album == "Sinfønico" && row.durationMs == 211_015 && row.isPlayable)
        #expect(songs.items.allSatisfy { if case .track = $0.playable { true } else { false } })
    }

    @Test func radioFollowsTheWebOrderAndSkipsHeroes() throws {
        let radio = try page("editorial-grouping-radio")
        let recent = try MusicAPIDecoder.decode(Page<Station>.self, from: try fixture("me-recent-radio-stations")).data
        let personal = try MusicAPIDecoder.decode(Page<Station>.self, from: try fixture("me-personal-station")).data
        let content = DisplayMapper.radio(radio, recent: recent, personal: personal, title: "Radio")
        try #require(content.shelves.map(\.title) == [
            "On Air Now", Strings.text("shelf.ownStations"), "Latest Radio Episodes", "Watch Interviews", "Apple Music Sessions", "Shows Hosted by Artists", "More to Explore",
        ])
        let live = content.shelves[0].items
        #expect(live.map(\.title) == ["Apple Music 1", "Apple Música Uno"])
        #expect(live.map(\.subtitle) == ["In between there are eleven.", "They say it was a guest."])
        try #require(live.map(\.playable) == [.station(id: "ra.978194965", isLive: true), .station(id: "ra.1740613864", isLive: true)])
        #expect(live[0].route == .station(id: "ra.978194965"))

        // La emisora personal va la primera; un episodio no es una emisión en directo.
        let own = content.shelves[1].items
        #expect(own.map(\.id) == personal.map(\.id) + recent.map(\.id))
        #expect(content.shelves[2].items.first?.playable == .station(id: "ra.6845779114", isLive: false))
    }

    @Test func personalStationIsNotRepeated() throws {
        let radio = try page("editorial-grouping-radio")
        let recent = try MusicAPIDecoder.decode(Page<Station>.self, from: try fixture("me-recent-radio-stations")).data
        try #require(recent.count == 3)
        let shelves = DisplayMapper.radio(radio, recent: recent, personal: [recent[1]], title: "Radio").shelves
        try #require(shelves.count > 1)
        #expect(shelves[1].items.map(\.id) == [recent[1].id, recent[0].id, recent[2].id])
    }

    @Test func ownStationsGoWhereAppleLeavesTheirPlace() throws {
        func element(_ id: String, _ kind: String, children: [[String: Any]] = [], contents: [[String: Any]] = []) -> [String: Any] {
            ["id": id, "type": "editorial-elements", "attributes": ["editorialElementKind": kind, "name": id], "relationships": ["children": ["data": children], "contents": ["data": contents]]]
        }
        func radio(_ elements: [[String: Any]]) throws -> [String] {
            let json: [String: Any] = ["id": "1", "type": "groupings", "relationships": ["tabs": ["data": [["id": "t", "type": "editorial-elements", "relationships": ["children": ["data": elements]]]]]]]
            let page = try Sample.decode(EditorialPage.self, json)
            let recent = try [Sample.decode(Station.self, Sample.station("ra.9"))]
            return DisplayMapper.radio(page, recent: recent, personal: [], title: "").shelves.map(\.id)
        }
        let live = element("vivo", "488", children: [element("e", "489", contents: [Sample.station("ra.1")])])
        let row = element("fila", "326", contents: [Sample.station("ra.2")])
        let hero = element("destacados", "316", children: [element("h", "317", contents: [Sample.station("ra.3")])])
        #expect(try radio([live, row, element("hueco", "332")]) == ["vivo", "fila", "own-stations"])
        #expect(try radio([live, row]) == ["vivo", "own-stations", "fila"])
        // Sin fila en directo, los destacados sí se enseñan y las del usuario abren la página.
        #expect(try radio([hero, row]) == ["own-stations", "destacados", "fila"])
    }

    @Test func showsAndLinksOpenTheirPages() throws {
        let shelves = DisplayMapper.editorial(try page("editorial-grouping-radio"), title: "").shelves
        let show = try #require(shelves.first { $0.title == "Shows Hosted by Artists" }?.items.last)
        #expect(show.title == "Rocket Hour")
        #expect(show.route == .shelf(id: "curator:993269779", title: "Rocket Hour"))
        let links = try #require(shelves.last?.items)
        try #require(links.map(\.title) == ["Acoustic", "African", "Alternative & Indie"])
        #expect(links[0].route == .shelf(id: "room:6737578234", title: "Acoustic"))
    }

    @Test func unknownAndEmptyShelvesAreSkipped() throws {
        let content = DisplayMapper.editorial(try page("editorial-tolerance"), title: "New")
        // Queda solo la estantería conocida; la desconocida lleva contenido, pero no se sabe pintar.
        try #require(content.shelves.map(\.id) == ["e2"])
        #expect(content.shelves[0].seeAll == nil)
        let multiroom = DisplayMapper.editorial(try page("editorial-multiroom"), title: "NYE")
        // La otra solo trae un directo de vídeo, que no se puede poner.
        #expect(multiroom.shelves.map(\.title) == ["Trailer"])
    }

    @Test func radioWithoutAccountStillShowsThePage() throws {
        let recipe = try #require(Recipes.recipe(for: .radio) as? RadioRecipe)
        let (output, keys) = try run(recipe) { $0.contains("/editorial/") ? try fixture("editorial-grouping-radio") : nil }
        #expect(keys.count == 3)
        #expect(output?.shelves.map(\.title).prefix(2) == ["On Air Now", "Latest Radio Episodes"])
        // Sin la página no hay nada que enseñar, aunque lo de la cuenta ya esté.
        var progress = recipe.start()
        try recipe.absorb(try fixture("me-recent-radio-stations"), step: 1, into: &progress)
        #expect(recipe.output(from: progress) == nil)
        #expect(throws: RecipeError.notFound) { try recipe.absorb(Data(#"{"data":[]}"#.utf8), step: 0, into: &progress) }
    }
}

@Suite struct ArtistPageTests {
    @Test func catalogArtist() throws {
        let recipe = try #require(Recipes.recipe(for: .artist(id: "313845115", library: false)) as? ArtistRecipe)
        let (output, keys) = try run(recipe) { _ in try fixture("artist-detail") }
        #expect(keys.count == 1 && keys[0].hasPrefix("/v1/catalog/es/artists/313845115?"))
        let content = try #require(output)
        #expect(content.title == "ROSALÍA")
        try #require(content.shelves.map(\.id) == [
            ViewName.fullAlbums, ViewName.topMusicVideos,
            ViewName.playlists, ViewName.singles, ViewName.appearsOnAlbums, ViewName.similarArtists,
        ])
        guard case .artist(let header, _) = content else { throw CocoaError(.coderInvalidValue) }
        let highlights = try #require(header.highlights), release = try #require(highlights.release)
        #expect(release.card.title == "Where Is Gone? - Single" && release.date != nil)
        #expect(highlights.songs.count == 2 && highlights.details.count == 2)
        #expect(highlights.seeAll == .shelf(id: "artist:top-songs:313845115", title: "Top Songs"))
        // El nombre del artista ya está arriba: aquí va el año.
        #expect(content.shelves[0].items.first?.subtitle.flatMap(Int.init) != nil)
        // Sin más páginas no hay «Ver todo».
        #expect(content.shelves[0].seeAll == nil)
        #expect(content.shelves[5].items.allSatisfy { $0.shape == .circle })
    }

    @Test func libraryArtistIsResolvedToTheCatalogFirst() throws {
        // La ruta de un artista de biblioteca enseña sus álbumes de la biblioteca; esta receta
        // queda para llevarlo desde ahí a su página del catálogo.
        let recipe = ArtistRecipe(id: "r.abc", isLibrary: true, freshness: .zero)
        let (output, keys) = try run(recipe) { try fixture($0.contains("/me/library/") ? "me-library-artist-catalog" : "artist-detail") }
        try #require(keys.count == 2)
        #expect(keys[0] == "/v1/me/library/artists/r.abc/catalog?l=en-GB")
        #expect(keys[1].hasPrefix("/v1/catalog/es/artists/9200001?"))
        #expect(output?.title == "ROSALÍA")
    }

    @Test func libraryArtistWithoutCatalogIsNotFound() {
        let recipe = ArtistRecipe(id: "r.x", isLibrary: true, freshness: .zero)
        var progress = recipe.start()
        #expect(recipe.output(from: progress) == nil)
        #expect(throws: RecipeError.notFound) { try recipe.absorb(Data(#"{"data":[]}"#.utf8), step: 0, into: &progress) }
    }
}

@Suite struct DetailFootTests {
    private func recipe<Head>(_ route: Route, _ type: Head.Type = Head.self) throws -> CollectionRecipe<Head> {
        try #require(Recipes.recipe(for: route) as? CollectionRecipe<Head>)
    }

    @Test func albumHasDateCopyrightAndRelatedShelves() throws {
        let (output, keys) = try run(try recipe(.album(id: "1848167516", library: false), Album.self)) { _ in try fixture("album-detail") }
        #expect(keys.count == 1 && keys[0].contains("views=appears-on,more-by-artist"))
        guard case .detail(let header, let tracks, let more)? = output else { Issue.record("no es un álbum"); return }
        #expect(tracks.map(\.number) == [1, 2])
        let lines = try #require(header.footnote).split(separator: "\n").map(String.init)
        try #require(lines.count == 3)
        #expect(lines[0] == Strings.releaseDate("2025-11-07"))
        #expect(lines[1].hasPrefix(Strings.count("count.songs", 2)))
        #expect(lines[2].hasPrefix("℗ 2025 Columbia Records"))
        // «Otras versiones» llega vacía y no sale.
        try #require(more.map(\.id) == [ViewName.relatedVideos, ViewName.moreByArtist, ViewName.appearsOn, ViewName.youMightAlsoLike])
        #expect(more[1].title == "More by ROSALÍA")
        #expect(more[1].seeAll == .shelf(id: "album:more-by-artist:1848167516", title: "More by ROSALÍA"))
        #expect(more[3].items.map(\.title) == ["VERANO SAUDADE - EP", "EUSEXUA"])
    }

    @Test func labelIsAddedOnlyIfTheCopyrightDoesNotNameIt() throws {
        func footnote(_ label: String) throws -> String? {
            let album = try Sample.decode(Album.self, Sample.album("1", library: false, extra: ["copyright": "℗ 2020 Discos Inventados S.L.", "recordLabel": label, "releaseDate": "2020"]))
            guard case .detail(let header, _, _) = DisplayMapper.album(album, tracks: [try Sample.decode(Resource.self, Sample.song("1"))]) else { return nil }
            return header.footnote
        }
        let songs = Strings.footnote(songs: 1, milliseconds: 180_000)
        // Solo se sabe el año: ya sale en la cabecera.
        #expect(try footnote("Discos Inventados") == songs + "\n℗ 2020 Discos Inventados S.L.")
        #expect(try footnote("Otro Sello") == songs + "\n℗ 2020 Discos Inventados S.L.\nOtro Sello")
    }

    @Test func playlistHasFeaturedArtists() throws {
        let id = "pl.e88ddddd4fca4fa2bdc7ed276c7d9b35"
        let (output, _) = try run(try recipe(.playlist(id: id, library: false), Playlist.self)) { _ in try fixture("playlist-detail") }
        guard case .detail(let header, let tracks, let more)? = output else { Issue.record("no es una playlist"); return }
        #expect(header.title == "ROSALÍA Essentials" && header.description != nil && tracks.count == 4)
        try #require(more.map(\.title) == ["Featured Artists"])
        #expect(more[0].items.map(\.title) == ["ROSALÍA", "Björk", "Yves Tumor", "Yahritza Y Su Esencia"])
        #expect(more[0].seeAll == .shelf(id: "playlist:featured-artists:" + id, title: "Featured Artists"))
    }

    /// `next` no trae los campos: sin reponerlos, las canciones siguientes llegarían enteras.
    @Test func secondPageOfTracksKeepsTheFields() throws {
        let recipe = try recipe(.playlist(id: "pl.1", library: false), Playlist.self)
        let head: [String: Any] = ["id": "pl.1", "type": "playlists", "attributes": ["name": "Larga"], "relationships": [
            "tracks": Sample.page([Sample.song("1", library: false)], next: "/v1/catalog/es/playlists/pl.1/tracks?l=en-GB&offset=300"),
        ]]
        let (output, keys) = try run(recipe) { key in
            Sample.data(Sample.page([key.contains("/tracks?") ? Sample.song("2", library: false) : head]))
        }
        #expect(output?.trackTitles == ["Canción 1", "Canción 2"])
        try #require(keys.count == 2)
        let second = try #require(APIRequest<Page<Resource>>(relativeURL: keys[1]))
        #expect(second.path == "/v1/catalog/es/playlists/pl.1/tracks" && second["offset"] == "300")
        #expect(second["fields[songs]"]?.contains("artistName") == true && second["omit[resource]"] == "autos" && second["platform"] == "web")
        #expect(second["views"] == nil && second["include"] == nil)
    }
}

@Suite struct ShelfPageTests {
    @Test(arguments: [
        (ShelfSource.recommendation(id: "7-abc"), "home:7-abc"), (.room(id: "1"), "room:1"), (.multiroom(id: "2"), "multiroom:2"),
        (.editorialPage(id: "3"), "editorial:3"), (.curator(id: "4"), "curator:4"), (.charts(genre: "34"), "charts:34"), (.charts(genre: nil), "charts:"),
        (.artistView(id: "5", view: "top-songs"), "artist:top-songs:5"), (.albumView(id: "6", view: "x"), "album:x:6"), (.playlistView(id: "pl.7", view: "y"), "playlist:y:pl.7"),
        (.search(term: "ac/dc: live"), "search:ac/dc: live"), (.searchType(.musicVideos, term: "a:b"), "search-music-videos:a:b"),
    ])
    func identifierRoundTrip(_ source: ShelfSource, _ id: String) {
        #expect(source.id == id)
        #expect(ShelfSource(id: id) == source)
        // También por la variable de entorno que elige pantalla.
        #expect(Route(name: source.route(title: id).name) == .shelf(id: id, title: id))
    }

    @Test(arguments: ["", "x", "room:", "otra:1", "artist:top-songs", "artist::5", "search:"])
    func unknownIdentifiers(_ id: String) {
        #expect(ShelfSource(id: id) == nil)
        #expect(Recipes.recipe(for: .shelf(id: id, title: "Fila")) is StaticRecipe)
    }

    @Test func roomFollowsItsContents() throws {
        let recipe = try #require(Recipes.recipe(for: .shelf(id: "room:6851889799", title: "?")) as? CollectionRecipe<EditorialRoom>)
        var page = 0
        let (output, keys) = try run(recipe) { _ in
            page += 1
            switch page {
            case 1: return try fixture("editorial-room-albums")
            case 2: return try fixture("editorial-room-contents-page2")
            default: return Data(#"{"data":[]}"#.utf8)
            }
        }
        #expect(output?.title == "New This Week")
        #expect(output?.cards.count == 8)
        #expect(output?.cards.first?.title == "HOMELESS" && output?.cards.last?.title == "A Little Closer")
        try #require(keys.count == 3)
        #expect(keys[1].hasPrefix("/v1/editorial/es/rooms/6851889799/contents?") && keys[1].contains("limit=100") && keys[1].contains("offset=100"))
        #expect(keys.allSatisfy { $0.contains("fields%5Balbums%5D") })
    }

    @Test func songRoomIsAList() throws {
        let recipe = try #require(Recipes.recipe(for: .shelf(id: "room:1", title: "")) as? CollectionRecipe<EditorialRoom>)
        var progress = recipe.start()
        try recipe.absorb(try fixture("editorial-room-songs"), step: 0, into: &progress)
        guard case .tracks(_, let rows)? = recipe.output(from: progress) else { Issue.record("no es una lista"); return }
        #expect(!rows.isEmpty && rows.allSatisfy { $0.artwork != nil && $0.isPlayable })
    }

    @Test func artistViewUsesTheGivenTitleAndStopsAtTheMaximum() throws {
        let recipe = try #require(Recipes.recipe(for: .shelf(id: "artist:top-songs:313845115", title: "Top Songs")) as? ListRecipe<Resource, PageContent>)
        var page = 0
        let (output, keys) = try run(recipe) { _ in
            page += 1
            return page == 1 ? try fixture("artist-view-top-songs") : Data(#"{"data":[]}"#.utf8)
        }
        #expect(output?.title == "Top Songs")
        #expect(output?.trackTitles == ["La Yugular", "DESPECHÁ", "Antes de Morirme (feat. ROSALÍA)", "Omega (feat. Ralphie Choo)"])
        try #require(keys.count == 2 && keys[0].hasPrefix("/v1/catalog/es/artists/313845115/view/top-songs?") && keys[0].contains("limit=100"))
        #expect(keys[1].contains("offset=30") && keys[1].contains("fields%5Bsongs%5D"))
    }

    @Test func mixedListsAreGrids() throws {
        let resources = try [Sample.song("1"), Sample.album("2", library: false)].map { try Sample.decode(Resource.self, $0) }
        #expect(DisplayMapper.list(resources, title: "T").cards.map(\.id) == ["1", "2"])
        #expect(DisplayMapper.list([], title: "T") == .grid(title: "T", []))
        let albums = DisplayMapper.list([resources[1]], title: "T", view: ViewName.fullAlbums)
        #expect(albums.cards.first?.subtitle == "2020")
        #expect(DisplayMapper.list([resources[1]], title: "T", view: ViewName.appearsOnAlbums).cards.first?.subtitle == "Artista Inventado")
    }

    @Test func homeRowWithAndWithoutSections() throws {
        let recipe = try #require(Recipes.recipe(for: .shelf(id: "home:7-x", title: "Fila")) as? CollectionRecipe<Recommendation>)
        let (flat, keys) = try run(recipe) { _ in try fixture("me-see-all") }
        #expect(keys.count == 1 && keys[0].hasPrefix("/v1/me/recommendations/7-x/view/see-all?") && keys[0].contains("name=listen-now"))
        #expect(flat?.title == "Escuchado hace poco" && flat?.cards.count == 4)
        let (sections, _) = try run(recipe) { _ in try fixture("me-see-all-sections") }
        #expect(sections?.shelves.map(\.title) == ["Sección inventada A", "Sección inventada B"])
        #expect(sections?.shelves.map(\.items.count) == [2, 1])
    }

    @Test func curatorPageShowsItsShelves() throws {
        let grouping = String(decoding: try fixture("editorial-grouping-music"), as: UTF8.self)
        let recipe = try #require(Recipes.recipe(for: .shelf(id: "curator:1", title: "Pop")) as? SingleRecipe<Page<Curator>>)
        let (output, keys) = try run(recipe) { _ in Data(#"{"data":[{"id":"1","type":"apple-curators","attributes":{"name":"Apple Music Pop"},"relationships":{"grouping":\#(grouping)}}]}"#.utf8) }
        #expect(keys.first?.hasPrefix("/v1/catalog/es/apple-curators/1?") == true)
        #expect(output?.title == "Pop" && output?.shelves.count == 8)
        var progress = recipe.start()
        #expect(throws: RecipeError.notFound) { try recipe.absorb(Data(#"{"data":[{"id":"1","type":"apple-curators"}]}"#.utf8), step: 0, into: &progress) }
    }

    @Test func charts() throws {
        let recipe = try #require(Recipes.recipe(for: .shelf(id: "charts:34", title: "Charts")) as? SingleRecipe<Charts>)
        let (output, keys) = try run(recipe) { _ in try fixture("catalog-charts") }
        #expect(keys.first?.contains("genre=34") == true)
        let shelves = try #require(output?.shelves)
        #expect(!shelves.isEmpty && shelves.allSatisfy { !$0.items.isEmpty && !$0.title.isEmpty })
        #expect(Set(shelves.map(\.id)).count == shelves.count)
    }
}

@Suite struct SearchPageTests {
    @Test func landingIsOneGroupOfTilesWithItsHeading() throws {
        let recipe = try #require(Recipes.recipe(for: .search) as? SingleRecipe<SearchLanding>)
        let (output, keys) = try run(recipe) { _ in try fixture("search-landing") }
        #expect(keys.count == 1 && keys[0].hasPrefix("/v1/recommendations/es?"))
        // Apple manda una sección por categoría y solo la primera trae título.
        let shelves = try #require(output?.shelves)
        try #require(shelves.count == 1)
        #expect(shelves[0].style == .tiles && shelves[0].title == "Browse Categories")
        let cards = shelves[0].items
        try #require(cards.map(\.title) == ["DJ Mixes", "Dance", "Spatial Audio", "Spanish Pop", "Flamenco", "Charts", "Spanish Rock"])
        #expect(cards[5].route == .shelf(id: "charts:34", title: "Charts"))
        #expect(cards.allSatisfy { $0.artwork != nil && $0.route != nil })
        // La imagen es cuadrada y la ficha apaisada: la recorta el servidor.
        #expect(cards.allSatisfy { $0.artwork?.urlTemplate.contains("{w}x{h}sr") == true })
    }

    @Test func resultsKeepAppleOrderAndLinkToEachType() throws {
        let recipe = try #require(Recipes.recipe(for: .shelf(id: "search:rosalia", title: "rosalia")) as? SingleRecipe<SearchResults>)
        let (output, keys) = try run(recipe) { _ in try fixture("search-top-results") }
        let key = try #require(keys.first)
        #expect(key.contains("term=rosalia") && key.contains("with=topResults"))
        let shelves = try #require(output?.shelves)
        #expect(shelves.map(\.id) == ["topResults", "artists", "songs", "albums", "playlists", "music-videos"])
        try #require(shelves.map(\.title) == ["topResults", "artists", "songs", "albums", "playlists", "music-videos"].map(Strings.searchSection))
        #expect(shelves.map(\.title) == ["search.topResults", "page.artists", "page.songs", "page.albums", "search.playlists", "page.musicVideos"].map(Strings.text), "con el nombre de su sección")
        #expect(shelves[0].style == .compact && shelves[1...].allSatisfy { $0.style == .cards })
        #expect(shelves[0].seeAll == nil && shelves[1].seeAll == nil)
        #expect(shelves[2].seeAll == .shelf(id: "search-songs:rosalia", title: Strings.text("page.songs")))
        #expect(shelves[0].items.map(\.subtitle).first == Strings.text("kind.artist"))
        #expect(shelves[0].items.last?.subtitle?.hasPrefix(Strings.text("kind.song") + " · ") == true)
    }

    @Test func nothingFound() throws {
        let results = try MusicAPIDecoder.decode(SearchResults.self, from: try fixture("catalog-search-empty"))
        #expect(DisplayMapper.results(results, term: "zzz") == .placeholder(title: "zzz", message: Strings.text("search.empty")))
    }

    @Test func oneTypeFollowsItsPages() throws {
        let recipe = try #require(Recipes.recipe(for: .shelf(id: "search-songs:rosalia", title: "Songs")) as? SearchTypeRecipe)
        var page = 0
        let (output, keys) = try run(recipe) { _ in
            page += 1
            return page == 1 ? try fixture("search-songs-page2") : Data(#"{"results":{}}"#.utf8)
        }
        #expect(output?.title == "Songs" && output?.trackTitles.first == "BAGDAD (Cap.7: Liturgia)")
        try #require(keys.count == 2)
        #expect(keys[0].contains("types=songs") && keys[0].contains("limit=50") && !keys[0].contains("with="))
        #expect(keys[1].contains("offset=50") && keys[1].contains("limit=50") && keys[1].contains("fields%5Bsongs%5D"))
    }

    @Test func oneTypeStopsAtTheMaximum() throws {
        let body = Sample.data(["results": ["albums": Sample.page([Sample.album("1", library: false), Sample.album("2", library: false)], next: "/v1/catalog/es/search?offset=2&term=a&types=albums")]])
        let recipe = SearchTypeRecipe(type: .albums, first: .searchPage(term: "a", types: [.albums]), maximumItems: 3, freshness: .zero) { DisplayMapper.list($0, title: "") }
        let (output, keys) = try run(recipe) { _ in body }
        #expect(keys.count == 2 && output?.cards.count == 3)
    }
}
