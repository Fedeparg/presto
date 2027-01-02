import Engine
import Foundation
import MusicAPI
import PrestoUI
import Testing
@testable import AppCore
@testable import Store

@Suite struct DisplayMapperTests {
    @Test func homeBuildsOneShelfPerRecommendationWithContents() throws {
        let page = try Sample.decode(Page<Recommendation>.self, Sample.home)
        guard case .shelves(let title, let shelves) = DisplayMapper.home(page.data, title: "Home") else {
            Issue.record("Inicio no es una página de filas")
            return
        }
        #expect(title == "Home")
        // La recomendación vacía no se pinta.
        #expect(shelves.map(\.id) == ["rec-1", "rec-2"])
        try #require(shelves.map(\.title) == ["Top Picks", "Recently Played"])
        #expect(shelves[0].style == .largeCards)
        #expect(shelves[1].style == .cards)
        #expect(shelves[0].seeAll == nil)
        #expect(shelves[1].seeAll == .shelf(id: "home:rec-2", title: "Recently Played"))
        #expect(shelves[0].items.map(\.route) == [.album(id: "100", library: false), .album(id: "101", library: false)])
        #expect(shelves[1].items.map(\.route) == [.album(id: "102", library: false), .station(id: "ra.1")])
    }

    @Test func albumCardCarriesArtworkAndExplicitFlag() throws {
        let album = try Sample.decode(Resource.self, Sample.album("l.1", name: "Disco", extra: ["contentRating": "explicit"]))
        let card = try #require(DisplayMapper.card(album))
        #expect(card.title == "Disco")
        #expect(card.subtitle == "Artista Inventado")
        #expect(card.isExplicit)
        #expect(card.shape == .square)
        #expect(card.route == .album(id: "l.1", library: true))
        #expect(card.artwork == ArtworkSpec(urlTemplate: "https://example.com/l.1/{w}x{h}bb.jpg", width: 1200, height: 1200, backgroundHex: "102030"))
    }

    @Test func artistCardIsRoundAndTakesThePhotoFromTheCatalog() throws {
        let artist = try Sample.decode(Resource.self, [
            "id": "r.1", "type": "library-artists", "attributes": ["name": "Alguien"],
            "relationships": ["catalog": ["data": [["id": "55", "type": "artists", "attributes": ["name": "Alguien", "artwork": Sample.artwork("foto")]]]]],
        ] as [String: Any])
        let card = try #require(DisplayMapper.card(artist))
        #expect(card.shape == .circle)
        #expect(card.route == .artist(id: "r.1", library: true))
        #expect(card.artwork?.urlTemplate == "https://example.com/foto/{w}x{h}bb.jpg")
        #expect(card.subtitle == nil)
    }

    @Test func resourcesThatCannotBeDrawnAreSkipped() throws {
        let folder = try Sample.decode(Resource.self, Sample.folder("p.f", name: "Carpeta"))
        let unknown = try Sample.decode(Resource.self, ["id": "x", "type": "social-profiles"])
        let reference = try Sample.decode(Resource.self, ["id": "9", "type": "albums"])
        #expect(DisplayMapper.card(folder) == nil)
        #expect(DisplayMapper.card(unknown) == nil)
        // Un recurso que llega solo con su identificador no tiene nada que enseñar.
        #expect(DisplayMapper.card(reference) == nil)
        #expect(DisplayMapper.grid([folder, unknown, reference], title: "T") == .grid(title: "T", []))
    }

    /// Apple's web player marks what is above 0.7, not what is exactly 0.7.
    @Test(arguments: [(nil, false), (0, false), (0.69, false), (0.7, false), (0.701, true), (1, true)] as [(Double?, Bool)])
    func aSongIsPopularAboveTheThreshold(popularity: Double?, isPopular: Bool) throws {
        for var resource in [Sample.song("1", library: false), ["id": "2", "type": "music-videos", "attributes": ["name": "Vídeo", "artistName": "Ana"]]] {
            if let popularity { resource["meta"] = ["popularity": popularity] }
            let row = DisplayMapper.track(try Sample.decode(Resource.self, resource), showsArtwork: false, showsNumber: true)
            #expect(row?.isPopular == isPopular)
        }
    }

    @Test func trackRowReflectsPlayabilityAndOptions() throws {
        let song = try Sample.decode(Resource.self, Sample.song("i.1", name: "Tema", number: 7, explicit: true))
        let unplayable = try Sample.decode(Resource.self, Sample.song("i.2", playable: false))

        let inAlbum = try #require(DisplayMapper.track(song, showsArtwork: false, showsNumber: true))
        #expect(inAlbum.number == 7)
        #expect(inAlbum.artwork == nil)
        #expect(inAlbum.isExplicit)
        #expect(inAlbum.isPlayable)
        #expect(inAlbum.durationMs == 180_000)

        let inPlaylist = try #require(DisplayMapper.track(song, showsArtwork: true, showsNumber: false))
        #expect(inPlaylist.number == nil)
        #expect(inPlaylist.artwork != nil)
        #expect(inPlaylist.album == "Álbum Inventado")

        #expect(DisplayMapper.track(unplayable, showsArtwork: true, showsNumber: false)?.isPlayable == false)
        #expect(DisplayMapper.track(try Sample.decode(Resource.self, Sample.album("l.1")), showsArtwork: true, showsNumber: false) == nil)
    }

    /// Para separar los discos y para ordenar. Fuera de su álbum no se enseña el número, pero se sabe.
    @Test func laCanciónSabeSuSitioEnElÁlbum() throws {
        func place(_ attributes: [String: Any]) throws -> AlbumPlace? {
            var song = Sample.song("i.1", number: 7)
            song["attributes"] = (song["attributes"] as? [String: Any] ?? [:]).merging(attributes) { $1 }
            return DisplayMapper.track(try Sample.decode(Resource.self, song), showsArtwork: true, showsNumber: false)?.place
        }
        #expect(try place(["discNumber": 2]) == AlbumPlace(disc: 2, track: 7))
        #expect(try place([:])?.track == 7)
    }

    @Test func albumDetailHasCaptionFootnoteAndNumberedTracks() throws {
        let album = try Sample.decode(Album.self, Sample.album("l.1", name: "Disco"))
        let tracks = try [Sample.song("i.1", number: 1, duration: 200_000), Sample.song("i.2", number: 2, duration: 220_000)].map { try Sample.decode(Resource.self, $0) }
        guard case .detail(let header, let rows, let more) = DisplayMapper.album(album, tracks: tracks) else {
            Issue.record("El álbum no es una página de detalle")
            return
        }
        #expect(header.title == "Disco")
        #expect(header.subtitle == "Artista Inventado")
        // «Music» es el género comodín de Apple: se prefiere el específico.
        #expect(header.caption == "Pop · 2020")
        #expect(header.footnote == Strings.releaseDate("2020-03-04")! + "\n" + Strings.footnote(songs: 2, milliseconds: 420_000))
        #expect(rows.map(\.number) == [1, 2])
        #expect(rows.allSatisfy { $0.artwork == nil })
        #expect(more.isEmpty)
    }

    @Test func libraryAlbumBorrowsNotesFromItsCatalogVersion() throws {
        let catalog = Sample.album("77", library: false, extra: ["editorialNotes": ["short": "Un <i>gran</i> disco &amp; más."]])
        let album = try Sample.decode(Album.self, Sample.album("l.1", extra: ["artwork": NSNull(), "releaseDate": NSNull()], relationships: ["catalog": ["data": [catalog]]]))
        guard case .detail(let header, _, _) = DisplayMapper.album(album, tracks: []) else {
            Issue.record("El álbum no es una página de detalle")
            return
        }
        #expect(header.description == "Un gran disco & más.")
        #expect(header.artwork?.urlTemplate == "https://example.com/77/{w}x{h}bb.jpg")
        #expect(header.caption == "Pop · 2020")
        #expect(header.footnote == nil)
    }

    /// La carátula es la suya y el color, si no lo trae, el de la del catálogo.
    @Test func loDeLaBibliotecaLlevaElColorDelCatálogo() throws {
        func cover(own: [String: Any]?, catalog: [String: Any]?) throws -> [ArtworkSpec?] {
            var attributes: [String: Any] = ["name": "Costa", "artistName": "Ana"]
            attributes["artwork"] = own
            let related: [String: Any] = catalog.map { ["catalog": ["data": [["id": "77", "type": "albums", "attributes": ["name": "Costa", "artwork": $0]] as [String: Any]]]] } ?? [:]
            let album = try Sample.decode(Album.self, ["id": "l.1", "type": "library-albums", "attributes": attributes, "relationships": related] as [String: Any])
            let list: [String: Any] = catalog.map { ["catalog": ["data": [["id": "pl.1", "type": "playlists", "attributes": ["name": "Costa", "artwork": $0]] as [String: Any]]]] } ?? [:]
            let playlist = try Sample.decode(Playlist.self, ["id": "p.1", "type": "library-playlists", "attributes": attributes, "relationships": list] as [String: Any])
            return [DisplayMapper.album(album, tracks: []), DisplayMapper.playlist(playlist, tracks: [])].map { if case .detail(let header, _, _) = $0 { header.artwork } else { nil } }
        }
        let plain: [String: Any] = ["url": "https://example.com/suya.jpg", "width": 600, "height": 600]
        #expect(try cover(own: plain, catalog: Sample.artwork("77")).allSatisfy { $0 == ArtworkSpec(urlTemplate: "https://example.com/suya.jpg", width: 600, height: 600, backgroundHex: "102030") })
        #expect(try cover(own: plain.merging(["bgColor": "405060"]) { $1 }, catalog: Sample.artwork("77")).allSatisfy { $0?.backgroundHex == "405060" })
        #expect(try cover(own: plain, catalog: nil).allSatisfy { $0 != nil && $0?.backgroundHex == nil })
    }

    /// Adónde lleva pulsar el artista en la página de un álbum.
    private func artistRoute(library: Bool = false, _ relationships: [String: Any]?) throws -> Route? {
        let album = try Sample.decode(Album.self, Sample.album("1", library: library, relationships: relationships))
        guard case .detail(let header, _, _) = DisplayMapper.album(album, tracks: []) else { return nil }
        return header.artists.first?.route
    }

    @Test func elArtistaDelÁlbumLlevaASuPágina() throws {
        let one: [String: Any] = ["id": "7", "type": "artists"], other: [String: Any] = ["id": "8", "type": "artists"]
        let saved: [String: Any] = ["id": "r.7", "type": "library-artists", "attributes": ["name": "Artista Inventado"]]
        #expect(try artistRoute(["artists": ["data": [one, other]]]) == .artist(id: "7", library: false))
        #expect(try artistRoute(library: true, ["artists": ["data": [saved]]]) == .artist(id: "r.7", library: true))
        // Un álbum de la biblioteca prefiere el artista del catálogo, si llega.
        let catalog = Sample.album("77", library: false, relationships: ["artists": ["data": [one]]])
        #expect(try artistRoute(library: true, ["artists": ["data": [saved]], "catalog": ["data": [catalog]]]) == .artist(id: "7", library: false))
        #expect(try artistRoute(["artists": ["data": [Any]()]]) == nil)
        #expect(try artistRoute(nil) == nil)
    }

    /// Con varios, llegan todos y con su nombre: cada uno tendrá su enlace.
    @Test func losArtistasDeUnÁlbumLleganPorSeparado() throws {
        func artist(_ id: String, _ name: String) -> [String: Any] { ["id": id, "type": "artists", "attributes": ["name": name]] }
        let album = try Sample.decode(Album.self, Sample.album("1", library: false, relationships: ["artists": ["data": [artist("7", "Ana"), artist("8", "Hotel Norte")]]]))
        guard case .detail(let header, _, _) = DisplayMapper.album(album, tracks: []) else { Issue.record("no es un álbum"); return }
        #expect(header.artists == [
            ArtistLink(name: "Ana", route: .artist(id: "7", library: false)), ArtistLink(name: "Hotel Norte", route: .artist(id: "8", library: false)),
        ])
    }

    /// Nombres de quienes firman un álbum de la biblioteca. Cada artista, «nombre/número de catálogo».
    private func signers(_ signature: String, among: [String], known: [String] = []) -> [String] {
        func artists(_ all: [String]) -> [LibraryArtist] {
            all.map { text in
                let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                return LibraryArtist(id: "r." + text, name: parts[0], catalogID: parts.count > 1 ? parts[1] : nil, artwork: nil)
            }
        }
        let album = LibraryAlbum(
            id: "l.1", title: "Disco", artist: signature, artwork: nil, isExplicit: false, trackCount: nil, genre: nil, releaseDate: nil,
            dateAdded: nil, catalogID: nil, playParameters: nil
        )
        return LibraryMapper.artists(signing: album.artist, among: artists(among), known: artists(known)).map(\.name)
    }

    @Test func quiénFirmaUnÁlbumDeLaBiblioteca() {
        #expect(signers("Hotel Norte", among: ["Ana", "hotel norte"]) == ["hotel norte"])
        #expect(signers("Los Faros y Hotel Norte", among: ["Hotel Norte", "Los Faros", "Eva"]) == ["Hotel Norte", "Los Faros"])
        #expect(signers("Fairground", among: ["Air"]).isEmpty)
        #expect(signers("Varios artistas", among: ["Ana", ""]).isEmpty)
        #expect(signers("", among: ["", "Ana"]).isEmpty)
    }

    /// En la biblioteca «Ana y Eva» es un artista más, con el número de catálogo de Ana.
    @Test func laFirmaConjuntaSeSeparaSoloSiSeSabeDeQuiénEs() {
        #expect(signers("Ana y Eva", among: ["Ana y Eva/7"], known: ["Ana/7", "Eva/8"]) == ["Ana", "Eva"])
        #expect(signers("Ana y Eva", among: ["Ana y Eva/7"], known: ["Ana/7"]) == ["Ana"])
        // Un grupo con número propio no se separa, aunque haya alguien que se llame como una parte.
        #expect(signers("Ana y Eva", among: ["Ana y Eva/9"], known: ["Ana/7", "Eva/8"]) == ["Ana y Eva"])
        #expect(LibraryMapper.names(in: "Ana, Eva & Los Faros y Hotel Norte") == ["Ana", "Eva", "Los Faros", "Hotel Norte"])
    }

    @Test func playlistDetailShowsArtworkPerTrack() throws {
        let playlist = try Sample.decode(Playlist.self, [
            "id": "p.1", "type": "library-playlists",
            "attributes": ["name": "Mi lista", "description": ["standard": "Para correr"], "curatorName": "Yo"],
        ] as [String: Any])
        let tracks = try [Sample.song("i.1"), Sample.song("i.2")].map { try Sample.decode(Resource.self, $0) }
        guard case .detail(let header, let rows, _) = DisplayMapper.playlist(playlist, tracks: tracks) else {
            Issue.record("La playlist no es una página de detalle")
            return
        }
        #expect(header.title == "Mi lista")
        #expect(header.subtitle == "Yo")
        #expect(header.description == "Para correr")
        #expect(rows.count == 2)
        #expect(rows.allSatisfy { $0.artwork != nil && $0.number == nil })
    }

    @Test func plainTextRemovesMarkup() {
        #expect(DisplayMapper.plainText("Uno<br>Dos<br/>Tres") == "Uno\nDos\nTres")
        #expect(DisplayMapper.plainText("<b>Negrita</b> y <a href=\"x\">enlace</a>") == "Negrita y enlace")
        #expect(DisplayMapper.plainText("  \n ") == nil)
        #expect(DisplayMapper.plainText("") == nil)
        #expect(DisplayMapper.plainText(nil) == nil)
        #expect(DisplayMapper.plainText("5 &lt; 6 &gt; 4 &quot;sí&quot;") == "5 < 6 > 4 \"sí\"")
    }
}

@Suite struct StringsTests {
    @Test func footnoteChoosesSingularAndPlural() {
        #expect(Strings.footnote(songs: 1, milliseconds: 60_000) == Strings.count("count.songs", 1) + ", " + Strings.count("count.minutes", 1))
        #expect(Strings.footnote(songs: 12, milliseconds: 43 * 60_000) == Strings.count("count.songs", 12) + ", " + Strings.count("count.minutes", 43))
        #expect(Strings.count("count.songs", 1) != Strings.count("count.songs", 2))
        #expect(Strings.count("count.songs", 1240, locale: Locale(identifier: "en")).hasPrefix("1,240 "), "con los millares separados")
        #expect(Strings.count("count.songs", 12_345, locale: Locale(identifier: "es")).hasPrefix("12.345 "))
    }

    @Test func footnoteSplitsHoursAndMinutes() {
        #expect(Strings.footnote(songs: 30, milliseconds: 72 * 60_000) == [Strings.count("count.songs", 30), Strings.count("count.hours", 1), Strings.count("count.minutes", 12)].joined(separator: ", "))
        // Horas exactas: sin «0 minutos».
        #expect(Strings.footnote(songs: 30, milliseconds: 120 * 60_000) == [Strings.count("count.songs", 30), Strings.count("count.hours", 2)].joined(separator: ", "))
        // Menos de medio minuto: «0 minutos», no una cadena vacía.
        #expect(Strings.footnote(songs: 1, milliseconds: 10_000) == Strings.count("count.songs", 1) + ", " + Strings.count("count.minutes", 0))
    }

    @Test func everyKeyIsTranslatedInBothLanguages() throws {
        let keys = ["page.search", "page.home", "page.browse", "page.radio", "page.recentlyAdded", "page.artists", "page.albums", "page.songs", "page.allPlaylists", "page.pins", "page.madeForYou", "page.musicVideos", "placeholder.later", "count.songs.one", "count.songs.other", "count.minutes.one", "count.minutes.other", "count.hours.one", "count.hours.other", "error.offline", "error.access", "error.subscription", "error.notFound", "error.generic", "shelf.ownStations", "search.topResults", "search.playlists", "search.stations", "search.empty", "page.removed", "kind.song", "kind.album", "kind.artist", "kind.playlist", "kind.station", "kind.musicVideo"]
        for language in ["en", "es"] {
            let path = try #require(Bundle.module.path(forResource: language, ofType: "lproj"), "Falta \(language).lproj")
            let bundle = try #require(Bundle(path: path))
            for key in keys {
                let value = bundle.localizedString(forKey: key, value: "¿?", table: nil)
                #expect(value != "¿?" && value != key, "Falta «\(key)» en \(language)")
            }
        }
    }
}

@Suite struct ErrorTextTests {
    @Test func mapsFailuresToMessages() {
        #expect(ErrorText.key(for: MusicAPIError.transport(URLError(.notConnectedToInternet))) == "error.offline")
        #expect(ErrorText.key(for: URLError(.timedOut)) == "error.offline")
        #expect(ErrorText.key(for: MusicAccessDenied()) == "error.access")
        #expect(ErrorText.key(for: MusicAPIError.userTokenUnavailable(MusicAccessDenied())) == "error.access")
        #expect(ErrorText.key(for: MusicAPIError.userTokenUnavailable(MusicSessionClosed())) == "error.session")
        #expect(ErrorText.key(for: MusicAPIError.userTokenUnavailable(MusicSessionClosed(isInPresto: true))) == "error.signedOut")
        #expect(ErrorText.key(for: MusicAPIError.userTokenUnavailable(nil)) == "error.generic")
        #expect(ErrorText.key(for: MusicAPIError.unauthorized(.userToken, nil)) == "error.account")
        #expect(ErrorText.key(for: MusicAPIError.rateLimited(retryAfter: 60)) == "error.rateLimited")
        #expect(ErrorText.key(for: MusicAPIError.unauthorized(.subscription, nil)) == "error.subscription")
        #expect(ErrorText.key(for: MusicAPIError.http(status: 404, detail: nil)) == "error.notFound")
        #expect(ErrorText.key(for: MusicAPIError.http(status: 500, detail: nil)) == "error.generic")
        #expect(ErrorText.key(for: RecipeError.notFound) == "error.notFound")
        #expect(ErrorText.key(for: MusicAPIError.decoding("x")) == "error.generic")
        #expect(ErrorText.key(for: MusicAPIError.developerTokenUnavailable(URLError(.notConnectedToInternet))) == "error.offline")
        // El que da el proveedor de verdad.
        #expect(ErrorText.key(for: MusicAPIError.developerTokenUnavailable(DeveloperTokenError.transport(.notConnectedToInternet))) == "error.offline")
        #expect(ErrorText.key(for: MusicAPIError.developerTokenUnavailable(DeveloperTokenError.scriptNotFound)) == "error.generic")
        #expect(ErrorText.key(for: CocoaError(.fileNoSuchFile)) == "error.generic")
        #expect(!ErrorText.describe(RecipeError.notFound).isEmpty)
    }

    /// Cada fallo del reproductor dice su causa cuando se sabe, y en los dos idiomas.
    @Test func playbackFailuresSayWhy() throws {
        let messages: [(PlayerError, String)] = [
            (.offline, "error.offline"), (.deviceLimit, "error.deviceLimit"), (.notPlayable(title: ""), "error.unavailable"), (.notLoaded(title: ""), "error.notLoaded"),
            (.timedOut(title: ""), "error.playbackTimeout"), (.serviceInterrupted, "error.audioService"), (.notPrepared(title: ""), "error.playback"),
            (.framework(domain: "", code: 0, message: ""), "error.playback"), (.notAuthorized, "error.access"), (.noSubscription, "error.subscription")
        ]
        for (error, key) in messages {
            #expect(ErrorText.key(for: error) == key)
            for language in ["en", "es"] {
                let bundle = try #require(Bundle.module.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
                #expect(bundle.localizedString(forKey: key, value: "¿?", table: nil) != "¿?", "Falta «\(key)» en \(language)")
            }
        }
    }

    /// Reintentar no arregla una sesión cerrada ni un permiso que falta: se ofrece ir a donde se arregla.
    @Test func saysWhereToFixIt() {
        func fix(_ error: any Error) -> PageErrorFix? { PageState(content: nil, failure: error).errorFix }
        // La del Mac no se inicia en los ajustes de Presto.
        #expect(fix(MusicAPIError.userTokenUnavailable(MusicSessionClosed())) == .musicApp)
        #expect(fix(MusicAPIError.userTokenUnavailable(MusicSessionClosed(isInPresto: true))) == .prestoSettings)
        #expect(fix(MusicAPIError.userTokenUnavailable(MusicAccessDenied())) == .musicPrivacy)
        #expect(fix(MusicAPIError.unauthorized(.userToken, nil)) == nil && fix(URLError(.timedOut)) == nil)
        #expect(PageState(content: nil, failure: URLError(.timedOut)).errorMessage == Strings.text("error.offline"))
    }
}
