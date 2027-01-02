import Foundation
import Testing
@testable import MusicAPI

/// Prueba contra los servidores de Apple. Desactivada por defecto: `PRESTO_LIVE_TESTS=1 swift test`.
///
/// Solo catálogo público, solo GET y sin token de usuario.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["PRESTO_LIVE_TESTS"] == "1"))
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

    // MARK: Páginas de catálogo

    @Test func editorialPagesAndRooms() async throws {
        let live = try await LiveClient()
        let browse = try #require(try await live.fetch("Novedades", .editorialBrowse).data.first)
        #expect(browse.shelves.count > 5)
        let radio = try #require(try await live.fetch("Radio", .editorialRadio).data.first)
        #expect(radio.shelves.contains { $0.kind == .liveStationShelf })
        for page in [browse, radio] {
            for shelf in page.shelves {
                print("   ", shelf.kind, shelf.displayStyle ?? "-", shelf.title ?? "-", shelf.contents?.data.count ?? 0, shelf.children?.data.count ?? 0, shelf.roomID == nil ? "" : "sala")
            }
        }

        let albums = try #require(browse.shelves.first { $0.roomID != nil && $0.contents?.data.first?.type == .albums })
        let roomRequest = APIRequest.editorialRoom(id: try #require(albums.roomID))
        let room = try #require(try await live.fetch("sala de álbumes", roomRequest).data.first)
        #expect(room.contents?.data.isEmpty == false)
        if let contents = room.contents, let second = roomRequest.next(within: contents, limit: 100) {
            let page = try await live.fetch("sala, página 2", second)
            #expect(!page.data.isEmpty && Set(page.data.map(\.id)).isDisjoint(with: contents.data.map(\.id)))
            if let third = second.next(after: page) { #expect(try await !live.fetch("sala, página 3", third).data.isEmpty) }
        }
        let songs = try #require(browse.shelves.first { $0.kind == .trackShelf }?.roomID)
        #expect(try await live.fetch("sala de canciones", .editorialRoom(id: songs)).data.first?.kind == .trackShelf)
        let shows = try #require(radio.shelves.first { $0.contents?.data.first?.type == .appleCurators })
        let show = try #require(shows.contents?.data.first)
        #expect(try await live.fetch("programa de radio", .curatorPage(id: show.id)).data.first?.grouping?.data.first?.shelves.isEmpty == false)
        #expect(try await live.fetch("sala de programas", .editorialRoom(id: try #require(shows.roomID))).data.first?.contents?.data.isEmpty == false)
        #expect(try await live.fetch("vídeos musicales", .editorialPage(id: "132342")).data.first?.shelves.isEmpty == false)
        if case .room(let id)? = radio.shelves.first(where: { $0.kind == .linkList })?.links.first?.destination {
            #expect(try await live.fetch("sala de un enlace", .editorialRoom(id: id)).data.first?.contents?.data.isEmpty == false)
        }
        try await live.revalidate("Novedades", .editorialBrowse)
        try await live.revalidate("Radio", .editorialRadio)
        try await live.revalidate("sala de álbumes", roomRequest)
    }

    @Test func artistAndViews() async throws {
        let live = try await LiveClient()
        let request = APIRequest.catalogArtistPage(id: "313845115")
        let artist = try #require(try await live.fetch("artista", request).data.first)
        #expect(artist.wideArtwork != nil && artist.viewOrder.count >= 6)
        // Lo que reproduce su botón, y la emisora documentada que hace de reserva.
        #expect(artist.playableContent?.data.isEmpty == false && artist.station?.data.first?.id.isEmpty == false)
        #expect(artist.views.values.allSatisfy { $0.title != nil || $0.page.data.isEmpty })

        for (view, limit) in [(ViewName.topSongs, 100), (ViewName.similarArtists, 100), (ViewName.singles, 100)] {
            let first = APIRequest.catalogArtistView(id: "313845115", view: view, limit: limit)
            let page = try await live.fetch("artista/\(view) limit=\(limit)", first)
            #expect(!page.data.isEmpty)
            if let next = first.next(after: page) {
                let second = try await live.fetch("artista/\(view), página 2", next)
                #expect(!second.data.isEmpty && Set(second.data.map(\.id)).isDisjoint(with: page.data.map(\.id)))
            }
        }
        // Lo mismo siguiendo el `next` que viene dentro de la página del artista.
        let videos = try #require(artist.views[ViewName.topMusicVideos]?.page)
        if let next = request.next(within: videos) { #expect(try await !live.fetch("artista/vídeos desde la página", next).data.isEmpty) }
        try await live.revalidate("artista", request)
    }

    @Test func albumAndPlaylistPages() async throws {
        let live = try await LiveClient()
        let album = try #require(try await live.fetch("álbum", .catalogAlbumPage(id: "1848167516")).data.first)
        #expect(album.copyright != nil && album.recordLabel != nil && album.releaseDate != nil)
        #expect((album.tracks?.data.count ?? 0) > 10)
        let popularity = (album.tracks?.data ?? []).compactMap { if case .song(let song) = $0 { song.popularity } else { nil } }
        #expect(popularity.count > 10 && popularity.allSatisfy { (0...1).contains($0) } && popularity.contains { $0 > 0.7 })
        // Alone, for the albums of the library: the same values.
        let alone = try await live.fetch("álbum, solo lo popular", .catalogAlbumPopularity(id: "1848167516"))
        #expect(alone.next == nil && alone.data.compactMap { if case .song(let song) = $0 { song.popularity } else { nil } } == popularity)
        #expect(album.views[ViewName.moreByArtist]?.page.data.isEmpty == false)
        let more = APIRequest.catalogAlbumView(id: "1848167516", view: ViewName.moreByArtist, limit: 20)
        let page = try await live.fetch("álbum/more-by-artist", more)
        #expect(!page.data.isEmpty)
        if let next = more.next(after: page) { #expect(try await !live.fetch("álbum/more-by-artist, página 2", next).data.isEmpty) }
        try await live.revalidate("álbum", .catalogAlbumPage(id: "1848167516"))

        let id = "pl.e88ddddd4fca4fa2bdc7ed276c7d9b35"
        let playlist = try #require(try await live.fetch("playlist", .catalogPlaylistPage(id: id)).data.first)
        #expect(playlist.description != nil && playlist.trackCount == playlist.tracks?.data.count)
        let artists = APIRequest.catalogPlaylistView(id: id, view: ViewName.featuredArtists, limit: 100)
        let first = try await live.fetch("playlist/featured-artists", artists)
        #expect(!first.data.isEmpty)
        if let next = artists.next(after: first) { #expect(try await !live.fetch("playlist/featured-artists, página 2", next).data.isEmpty) }

        // 250 canciones: todas llegan en la primera respuesta gracias a `limit[tracks]`.
        let long = try #require(try await live.fetch("playlist de 250 canciones", .catalogPlaylistPage(id: "pl.e50ccee7318043eaaf8e8e28a2a55114")).data.first)
        #expect((long.trackCount ?? 0) > 100 && long.tracks?.data.count == long.trackCount && long.tracks?.next == nil)

        // Un álbum con vídeos entre las pistas: también llevan número.
        let found = try await live.fetch("buscar un álbum con vídeos", .searchPage(term: "BEYONCÉ Platinum Edition", types: [.albums]))
        let videoAlbum = try #require(found[.albums]?.data.first { $0.name == "BEYONCÉ (Platinum Edition)" }?.id)
        let videos = try #require(try await live.fetch("álbum con vídeos", .catalogAlbumPage(id: videoAlbum)).data.first)
        let numbers = (videos.tracks?.data ?? []).compactMap { if case .musicVideo(let video) = $0 { video.trackNumber } else { nil } }
        #expect(numbers.count > 10)
    }

    @Test func editorialVideos() async throws {
        let live = try await LiveClient()
        for (type, id) in [(ResourceType.albums, "1848167516"), (.artists, "313845115"), (.playlists, "pl.e88ddddd4fca4fa2bdc7ed276c7d9b35")] {
            let videos = try #require(try await live.fetch("vídeos de \(type.rawValue)", .editorialVideos(type, id: id)).data.first)
            #expect(videos.header?.pathExtension == "m3u8")
        }
    }

    @Test func searchPages() async throws {
        let live = try await LiveClient()
        let suggestions = try await live.fetch("sugerencias", .searchSuggestions(term: "rosal"))
        #expect(suggestions.suggestions.count > 5)
        let request = APIRequest.searchPage(term: "rosalia")
        let results = try await live.fetch("resultados", request)
        #expect(results.sections.first?.id == "topResults")
        print("    secciones:", results.sections.map { "\($0.id) \($0.page.data.count)" }.joined(separator: ", "))
        let next = try #require(request.next(of: .songs, after: results))
        #expect(try await live.fetch("canciones, página 2", next)[.songs]?.data.isEmpty == false)
        for type in [ResourceType.albums, .playlists] {
            let all = APIRequest.searchPage(term: "love", types: [type], limit: 50)
            let page = try await live.fetch("solo \(type.rawValue), limit=50", all)
            print("    llegan", page[type]?.data.count ?? 0, page.sections.map(\.id))
        }
        let landing = try await live.fetch("página inicial de búsqueda", .searchLanding)
        let items = landing.sections.flatMap(\.contents.data)
        #expect(items.count > 20)
        let genre = try #require(items.lazy.compactMap { if case .curator(let value) = $0 { value } else { nil } }.first)
        #expect(try await live.fetch("categoría «\(genre.shortName ?? genre.name)»", .curatorPage(id: genre.id)).data.first?.grouping?.data.first?.shelves.isEmpty == false)
        for case .link(let item) in items { print("    enlace:", item.name, item.link.map { "\($0.destination)" } ?? "-") }
        #expect(try await live.fetch("éxitos", .catalogCharts(limit: 20))[.songs].isEmpty == false)
        #expect(try await live.fetch("nada", .searchPage(term: "zxqwvjkpqqxz")).sections.allSatisfy { $0.page.data.isEmpty })
    }

    /// Cliente sin token de usuario que anota tiempo, tamaño y elementos perdidos de cada respuesta.
    private struct LiveClient {
        let client: MusicAPIClient

        init() async throws {
            let file = FileManager.default.temporaryDirectory.appending(path: "presto-live-\(UUID().uuidString)").appending(path: "token.json")
            let tokens = WebDeveloperTokenProvider(cacheFile: file)
            _ = try await tokens.developerToken()
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            // Sin reintentos ante un 429: si aparece, la prueba tiene que parar.
            client = MusicAPIClient(developerTokens: tokens, userTokens: nil, storefront: "es", language: "en-GB", retryPolicy: RetryPolicy(rateLimitRetries: 0))
        }

        func fetch<Response>(_ name: String, _ request: APIRequest<Response>) async throws -> Response {
            try #require(!request.requiresUserToken)
            let start = ContinuousClock.now
            let data = try await client.data(for: request)
            let elapsed = start.duration(to: .now)
            let value = try request.decode(data)
            var losses = Losses()
            losses.inspect(value)
            print("\(name): \(elapsed.formatted(.units(allowed: [.milliseconds]))) · \(data.count / 1024) KB · descartados \(losses.dropped) · desconocidos \(losses.unknown) · sin atributos \(losses.references)")
            #expect(losses.dropped == 0 && losses.unknown == 0, "\(name)")
            return value
        }

        /// Comprueba que Apple contesta «no ha cambiado» al `ETag` de una respuesta reciente.
        func revalidate<Response>(_ name: String, _ request: APIRequest<Response>) async throws {
            let clock = ContinuousClock()
            guard case .modified(let body, let etag?) = try await client.data(for: request, ifNoneMatch: nil) else {
                Issue.record("\(name): sin ETag")
                return
            }
            let full = try await clock.measure { _ = try await client.data(for: request) }
            var answer = ConditionalResponse.modified(Data(), etag: nil)
            let conditional = try await clock.measure { answer = try await client.data(for: request, ifNoneMatch: etag) }
            #expect(answer == .notModified, "\(name)")
            // Recién pedida, la respuesta sale de la caché de Apple: ambas cifras son de ese caso.
            func text(_ time: Duration) -> String { time.formatted(.units(allowed: [.milliseconds])) }
            print("revalidar \(name) (\(body.count / 1024) KB): entera \(text(full)) · 304 \(text(conditional))")
        }
    }

    /// Recorre un valor decodificado y cuenta lo que se ha perdido por el camino.
    private struct Losses {
        var dropped = 0
        var unknown = 0
        var references = 0

        mutating func inspect(_ value: Any) {
            if let resource = value as? Resource, case .unknown = resource { unknown += 1 }
            for child in Mirror(reflecting: value).children {
                if child.label == "droppedCount" { dropped += child.value as? Int ?? 0 }
                if child.label == "isReference", child.value as? Bool == true { references += 1 }
                inspect(child.value)
            }
        }
    }

    private struct InvalidUserToken: UserTokenProviding {
        func userToken(developerToken: String, forceRefresh: Bool) -> String { "no-valido" }
    }
}
