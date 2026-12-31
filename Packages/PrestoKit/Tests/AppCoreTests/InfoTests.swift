import Foundation
import MusicAPI
@testable import PrestoUI
import Store
import Testing
@testable import AppCore

/// «Obtener información» con la fuente de verdad: lo que hay en la biblioteca y en las páginas guardadas, y ni
/// una sola petición a Apple.
@MainActor
@Suite("Obtener información: lo que añaden la biblioteca y lo guardado")
struct InfoTests {
    let store = LocalStore.inMemory()
    let stub = StubServer { _, _ in .offline }
    let source: LivePageSource
    private let context = APIContext(storefront: "es", language: "es-ES")
    private let added = Date(timeIntervalSince1970: 1_700_000_000)

    init() async throws {
        try store.state.set(context, for: .apiContext)
        let added = added
        try await store.library.write { library in
            _ = try library.save([
                LibraryAlbumRecord(id: "l.1", title: "Costa", artist: "Ana", isExplicit: true, trackCount: 2, genre: "Pop", releaseDate: "2025-11-07", dateAdded: added, catalogID: "70"),
                LibraryAlbumRecord(id: "l.2", title: "Maqueta", artist: "Ana", trackCount: 5),
            ])
            _ = try library.save([
                LibrarySongRecord(id: "i.1", title: "Faro", artist: "Ana", album: "Costa", albumID: "l.1", discNumber: 2, trackNumber: 1, durationInMillis: 100_000, genre: "Folk", releaseDate: "2024-06-01", catalogID: "901"),
                LibrarySongRecord(id: "i.2", title: "Muelle", artist: "Ana", album: "Costa", albumID: "l.1", discNumber: 1, trackNumber: 1, durationInMillis: 200_000, catalogID: "902"),
                LibrarySongRecord(id: "i.3", title: "Prueba", artist: "Ana", album: "Maqueta", albumID: "l.2", trackNumber: 1, durationInMillis: 50_000),
                LibrarySongRecord(id: "a.950", isInLibrary: false, title: "Suelta", artist: "Eva", genre: "Jazz", catalogID: "950"),
            ])
            _ = try library.save([LibraryPlaylistRecord(id: "p.1", name: "Tarde", curator: "Ana", canEdit: false, dateAdded: added, lastModified: "2025-10-09T08:53:20Z", catalogID: "pl.1")])
        }
        let access = makeAccess(stub, store: store)
        source = LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
    }

    // MARK: Lo guardado, inventado

    private func track(_ id: String, _ number: Int, disc: Int) -> [String: Any] {
        ["id": id, "type": "songs", "attributes": ["name": "Pista \(id)", "artistName": "Ana", "trackNumber": number, "discNumber": disc, "durationInMillis": 100_000, "composerName": "Autora \(id)"]]
    }

    private func album(_ id: String = "70", extra: [String: Any] = [:], missing: Int = 0, next: String? = nil) -> [String: Any] {
        var attributes: [String: Any] = [
            "name": "Costa", "artistName": "Ana", "genreNames": ["Música", "Rock"], "releaseDate": "2025-11-07", "trackCount": 4, "recordLabel": "Discos Inventados",
            "copyright": "℗ 2025 Discos Inventados", "upc": "0123456789012", "audioTraits": ["lossless", "lossy-stereo"],
        ]
        attributes.merge(extra) { $1 }
        let tracks = [track("900", 1, disc: 1), track("902", 2, disc: 1), track("903", 3, disc: 1), track("901", 1, disc: 2)] + (0..<missing).map { ["id": "99\($0)", "type": "songs"] }
        return Sample.page([["id": id, "type": "albums", "attributes": attributes, "relationships": ["tracks": Sample.page(tracks, next: next)]]])
    }

    private func save(_ page: [String: Any], as request: some Any) async throws {
        let raw = switch request {
        case let request as APIRequest<Page<Album>>: RawRequest(request, context: context)
        case let request as APIRequest<Page<Playlist>>: RawRequest(request, context: context)
        default: fatalError("petición inesperada")
        }
        try await store.responses.store(JSONSerialization.data(withJSONObject: page), forKey: raw.cacheKey)
    }

    private func info(_ target: LibraryTarget) async throws -> ItemInfo {
        let known = try #require(ItemInfo(target))
        let info = await source.completeInfo(known, of: target)
        #expect(stub.received.isEmpty, "nunca se le pide nada a Apple")
        return info
    }

    private func song(_ id: String, album: Route? = nil) -> LibraryTarget {
        .track(TrackRow(id: id, title: "Faro", artist: "Ana", albumRoute: album), route: .librarySongs)
    }

    private func card(_ route: Route) -> LibraryTarget { .card(MediaCard(id: "x", title: "Costa", route: route)) }

    // MARK: Canciones

    /// Sin la página del álbum, lo de la fila guardada. De cuántas es su puesto no se dice: la biblioteca solo
    /// cuenta las que tiene.
    @Test func unaDeLaBiblioteca() async throws {
        let info = try await info(song("i.1"))
        #expect(info.album == "Costa" && info.trackNumber == 1 && info.discNumber == 2 && info.durationMs == 100_000)
        #expect(info.genre == "Folk" && info.releaseDate == "2024-06-01" && info.isInLibrary == true)
        #expect(info.trackCount == nil && info.recordLabel == nil && info.albumReleaseDate == nil)
    }

    /// Con la página de su álbum guardada, su edición; lo suyo no lo pisa nadie.
    @Test func unaDeLaBibliotecaConSuÁlbumGuardado() async throws {
        try await save(album(), as: APIRequest<Page<Album>>.catalogAlbumPage(id: "70"))
        let info = try await info(song("i.1"))
        #expect(info.genre == "Folk" && info.releaseDate == "2024-06-01", "los suyos")
        #expect(info.albumReleaseDate == "2025-11-07" && info.recordLabel == "Discos Inventados" && info.copyright == "℗ 2025 Discos Inventados")
        #expect(info.trackCount == 1, "la única del segundo disco, no las cuatro del álbum")
        #expect(info.upc == nil && info.audioTraits.isEmpty, "el código y la calidad son del álbum: de la canción no se sabe")
    }

    /// El compositor sale de la página guardada donde esté la canción: la de su álbum o la de la playlist en que se ha visto.
    @Test func elCompositor() async throws {
        #expect(try await info(song("903", album: .album(id: "70", library: false))).composer == nil)
        let page = Sample.page([["id": "pl.1", "type": "playlists", "attributes": ["name": "Tarde", "curatorName": "Apple Music", "trackCount": 1], "relationships": ["tracks": Sample.page([track("950", 1, disc: 1)])]]])
        try await save(page, as: APIRequest<Page<Playlist>>.catalogPlaylistPage(id: "pl.1"))
        let seen = try await info(.track(TrackRow(id: "950", title: "Suelta", artist: "Eva"), route: .playlist(id: "pl.1", library: false)))
        #expect(seen.composer == "Autora 950" && seen.trackCount == nil && seen.artist == "Eva", "de la playlist, solo eso")
        try await save(album(), as: APIRequest<Page<Album>>.catalogAlbumPage(id: "70"))
        #expect(try await info(song("903", album: .album(id: "70", library: false))).composer == "Autora 903")
        #expect(try await info(song("i.1")).composer == "Autora 901", "también la de la biblioteca")
        #expect(try await info(card(.album(id: "70", library: false))).composer == nil)
    }

    @Test func unaDelCatálogo() async throws {
        try await save(album(), as: APIRequest<Page<Album>>.catalogAlbumPage(id: "70"))
        let info = try await info(song("903", album: .album(id: "70", library: false)))
        #expect(info.album == "Costa" && info.trackNumber == 3 && info.discNumber == 1 && info.trackCount == 3)
        #expect(info.genre == "Rock" && info.releaseDate == nil && info.albumReleaseDate == "2025-11-07")
        #expect(info.isInLibrary == nil)
    }

    /// Vista en el catálogo y también en la biblioteca, con otro identificador.
    @Test func unaDelCatálogoQueEstáEnLaBiblioteca() async throws {
        let info = try await info(song("901"))
        #expect(info.isInLibrary == true && info.genre == "Folk" && info.releaseDate == "2024-06-01")
    }

    @Test func unaQueSoloEstáEnUnaPlaylist() async throws {
        let info = try await info(song("a.950"))
        #expect(info.isInLibrary == false && info.genre == "Jazz")
    }

    /// Una recopilación mezcla géneros: el suyo no es el de la canción.
    @Test func elGéneroDeUnaRecopilaciónNoEsElDeLaCanción() async throws {
        try await save(album(extra: ["isCompilation": true]), as: APIRequest<Page<Album>>.catalogAlbumPage(id: "70"))
        #expect(try await info(song("900", album: .album(id: "70", library: false))).genre == nil)
    }

    /// Con canciones en otra página de la respuesta, ni la cuenta del disco ni la suma son de fiar.
    @Test func conCancionesPorLlegarNoSeCuentaNiSeSuma() async throws {
        try await save(album(next: "/v1/catalog/es/albums/70/tracks?offset=4"), as: APIRequest<Page<Album>>.catalogAlbumPage(id: "70"))
        let track = try await info(song("903", album: .album(id: "70", library: false)))
        #expect(track.trackNumber == 3 && track.trackCount == nil)
        let whole = try await info(card(.album(id: "70", library: false)))
        #expect(whole.trackCount == 4 && whole.durationMs == nil)
    }

    @Test func unaSubidaPorElUsuario() async throws {
        let info = try await info(song("i.3"))
        #expect(info.album == "Maqueta" && info.trackNumber == 1 && info.genre == nil && info.recordLabel == nil)
        #expect(try await self.info(song("no-existe")) == ItemInfo(song("no-existe")), "de lo que no hay nada guardado no se añade nada")
    }

    // MARK: Álbumes y playlists

    @Test func unÁlbumDelCatálogo() async throws {
        try await save(album(extra: ["isSingle": true, "contentRating": "explicit"]), as: APIRequest<Page<Album>>.catalogAlbumPage(id: "70"))
        let info = try await info(card(.album(id: "70", library: false)))
        #expect(info.artist == "Ana" && info.trackCount == 4 && info.durationMs == 400_000 && info.genre == "Rock" && info.releaseDate == "2025-11-07")
        #expect(info.upc == "0123456789012" && info.audioTraits == ["lossless", "lossy-stereo"] && info.isSingle && info.isExplicit)
        #expect(info.isInLibrary == true && info.dateAdded == added, "está en la biblioteca con otro identificador")
    }

    @Test func unÁlbumDeLaBiblioteca() async throws {
        try await save(album(), as: APIRequest<Page<Album>>.catalogAlbumPage(id: "70"))
        let info = try await info(card(.album(id: "l.1", library: true)))
        #expect(info.trackCount == 2 && info.durationMs == 300_000, "las que tiene en la biblioteca")
        #expect(info.genre == "Pop" && info.dateAdded == added && info.isInLibrary == true && info.isExplicit)
        #expect(info.upc == "0123456789012" && info.recordLabel == "Discos Inventados", "y la edición, de su página del catálogo")
    }

    /// De las cinco del álbum solo ha llegado una: la suma se quedaría corta.
    @Test func unÁlbumAMediasNoSuma() async throws {
        let info = try await info(card(.album(id: "l.2", library: true)))
        #expect(info.trackCount == 5 && info.durationMs == nil && info.dateAdded == nil)
    }

    @Test func unaPlaylist() async throws {
        let own = try await info(card(.playlist(id: "p.1", library: true)))
        #expect(own.artist == "Ana" && own.dateAdded == added && own.isInLibrary == true)
        #expect(own.lastModified == Date(timeIntervalSince1970: 1_760_000_000))
        let page = Sample.page([["id": "pl.1", "type": "playlists", "attributes": ["name": "Tarde", "curatorName": "Apple Music", "trackCount": 26, "lastModifiedDate": "2025-10-09T08:53:20Z"]]])
        try await save(page, as: APIRequest<Page<Playlist>>.catalogPlaylistPage(id: "pl.1"))
        let catalog = try await info(card(.playlist(id: "pl.1", library: false)))
        #expect(catalog.artist == "Apple Music" && catalog.trackCount == 26 && catalog.lastModified == own.lastModified && catalog.dateAdded == added)
    }

    // MARK: Con su página delante

    /// Lo que enseña el panel de la página que se ve, con ella pintada desde lo guardado.
    private func infoOfPage(at route: Route) async throws -> ItemInfo {
        let root = RootModel(source: source, initialRoute: route, isDebugPanelVisible: false, defaults: ForgetfulDefaults())
        let target = try #require(root.pageTarget)
        root.showInfo(of: target)
        await root.info.completion?.value
        #expect(stub.received.isEmpty)
        return try #require(root.info.item)
    }

    private func playlist(_ id: String, trackCount: Int, next: String?) -> [String: Any] {
        let tracks = [track("900", 1, disc: 1), track("902", 2, disc: 1)]
        return Sample.page([["id": id, "type": "playlists", "attributes": ["name": "Larga", "curatorName": "Apple Music", "trackCount": trackCount], "relationships": ["tracks": Sample.page(tracks, next: next)]]])
    }

    /// Una playlist larga llega página a página. Con solo la primera, el total es el que dice Apple y no el de
    /// las que han llegado, y lo que dura no se sabe.
    @Test func laPáginaDeUnaPlaylistAMedioCargar() async throws {
        let request = APIRequest<Page<Playlist>>.catalogPlaylistPage(id: "pl.9")
        try await save(playlist("pl.9", trackCount: 500, next: "/v1/catalog/es/playlists/pl.9/tracks?offset=2"), as: request)
        let info = try await infoOfPage(at: .playlist(id: "pl.9", library: false))
        #expect(info.trackCount == 500 && info.durationMs == nil)
    }

    @Test func laPáginaDeUnaPlaylistEntera() async throws {
        try await save(playlist("pl.9", trackCount: 2, next: nil), as: APIRequest<Page<Playlist>>.catalogPlaylistPage(id: "pl.9"))
        let info = try await infoOfPage(at: .playlist(id: "pl.9", library: false))
        #expect(info.trackCount == 2 && info.durationMs == 200_000, "lo que dura solo lo sabe su página")
    }

    @Test(arguments: [true, false]) func laPáginaDeUnÁlbum(_ isWhole: Bool) async throws {
        try await save(album("71", extra: ["trackCount": isWhole ? 4 : 500], next: isWhole ? nil : "/v1/catalog/es/albums/71/tracks?offset=4"), as: APIRequest<Page<Album>>.catalogAlbumPage(id: "71"))
        let info = try await infoOfPage(at: .album(id: "71", library: false))
        #expect(info.trackCount == (isWhole ? 4 : 500) && info.durationMs == (isWhole ? 400_000 : nil))
    }

    /// De una canción que ya no está, Apple solo da el identificador: no tiene fila, pero cuenta en el álbum.
    @Test func laPáginaDeUnÁlbumConUnaCanciónQueNoSeVe() async throws {
        try await save(album("71", extra: ["trackCount": 5], missing: 1), as: APIRequest<Page<Album>>.catalogAlbumPage(id: "71"))
        let info = try await infoOfPage(at: .album(id: "71", library: false))
        #expect(info.trackCount == 5 && info.durationMs == nil)
    }

    /// A un álbum de la biblioteca pueden faltarle canciones por leer. El primer fotograma de una playlist larga,
    /// en `LibraryPagesTests`.
    @Test func unÁlbumDeLaBibliotecaAMedias() throws {
        func isWhole(_ id: String) throws -> Bool? {
            let album = try #require(try store.library.album(id: id))
            let content = LibraryMapper.album(album, notes: nil, tracks: try store.library.tracks(ofAlbum: id))
            return if case .detail(let header, _, _) = content { header.hasAllTracks } else { nil }
        }
        #expect(try isWhole("l.1") == true)
        #expect(try isWhole("l.2") == false, "una de cinco")
    }

    /// Sin sesión no se sabe con qué tienda se guardó: queda lo de la biblioteca, sin fallar.
    @Test func sinSesión() async throws {
        let store = LocalStore.inMemory()
        let access = makeAccess(stub, store: store)
        let source = LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
        let target = card(.album(id: "70", library: false)), known = try #require(ItemInfo(target))
        #expect(await source.completeInfo(known, of: target) == known && stub.received.isEmpty)
    }

    // MARK: De qué se informa

    /// Lo que la fuente sabe completar es lo mismo que el panel sabe enseñar.
    @Test func deLoMismoQueElPanel() {
        let row = TrackRow(id: "5", title: "Faro", artist: "Ana")
        let targets: [LibraryTarget] = [
            .track(row, route: .home), card(.album(id: "1", library: true)), card(.playlist(id: "p", library: false)),
            .card(MediaCard(id: "5", title: "Faro", playable: .track(row))), .card(MediaCard(id: "v", title: "Faro", playable: .video(VideoItem(id: "v", title: "Faro")))),
            card(.artist(id: "9", library: false)), card(.station(id: "ra.1")), .card(MediaCard(id: "t", title: "Varias", playable: .tracks([row]))),
        ]
        #expect(targets.map { InfoMapper.subject(of: $0) != nil } == targets.map { ItemInfo($0) != nil })
        #expect(targets.count { InfoMapper.subject(of: $0) != nil } == 5)
    }
}
