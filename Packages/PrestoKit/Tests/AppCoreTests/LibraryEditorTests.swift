import Foundation
import LibrarySync
import LibraryTestSupport
import MusicAPI
import PrestoUI
@testable import Store
import Synchronization
import Testing
@testable import AppCore

// Todo contra servidores de mentira: ninguna de estas pruebas sale a la red.

/// Destino de las escrituras. Apunta cada petición y, si se le pide, la retiene o la hace fallar.
private final class FakeWrites: LibraryWriteTransport {
    struct State {
        var sent: [String] = []
        var failures: [any Error] = []
        var replies: [String: Data] = [:]
        var held = false
        var waiting: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    var sent: [String] { state.withLock { $0.sent } }
    /// La respuesta a las peticiones cuyo texto empiece así.
    func reply(_ prefix: String, _ json: String) { state.withLock { $0.replies[prefix] = Data(json.utf8) } }
    /// Las próximas peticiones fallan, por este orden.
    func fail(_ errors: any Error...) { state.withLock { $0.failures += errors } }
    func hold() { state.withLock { $0.held = true } }
    func release() {
        let waiting = state.withLock { state in
            state.held = false
            defer { state.waiting = [] }
            return state.waiting
        }
        waiting.forEach { $0.resume() }
    }

    private func answer(_ line: String) async throws -> Data {
        state.withLock { $0.sent.append(line) }
        await withCheckedContinuation { continuation in
            let resume = state.withLock { state in
                if state.held { state.waiting.append(continuation) }
                return !state.held
            }
            if resume { continuation.resume() }
        }
        return try state.withLock { state in
            if !state.failures.isEmpty { throw state.failures.removeFirst() }
            return state.replies.first { line.hasPrefix($0.key) }?.value ?? Data()
        }
    }

    func send<Response>(_ request: APIWriteRequest<Response>) async throws -> Data {
        let body = request.body.map { " " + String(decoding: $0, as: UTF8.self) } ?? ""
        return try await answer("\(request.method.rawValue) \(request.pathAndQuery.removingPercentEncoding!)\(body)")
    }

    func data<Response>(for request: APIRequest<Response>) async throws -> Data {
        try await answer("GET \(request.path)")
    }
}

/// Biblioteca ya sincronizada desde un Apple Music de mentira, con su editor.
@MainActor
private struct Fixture {
    let store: LocalStore
    let server: LibraryTestSupport.FakeAppleMusic
    let writes = FakeWrites()
    let service: LibraryService
    let editor: LibraryEditor
    let sync: LibrarySynchronizer

    var library: LibraryStore { store.library }

    init(
        _ content: LibraryTestSupport.FakeAppleMusic.Content = .small(songs: 6, albums: 2, artists: 2), isEnabled: Bool = true, onDisk: Bool = false,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) async throws {
        store = onDisk ? try LocalStore.temporary() : LocalStore.inMemory()
        server = LibraryTestSupport.FakeAppleMusic(content)
        service = LibraryService(store: store.library, transport: server, sleep: sleep)
        editor = LibraryEditor(library: service, transport: writes, editing: .fixed(isEnabled))
        sync = LibrarySynchronizer(library: store.library, transport: server)
        try await sync.sync()
        _ = server.takeRequests()
    }

    /// Lo que se ve de la biblioteca, para comparar.
    func snapshot() throws -> [String] {
        var lines = try library.songs().map { "canción \($0.id) \($0.title)" }
        lines += try library.albums().map { "álbum \($0.id) \($0.title)" }
        for case .playlist(let playlist) in try library.playlistTree() {
            lines.append("playlist \(playlist.id) \(playlist.name) \(playlist.trackCount ?? -1)")
            lines += try library.tracks(ofPlaylist: playlist.id).map { "  \($0.position) \($0.song.id)" }
        }
        lines += try library.songs().filter { try library.isFavorite(.song, .init(id: $0.id, catalogID: $0.catalogID)) }.map { "favorita \($0.id)" }
        return lines
    }

    func playlistIDs() throws -> [String] { try library.playlistTree().map(\.id) }
    func trackIDs(_ id: String) throws -> [String] { try library.tracks(ofPlaylist: id).map(\.song.id) }
}

private func catalogSong(_ number: String, title: String = "Del catálogo") -> LibrarySongRecord {
    LibrarySongRecord(
        id: "a.\(number)", title: title, artist: "Artista Nuevo", album: "Disco", catalogID: number,
        playParameters: LibraryPlayParameters(id: number, kind: "song", isLibrary: false, catalogID: number)
    )
}

private func track(_ number: String) -> LibraryEditor.Track {
    .init(song: catalogSong(number), reference: .init(id: number, type: .songs))
}

/// La primera canción de la biblioteca de mentira.
private let firstSong = "i.s1000000"
private let thirdSong = "i.s1000003"

@MainActor
@Suite("Editor de la biblioteca")
struct LibraryEditorTests {
    // MARK: Cambio inmediato y petición

    @Test func añadirSeVeAlVolverYSeEnvía() async throws {
        let fixture = try await Fixture()
        fixture.writes.hold()
        await fixture.editor.add(catalogSong("500"))
        #expect(try fixture.library.songs().count == 7)
        #expect(try fixture.library.membership(ofSong: .init(id: "500", catalogID: "500")) != nil)
        fixture.writes.release()
        await fixture.editor.idle()
        #expect(fixture.writes.sent == ["POST /v1/me/library?ids[songs]=500&representation=ids"])
        #expect(try fixture.library.songs().count == 7)
    }

    @Test func elIdentificadorQueDaAppleSustituyeAlProvisional() async throws {
        let fixture = try await Fixture()
        fixture.writes.reply("POST", #"{"data":[{"id":"i.nueva","type":"library-songs"}]}"#)
        await fixture.editor.add(catalogSong("500"))
        await fixture.editor.idle()
        #expect(try fixture.library.membership(ofSong: .init(id: "500", catalogID: "500"))?.id == "i.nueva")
        #expect(try fixture.library.songs().count == 7)
    }

    @Test func añadirUnÁlbumConSusCanciones() async throws {
        let fixture = try await Fixture()
        let album = LibraryAlbumRecord(id: "local.70", title: "Disco", artist: "Artista Nuevo", dateAdded: Date(), catalogID: "70")
        await fixture.editor.add(album, songs: [catalogSong("71"), catalogSong("72")])
        #expect(try fixture.library.recentlyAddedAlbums(limit: 1).first?.title == "Disco")
        #expect(try fixture.library.tracks(ofAlbum: "local.70").count == 2)
        #expect(LibraryMapper.card(try fixture.library.album(id: "local.70")!).route == .album(id: "70", library: false))
        await fixture.editor.idle()
        #expect(fixture.writes.sent == ["POST /v1/me/library?ids[albums]=70&representation=ids"])
    }

    @Test func quitarUnaCanciónYUnÁlbum() async throws {
        let fixture = try await Fixture()
        await fixture.editor.removeSong(.init(id: firstSong))
        #expect(try fixture.library.songs().count == 5)
        await fixture.editor.removeAlbum(.init(id: "l.a1"))
        #expect(try fixture.library.albums().map(\.id) == ["l.a0"])
        #expect(try fixture.library.songs().allSatisfy { $0.albumID == "l.a0" })
        await fixture.editor.idle()
        #expect(fixture.writes.sent == ["DELETE /v1/me/library/songs/\(firstSong)", "DELETE /v1/me/library/albums/l.a1"])
    }

    /// A quien usa VoiceOver se le dice cuando Apple lo ha aceptado, no al pulsar. Nada de esto se enseña: ya se ve.
    @Test func loQueSeHaceSeDiceAlConfirmarse() async throws {
        let fixture = try await Fixture()
        let notices = fixture.editor.notices(), name = try #require(try fixture.library.playlist(id: "p.1")?.name)
        // Apple no contesta hasta después de «aún nada»: si no, con el Mac ocupado a veces contestaba antes.
        fixture.writes.hold()
        await fixture.editor.add(catalogSong("500"))
        await fixture.editor.removeSong(.init(id: firstSong))
        await fixture.editor.addTracks([track("501")], toPlaylist: "p.1")
        await fixture.editor.removeTrack(track("501"), fromPlaylist: "p.1")
        await fixture.editor.renamePlaylist(id: "p.1", to: "Otra")
        fixture.editor.hub.send("aún nada")
        fixture.writes.release()
        await fixture.editor.idle()
        fixture.editor.hub.send("fin")
        let heard = await collect(notices) { $0.message == "fin" }
        #expect(heard.map(\.message) == ["aún nada"] + [
            LibraryNotice.libraryChanged(added: true), .libraryChanged(added: false), .playlistChanged(name, added: true), .playlistChanged(name, added: false), .playlistRenamed("Otra"),
        ].map(\.message) + ["fin"])
        #expect(heard.count { !$0.isSpokenOnly } == 2, "solo los dos de la prueba")
    }

    @Test func favoritas() async throws {
        let fixture = try await Fixture()
        let item = LibraryItemKey(id: firstSong, catalogID: "91000000")
        await fixture.editor.setFavorite(.song, item, true)
        #expect(try fixture.library.isFavorite(.song, item))
        await fixture.editor.setFavorite(.song, item, false)
        #expect(try !fixture.library.isFavorite(.song, item))
        await fixture.editor.setFavorite(.album, .init(id: "l.a0"), true)
        await fixture.editor.idle()
        #expect(fixture.writes.sent == [
            "POST /v1/me/favorites?ids[songs]=91000000", "DELETE /v1/me/favorites?ids[songs]=91000000",
            "POST /v1/me/favorites?ids[library-albums]=l.a0",
        ])
    }

    @Test func crearRenombrarYBorrarUnaPlaylist() async throws {
        let fixture = try await Fixture()
        fixture.writes.reply("POST /v1/me/library/playlists", #"{"data":[{"id":"p.real","type":"library-playlists","attributes":{"name":"Nueva","canEdit":true}}]}"#)
        fixture.writes.hold()
        await fixture.editor.createPlaylist(name: "  Nueva ", tracks: [track("500")])
        let local = try #require(try fixture.playlistIDs().first { $0.hasPrefix("local.") })
        #expect(try fixture.library.playlist(id: local)?.name == "Nueva")
        #expect(try fixture.trackIDs(local) == ["a.500"])
        // Órdenes sobre la playlist antes de que Apple la haya creado.
        await fixture.editor.renamePlaylist(id: local, to: "Renombrada")
        await fixture.editor.addTracks([track("501")], toPlaylist: local)
        #expect(try fixture.trackIDs(local) == ["a.500", "a.501"])
        fixture.writes.release()
        await fixture.editor.idle()
        #expect(fixture.writes.sent == [
            #"POST /v1/me/library/playlists {"attributes":{"isPublic":false,"name":"Nueva"},"relationships":{"tracks":{"data":[{"id":"500","type":"songs"}]}}}"#,
            #"PATCH /v1/me/library/playlists/p.real {"attributes":{"name":"Renombrada"}}"#,
            #"POST /v1/me/library/playlists/p.real/tracks?representation=resources {"data":[{"id":"501","type":"songs"}]}"#,
        ])
        // Quien tenga abierta la página con el identificador provisional la sigue viendo.
        #expect(try fixture.library.playlist(id: local)?.id == "p.real")
        #expect(try fixture.playlistIDs().filter { $0 == "p.real" }.count == 1)
        await fixture.editor.removePlaylist(.init(id: local))
        #expect(try !fixture.playlistIDs().contains("p.real"))
        await fixture.editor.idle()
        #expect(fixture.writes.sent.last == "DELETE /v1/me/library/playlists/p.real")
    }

    @Test func añadirYQuitarPistas() async throws {
        let fixture = try await Fixture()
        await fixture.editor.addTracks([track("500")], toPlaylist: "p.1")
        #expect(try fixture.trackIDs("p.1").last == "a.500")
        #expect(try fixture.library.songs().count == 6)
        let second = "i.s1000001"
        let saved = try #require(try fixture.library.song(id: second))
        let removed = LibraryEditor.Track(
            song: LibrarySongRecord(id: saved.id, title: saved.title, artist: saved.artist, catalogID: saved.catalogID),
            reference: .init(id: saved.id, type: .librarySongs)
        )
        await fixture.editor.removeTrack(removed, fromPlaylist: "p.1")
        #expect(try !fixture.trackIDs("p.1").contains(second))
        await fixture.editor.idle()
        #expect(fixture.writes.sent.last == "DELETE /v1/me/library/playlists/p.1/tracks?ids[library-songs]=\(second)&mode=all")
    }

    @Test func noQuitaUnaCanciónRepetidaPorqueSeIríanTodas() async throws {
        let fixture = try await Fixture()
        let notices = fixture.editor.notices()
        // «Corta» lleva la primera canción dos veces.
        let before = try fixture.trackIDs("p.1")
        await fixture.editor.removeTrack(.init(song: LibrarySongRecord(id: firstSong, title: "x", artist: "y"), reference: .init(id: firstSong, type: .librarySongs)), fromPlaylist: "p.1")
        await fixture.editor.idle()
        #expect(try fixture.trackIDs("p.1") == before)
        #expect(fixture.writes.sent.isEmpty)
        #expect(await collect(notices) { _ in true }.count == 1)
    }

    // MARK: Órdenes seguidas

    @Test func repetirUnaOrdenNoLaEnvíaDosVeces() async throws {
        let fixture = try await Fixture()
        for _ in 0..<3 { await fixture.editor.add(catalogSong("500")) }
        for _ in 0..<3 { await fixture.editor.removeSong(.init(id: firstSong)) }
        for _ in 0..<3 { await fixture.editor.setFavorite(.song, .init(id: thirdSong, catalogID: "91000003"), true) }
        await fixture.editor.idle()
        #expect(fixture.writes.sent.count == 3)
    }

    @Test func órdenesContradictoriasSalenEnOrdenYQuedaLaÚltima() async throws {
        let fixture = try await Fixture()
        fixture.writes.reply("POST /v1/me/library?", #"{"data":[{"id":"i.nueva","type":"library-songs"}]}"#)
        fixture.writes.hold()
        await fixture.editor.add(catalogSong("500"))
        await fixture.editor.removeSong(.init(id: "500", catalogID: "500"))
        await fixture.editor.add(catalogSong("500"))
        await fixture.editor.removeSong(.init(id: "500", catalogID: "500"))
        #expect(try fixture.library.songs().count == 6)
        fixture.writes.release()
        await fixture.editor.idle()
        #expect(fixture.writes.sent == [
            "POST /v1/me/library?ids[songs]=500&representation=ids", "DELETE /v1/me/library/songs/i.nueva",
            "POST /v1/me/library?ids[songs]=500&representation=ids", "DELETE /v1/me/library/songs/i.nueva",
        ])
        #expect(try fixture.library.songs().count == 6)
    }

    @Test func quitarAlgoReciénAñadidoSinIdentificadorLoPregunta() async throws {
        let fixture = try await Fixture()
        fixture.writes.reply("GET /v1/catalog", #"{"data":[{"id":"i.hallada","type":"library-songs"}]}"#)
        await fixture.editor.add(catalogSong("500"))
        await fixture.editor.removeSong(.init(id: "500", catalogID: "500"))
        await fixture.editor.idle()
        #expect(fixture.writes.sent == [
            "POST /v1/me/library?ids[songs]=500&representation=ids",
            "GET /v1/catalog/{storefront}/songs/500/library",
            "DELETE /v1/me/library/songs/i.hallada",
        ])
    }

    @Test func siAppleAúnNoLoEnseñaLaBajaSeDeshaceYSeAvisa() async throws {
        let fixture = try await Fixture()
        let notices = fixture.editor.notices()
        fixture.writes.reply("GET /v1/catalog", #"{"data":[]}"#)
        await fixture.editor.add(catalogSong("500"))
        await fixture.editor.removeSong(.init(id: "500", catalogID: "500"))
        await fixture.editor.idle()
        #expect(try fixture.library.songs().count == 7)
        #expect(await collect(notices) { _ in true }.first?.message.contains("aún no") == true || Locale.preferredLanguages.first?.hasPrefix("es") != true)
    }

    @Test func siFallaElAltaCaenLasQueDependíanDeElla() async throws {
        let fixture = try await Fixture()
        let before = try fixture.snapshot()
        fixture.writes.fail(URLError(.notConnectedToInternet))
        fixture.writes.hold()
        await fixture.editor.createPlaylist(name: "Nueva")
        let local = try #require(try fixture.playlistIDs().first { $0.hasPrefix("local.") })
        await fixture.editor.renamePlaylist(id: local, to: "Otra")
        await fixture.editor.addTracks([track("500")], toPlaylist: local)
        await fixture.editor.removeSong(.init(id: thirdSong))
        fixture.writes.release()
        await fixture.editor.idle()
        // La que no tenía que ver sigue adelante.
        #expect(fixture.writes.sent.count == 2)
        #expect(fixture.writes.sent.last == "DELETE /v1/me/library/songs/\(thirdSong)")
        #expect(try fixture.snapshot() == before.filter { !$0.contains("canción \(thirdSong) ") })
    }

    @Test func unFalloAMedioCaminoNoPisaLoQueVinoDespués() async throws {
        let fixture = try await Fixture()
        let item = LibraryItemKey(id: firstSong, catalogID: "91000000")
        fixture.writes.fail(MusicAPIError.http(status: 500, detail: nil))
        await fixture.editor.renamePlaylist(id: "p.1", to: "Falla")
        await fixture.editor.renamePlaylist(id: "p.1", to: "Vale")
        await fixture.editor.setFavorite(.song, item, true)
        await fixture.editor.idle()
        #expect(try fixture.library.playlist(id: "p.1")?.name == "Vale")
        #expect(try fixture.library.isFavorite(.song, item))
    }

    // MARK: Convivencia con la sincronización

    @Test func unaSincronizaciónConÓrdenesAMediasNoLasDeshace() async throws {
        let fixture = try await Fixture()
        fixture.writes.hold()
        await fixture.editor.removeSong(.init(id: firstSong))
        await fixture.editor.removeAlbum(.init(id: "l.a1"))
        await fixture.editor.add(catalogSong("500"))
        await fixture.editor.renamePlaylist(id: "p.1", to: "Cambiada")
        await fixture.editor.createPlaylist(name: "Recién hecha")
        await fixture.editor.addTracks([track("501")], toPlaylist: "p.1")
        let during = try fixture.snapshot()
        for mode in [LibrarySynchronizer.Mode.changes, .full] {
            try await fixture.sync.sync(mode)
            #expect(try fixture.snapshot() == during, "\(mode)")
        }
        try await fixture.sync.refreshPlaylist(id: "p.1", always: true)
        #expect(try fixture.snapshot() == during)
        fixture.writes.release()
        await fixture.editor.idle()
    }

    /// La orden llega cuando la sincronización ya ha pedido la lista, pero aún no la ha guardado.
    @Test(arguments: [false, true])
    func unaÓrdenEnMitadDeUnaSincronizaciónNoSePierde(sendsBeforeItEnds: Bool) async throws {
        let fixture = try await Fixture(.small(songs: 250))
        let editor = fixture.editor
        let writes = fixture.writes
        if !sendsBeforeItEnds { writes.hold() }
        fixture.server.intercept { request, _ in
            if request.hasPrefix("/v1/me/library/songs?"), request.contains("include=") && !request.contains("offset=") {
                await editor.removeSong(.init(id: firstSong))
                if sendsBeforeItEnds { await editor.idle() }
            }
            return nil
        }
        try await fixture.sync.sync(.full)
        #expect(try fixture.library.song(id: firstSong)?.isInLibrary != true)
        #expect(try fixture.library.songs().count == 249)
        writes.release()
        await editor.idle()
        #expect(writes.sent == ["DELETE /v1/me/library/songs/\(firstSong)"])
        #expect(try fixture.library.songs().count == 249)
    }

    @Test func siAppleNoDiceQuéPlaylistHaCreadoSeQuitaLaProvisional() async throws {
        let fixture = try await Fixture()
        let notices = fixture.editor.notices()
        let before = try fixture.playlistIDs()
        await fixture.editor.createPlaylist(name: "Nueva")
        await fixture.editor.idle()
        #expect(try fixture.playlistIDs() == before)
        #expect(fixture.writes.sent.count == 1)
        #expect(await collect(notices, turns: 10) { _ in false }.isEmpty)
    }

    /// Lo mismo con órdenes detrás: no se pueden mandar, porque no se sabe a qué playlist, y se dice.
    @Test func siAppleNoDiceQuéPlaylistHaCreadoLoQueVeníaDetrásNoSeEnvía() async throws {
        let fixture = try await Fixture()
        let notices = fixture.editor.notices()
        let before = try fixture.playlistIDs()
        fixture.writes.hold()
        await fixture.editor.createPlaylist(name: "Nueva")
        let local = try #require(try fixture.playlistIDs().first { $0.hasPrefix("local.") })
        await fixture.editor.renamePlaylist(id: local, to: "Otra")
        await fixture.editor.addTracks([track("500")], toPlaylist: local)
        fixture.writes.release()
        await fixture.editor.idle()
        #expect(fixture.writes.sent.count == 1 && fixture.writes.sent.first?.hasPrefix("POST /v1/me/library/playlists ") == true)
        #expect(try fixture.playlistIDs() == before && fixture.library.pendingEditCount == 0)
        #expect(await collect(notices, turns: 10) { _ in false }.map(\.message) == [Strings.text("edit.notYet")])
    }

    /// Una playlist recién creada no tiene aún identificador con el que marcarla: no se manda el provisional.
    @Test(arguments: [true, false])
    func laFavoritaDeUnaPlaylistSinConfirmarEsperaASuIdentificador(isAnswered: Bool) async throws {
        let fixture = try await Fixture()
        let notices = fixture.editor.notices()
        if isAnswered { fixture.writes.reply("POST /v1/me/library/playlists", #"{"data":[{"id":"p.real","type":"library-playlists"}]}"#) }
        fixture.writes.hold()
        await fixture.editor.createPlaylist(name: "Nueva")
        let local = try #require(try fixture.playlistIDs().first { $0.hasPrefix("local.") })
        await fixture.editor.setFavorite(.playlist, .init(id: local), true)
        #expect(try fixture.library.isFavorite(.playlist, .init(id: local)))
        fixture.writes.release()
        await fixture.editor.idle()
        #expect(!fixture.writes.sent.contains { $0.contains("local.") })
        #expect(fixture.library.pendingEditCount == 0)
        if isAnswered {
            #expect(fixture.writes.sent.last == "POST /v1/me/favorites?ids[library-playlists]=p.real")
            #expect(try fixture.library.isFavorite(.playlist, .init(id: "p.real")))
        } else {
            #expect(fixture.writes.sent.count == 1)
            #expect(try !fixture.library.isFavorite(.playlist, .init(id: local)))
            #expect(await collect(notices, turns: 10) { _ in false }.count == 1)
        }
    }

    @Test func loQueQuitaElUsuarioNoProvocaReleerLaBiblioteca() async throws {
        let fixture = try await Fixture(.small(songs: 250))
        // La comprobación de cuenta que se hace antes de escribir es una petición aparte.
        try await fixture.service.verifyAccount()
        _ = fixture.server.takeRequests()
        fixture.writes.hold()
        await fixture.editor.removeSong(.init(id: firstSong))
        try await fixture.sync.sync()
        // Las cuatro peticiones de siempre para comprobar.
        #expect(fixture.server.takeRequests().count == 4)
        fixture.writes.release()
        await fixture.editor.idle()
        fixture.server.change { $0.songs.removeAll { $0.id == firstSong } }
        try await fixture.sync.sync()
        #expect(fixture.server.takeRequests().count == 4)
        #expect(try fixture.library.songs().count == 249)
    }

    @Test func siFallaDespuésDeSincronizarQuedaLoDelServidor() async throws {
        let fixture = try await Fixture()
        fixture.writes.hold()
        fixture.writes.fail(URLError(.timedOut))
        await fixture.editor.renamePlaylist(id: "p.1", to: "Cambiada")
        fixture.server.change { $0.edit(playlist: "p.1", modified: "2") { $0.name = "Desde el teléfono" } }
        try await fixture.sync.sync()
        #expect(try fixture.library.playlist(id: "p.1")?.name == "Cambiada")
        fixture.writes.release()
        await fixture.editor.idle()
        #expect(try fixture.library.playlist(id: "p.1")?.name == "Desde el teléfono")
    }

    @Test func cuandoElServidorYaLoTieneNoSaleDosVeces() async throws {
        let fixture = try await Fixture()
        // El servidor de mentira numera el catálogo como «9» más los dígitos del identificador.
        let real = LibraryTestSupport.FakeAppleMusic.Content.song(500, album: 0, artist: 0, prefix: "r")
        let number = "91000500"
        await fixture.editor.add(catalogSong(number))
        await fixture.editor.addTracks([track(number)], toPlaylist: "p.1")
        await fixture.editor.idle()
        fixture.server.change {
            $0.songs.insert(real, at: 0)
            $0.edit(playlist: "p.1", modified: "2") { $0.tracks.append(real) }
        }
        try await fixture.sync.sync()
        #expect(try fixture.library.songs().filter { $0.catalogID == number }.map(\.id) == [real.id])
        #expect(try fixture.library.tracks(ofPlaylist: "p.1").filter { $0.song.catalogID == number }.count == 1)
    }

    @Test func siCambiaLaCuentaSeDescartaLoPendiente() async throws {
        let fixture = try await Fixture()
        fixture.writes.hold()
        await fixture.editor.removeSong(.init(id: firstSong))
        await fixture.editor.removeSong(.init(id: thirdSong))
        #expect(await eventually { fixture.writes.sent.count == 1 })
        try await fixture.library.useAccount("otra")
        fixture.writes.release()
        await fixture.editor.idle()
        #expect(fixture.writes.sent.count == 1)
        #expect(try fixture.library.songs().isEmpty)
    }

    /// La orden de la cuenta anterior falla cuando la nueva ya ha hecho algo.
    @Test(arguments: [URLError.Code.timedOut, .notConnectedToInternet])
    func elFalloDeLaCuentaAnteriorNoTocaLaNueva(code: URLError.Code) async throws {
        let fixture = try await Fixture()
        let notices = fixture.editor.notices()
        fixture.writes.hold()
        fixture.writes.fail(URLError(code))
        await fixture.editor.setFavorite(.song, .init(id: firstSong), true)
        #expect(await eventually { fixture.writes.sent.count == 1 })
        try await fixture.library.useAccount("otra")
        await fixture.editor.add(catalogSong("500"))
        fixture.writes.release()
        await fixture.editor.idle()
        #expect(try fixture.library.songs().map(\.catalogID) == ["500"])
        #expect(await collect(notices, turns: 10) { _ in false }.map(\.message) == [LibraryNotice.libraryChanged(added: true).message], "de la anterior, nada")
    }

    // MARK: Sin saber si Apple lo ha hecho

    @Test func soloEsDudosoLoQuePudoLlegar() {
        for error in [URLError(.timedOut), URLError(.networkConnectionLost), MusicAPIError.transport(URLError(.timedOut)), MusicAPIError.http(status: 503, detail: nil)] as [any Error] {
            #expect(LibraryEditor.mayHaveArrived(error), "\(error)")
        }
        for error in [
            URLError(.notConnectedToInternet), MusicAPIError.transport(URLError(.cannotFindHost)), MusicAPIError.http(status: 400, detail: nil),
            MusicAPIError.unauthorized(.userToken, nil), MusicAPIError.rateLimited(retryAfter: 1), CancellationError(),
        ] as [any Error] {
            #expect(!LibraryEditor.mayHaveArrived(error), "\(error)")
        }
    }

    /// Apple crea la playlist, pero la respuesta no llega. Se avisa de que puede estar hecho y se vuelve a
    /// mirar: enseguida, y otra vez al rato, porque sus listas tardan en enterarse.
    @Test func unaPlaylistCreadaSinRespuestaApareceSola() async throws {
        let later = Gate()
        let waited = Mutex<[Duration]>([])
        let fixture = try await Fixture(sleep: { duration in
            waited.withLock { $0.append(duration) }
            await later.wait()
        })
        let notices = fixture.editor.notices()
        fixture.service.start()
        defer { fixture.service.stop() }
        #expect(await eventually { @MainActor in fixture.service.lastSync?.outcome == .finished })
        _ = fixture.server.takeRequests()
        fixture.writes.fail(MusicAPIError.transport(URLError(.timedOut)))
        await fixture.editor.createPlaylist(name: "Nueva")
        await fixture.editor.idle()
        #expect(await collect(notices) { _ in true }.map(\.message) == [Strings.text("edit.unconfirmed")])
        // La primera comprobación, sin esperar a la vuelta de los cinco minutos: aún no está.
        #expect(await eventually { fixture.server.requestCount >= 4 && waited.withLock { $0 } == [.seconds(20)] })
        #expect(try !fixture.library.playlistTree().contains { $0.name == "Nueva" })
        fixture.server.change { $0.playlists.append(.init(id: "p.nueva", name: "Nueva", modified: "1", tracks: [])) }
        later.open()
        #expect(await eventually { @MainActor in (try? fixture.library.playlist(id: "p.nueva"))??.name == "Nueva" })
    }

    // MARK: La base local no se deja escribir

    /// El disco está lleno justo al deshacer: el cambio que Apple ha rechazado no se queda para siempre.
    @Test(arguments: [true, false])
    func loQueNoSePuedeGuardarSeRepite(isRejected: Bool) async throws {
        let fixture = try await Fixture()
        fixture.writes.hold()
        if isRejected { fixture.writes.fail(MusicAPIError.http(status: 400, detail: nil)) }
        fixture.writes.reply("POST", #"{"data":[{"id":"i.nueva","type":"library-songs"}]}"#)
        await fixture.editor.add(catalogSong("500"))
        #expect(await eventually { fixture.writes.sent.count == 1 })
        try fixture.store.connection.write { try $0.execute(sql: "CREATE TRIGGER lleno BEFORE DELETE ON librarySong BEGIN SELECT RAISE(ABORT, 'disco lleno'); END") }
        fixture.writes.release()
        await fixture.editor.idle()
        func member() throws -> String? { try fixture.library.membership(ofSong: .init(id: "500", catalogID: "500"))?.id }
        #expect(try member() == "a.500" && fixture.library.pendingEditCount == 1)
        try fixture.store.connection.write { try $0.execute(sql: "DROP TRIGGER lleno") }
        // La siguiente vuelta de la sincronización lo arregla antes de nada.
        try await fixture.service.sync()
        #expect(try member() == (isRejected ? nil : "i.nueva"))
        #expect(fixture.library.pendingEditCount == 0)
    }

    // MARK: Desactivado

    @Test func desactivadoNoEnvíaNadaNiTocaLaBase() async throws {
        let fixture = try await Fixture(isEnabled: false)
        let before = try fixture.snapshot()
        let item = LibraryItemKey(id: firstSong, catalogID: "91000000")
        await fixture.editor.add(catalogSong("500"))
        await fixture.editor.add(LibraryAlbumRecord(id: "local.70", title: "D", artist: "A", catalogID: "70"), songs: [])
        await fixture.editor.add(LibraryPlaylistRecord(id: "local.pl.1", name: "P", catalogID: "pl.1"))
        await fixture.editor.removeSong(item)
        await fixture.editor.removeAlbum(.init(id: "l.a0"))
        await fixture.editor.removePlaylist(.init(id: "p.1"))
        await fixture.editor.setFavorite(.song, item, true)
        await fixture.editor.createPlaylist(name: "Nueva")
        await fixture.editor.renamePlaylist(id: "p.1", to: "Otra")
        await fixture.editor.addTracks([track("500")], toPlaylist: "p.1")
        await fixture.editor.removeTrack(.init(song: LibrarySongRecord(id: thirdSong, title: "x", artist: "y"), reference: .init(id: thirdSong, type: .librarySongs)), fromPlaylist: "p.2")
        await fixture.editor.idle()
        #expect(fixture.writes.sent.isEmpty)
        #expect(fixture.server.takeRequests().isEmpty)
        #expect(try fixture.snapshot() == before)
        #expect(fixture.library.pendingEditCount == 0)
    }

    /// Quien enseña si algo está en la biblioteca lo vuelve a mirar con cada orden, y cuando se deshace.
    @Test func cadaCambioDeLaBibliotecaSeNota() async throws {
        let fixture = try await Fixture()
        fixture.writes.fail(MusicAPIError.http(status: 500, detail: nil))
        let album = LibraryAlbumRecord(id: "local.70", title: "D", artist: "A", catalogID: "70"), key = LibraryItemKey(id: "70", catalogID: "70")
        let start = fixture.editor.revision.value
        await fixture.editor.add(album, songs: [catalogSong("500")])
        let added = fixture.editor.revision.value
        #expect(try added > start && fixture.library.membership(ofAlbum: key) != nil)
        await fixture.editor.idle()
        #expect(try fixture.editor.revision.value > added && fixture.library.membership(ofAlbum: key) == nil)
    }

#if !PRESTO_PUBLICA
    @Test func laEdicionVieneEncendidaYUnCeroLaApaga() {
        for environment in [[:], ["PRESTO_ALLOW_LIBRARY_WRITES": "1"], ["PRESTO_ALLOW_LIBRARY_WRITES": ""], ["PRESTO_ROUTE": "home", "PRESTO_DEBUG_PANEL": "1"]] {
            #expect(LibraryEditor.writesAllowed(environment))
        }
        #expect(!LibraryEditor.writesAllowed(["PRESTO_ALLOW_LIBRARY_WRITES": "0"]))
    }

    /// Las variables que la app lee y que no la ponen a trabajar sola: ajustes, y opciones de un modo que ya
    /// se cuenta por el suyo.
    private static let otherVariables: Set<String> = [
        "PRESTO_ALLOW_LIBRARY_WRITES", "PRESTO_ANIMATED_ARTWORK", "PRESTO_API_PROBE_DRY", "PRESTO_API_PROBE_GET", "PRESTO_API_PROBE_ONLY", "PRESTO_API_PROBE_RESUME", "PRESTO_APPEARANCE", "PRESTO_BODY_COUNT", "PRESTO_CONCERTS_ZONE", "PRESTO_DATA_DIR", "PRESTO_DEBUG_PANEL",
        "PRESTO_FLAT_GLASS", "PRESTO_MOTION_BRAKE", "PRESTO_MOTION_MAXIMUM", "PRESTO_NETWORK_LOG", "PRESTO_PLAYER_PANEL", "PRESTO_ROUTE",
        "PRESTO_ACTIVE", "PRESTO_PAGE_FIND", "PRESTO_PAGE_SELECT", "PRESTO_PAGE_SORT",
        "PRESTO_EDIT_CHECK_DRY", "PRESTO_EDIT_CHECK_LASTING", "PRESTO_EDIT_CHECK_REPAIR", "PRESTO_EDIT_CHECK_RESUME", "PRESTO_LYRICS_IDS", "PRESTO_QUEUE_LIBRARY", "PRESTO_QUEUE_PERIOD", "PRESTO_QUEUE_SONGS", "PRESTO_QUEUE_STALL", "PRESTO_QUEUE_STEPS", "PRESTO_QUEUE_THREADS", "PRESTO_MOTION_PLAY", "PRESTO_MOTION_SAMPLES",
        "PRESTO_COLD_PLAYER", "PRESTO_NEW_QUEUES", "PRESTO_MOTION_SWITCH", "PRESTO_MOTION_WAIT", "PRESTO_PLAYBACK_LYRICS", "PRESTO_PLAYBACK_PREPARE", "PRESTO_PLAY_WAITS", "PRESTO_PROFILE_METRICS",
        "PRESTO_SNAPSHOT_PHASE", "PRESTO_SNAPSHOT_SIZE", "PRESTO_UPDATE_REOPEN", "PRESTO_VIDEO_ID",
    ]

    /// Todas las variables `PRESTO_…` que aparecen en el código de la app, sin contar `UIPreview` ni
    /// `EngineProbe`, que son otros programas.
    private static func variablesInTheCode() throws -> Set<String> {
        let package = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = package.appending(path: "Sources")
        let modules = try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil).filter { !["UIPreview", "EngineProbe"].contains($0.lastPathComponent) }
        var names: Set<String> = []
        for folder in modules + [package.appending(path: "../../App")] {
            for case let file as URL in FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) ?? .init() where file.pathExtension == "swift" {
                // Entre comillas: así se leen. En los comentarios van con acentos graves.
                for match in try String(contentsOf: file, encoding: .utf8).matches(of: /"(PRESTO_[A-Z_]+)"/) { names.insert(String(match.1)) }
            }
        }
        return names
    }

    /// Lo que la app se pone a hacer sola con ese entorno: las opciones de arranque que dejan de ser `nil`.
    @MainActor private static func tasks(_ environment: [String: String]) -> [String] {
        Mirror(reflecting: LaunchOptions(environment: environment)).children.compactMap { child in
            let value = Mirror(reflecting: child.value)
            return child.label != "route" && value.displayStyle == .optional && !value.children.isEmpty ? child.label : nil
        }
    }

    /// Los modos no se copian de `unattendedModes`: se buscan en el código. Lo que no esté apuntado arriba
    /// como otra cosa se da por un modo automático, y tiene que apagar la edición.
    @Test func enTodosLosModosAutomáticosVieneApagadaSalvoQueSePida() throws {
        let variables = try Self.variablesInTheCode()
        #expect(Self.otherVariables.isSubset(of: variables), "ya no se lee: \(Self.otherVariables.subtracting(variables))")
        let modes = variables.subtracting(Self.otherVariables)
        for mode in modes.sorted() {
            #expect(!LibraryEditor.writesAllowed([mode: "/tmp/salida"]), "\(mode)")
            #expect(!LibraryEditor.writesAllowed([mode: "/tmp/salida", "PRESTO_ALLOW_LIBRARY_WRITES": "0"]), "\(mode)")
            #expect(LibraryEditor.writesAllowed([mode: "/tmp/salida", "PRESTO_ALLOW_LIBRARY_WRITES": "1"]), "\(mode)")
            // Vacía no cuenta: los guiones la pasan así cuando no la usan.
            #expect(LibraryEditor.writesAllowed([mode: ""]), "\(mode)")
        }
        // Y ninguna de las otras arranca nada por su cuenta: la lista de arriba no puede esconder un modo.
        for name in Self.otherVariables { #expect(Self.tasks([name: "/tmp/salida"]).isEmpty, "\(name)") }
        // La búsqueda encuentra de verdad los que arrancan algo: uno por cada opción de arranque.
        let launching = modes.filter { !Self.tasks([$0: "/tmp/salida"]).isEmpty }
        #expect(launching == ["PRESTO_SNAPSHOT", "PRESTO_MEASURE", "PRESTO_PLAYBACK_CHECK", "PRESTO_EDIT_CHECK", "PRESTO_API_PROBE", "PRESTO_MOTION_CHECK", "PRESTO_VIDEO_CHECK", "PRESTO_QUEUE_CHECK", "PRESTO_UPDATE_CHECK"])
        #expect(modes.subtracting(launching) == ["PRESTO_PROFILE", "PRESTO_SELFTEST"])
    }
#endif

    // MARK: Cuánto tarda

    /// Añadir un álbum desde su tarjeta, sin haber abierto su página: no se conocen sus canciones.
    @Test func unÁlbumAñadidoSinSusCancionesSigueALaVistaAlConfirmarse() async throws {
        let fixture = try await Fixture()
        fixture.writes.reply("POST", #"{"data":[{"id":"l.nuevo","type":"library-albums"}]}"#)
        fixture.writes.hold()
        await fixture.editor.add(LibraryAlbumRecord(id: "local.70", title: "Disco", artist: "Artista Nuevo", dateAdded: Date(), catalogID: "70"), songs: [])
        #expect(try fixture.library.albums().map(\.id).contains("local.70"))
        fixture.writes.release()
        await fixture.editor.idle()
        #expect(try fixture.library.albums().map(\.id).contains("l.nuevo"))
        #expect(try fixture.library.membership(ofAlbum: .init(id: "70", catalogID: "70"))?.id == "l.nuevo")
        // Una sincronización que aún no sabe nada de él no lo quita ni lo esconde.
        _ = try await fixture.sync.sync()
        #expect(try fixture.library.membership(ofAlbum: .init(id: "70", catalogID: "70"))?.id == "l.nuevo")
    }

    /// Al cerrar la app se espera a lo que se acaba de pedir, pero no para siempre.
    @Test func alCerrarSeEsperaUnPocoALoQueFaltaPorEnviar() async throws {
        let fixture = try await Fixture()
        #expect(!fixture.editor.isBusy)
        fixture.editor.submit { await $0.removeSong(.init(id: firstSong)) }
        #expect(fixture.editor.isBusy)
        await fixture.editor.idle(atMost: .seconds(30))
        #expect(!fixture.editor.isBusy && fixture.writes.sent == ["DELETE /v1/me/library/songs/\(firstSong)"])
        fixture.writes.hold()
        fixture.editor.submit { await $0.removeSong(.init(id: thirdSong)) }
        await fixture.editor.idle(atMost: .milliseconds(50))
        #expect(fixture.editor.isBusy, "no se queda esperando a Apple")
        fixture.writes.release()
        await fixture.editor.idle()
    }

    /// Con una biblioteca del tamaño de la real y la base en disco. El tiempo es lo que tarda en poder verse el
    /// cambio: el hilo principal no lo espera.
    @Test func elCambioLocalCabeDeSobraEnUnFotograma() async throws {
        let fixture = try await Fixture(.realSize, onDisk: true)
        fixture.writes.hold()
        var measured: [(String, Double)] = []
        func measure(_ name: String, _ body: () async -> Void) async {
            let elapsed = await ContinuousClock().measure(body)
            measured.append((name, Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000))
        }
        let album = LibraryAlbumRecord(id: "local.70", title: "Disco", artist: "Artista", dateAdded: Date(), catalogID: "70")
        let big = "p.100", medium = "p.101"
        let last = try #require(try fixture.library.tracks(ofPlaylist: medium).first { try fixture.library.copies(of: .init(id: $0.song.id), inPlaylist: medium) == 1 }?.song)
        let removed = LibraryEditor.Track(song: LibrarySongRecord(id: last.id, title: last.title, artist: last.artist), reference: .init(id: last.id, type: .librarySongs))

        await measure("añadir canción") { await fixture.editor.add(catalogSong("500")) }
        await measure("añadir álbum (12 canciones)") { await fixture.editor.add(album, songs: (0..<12).map { catalogSong("\(700 + $0)") }) }
        await measure("quitar canción") { await fixture.editor.removeSong(.init(id: firstSong)) }
        await measure("quitar álbum") { await fixture.editor.removeAlbum(.init(id: "l.a5")) }
        await measure("favorita") { await fixture.editor.setFavorite(.song, .init(id: thirdSong), true) }
        await measure("crear playlist") { await fixture.editor.createPlaylist(name: "Nueva", tracks: [track("501")]) }
        await measure("renombrar playlist") { await fixture.editor.renamePlaylist(id: big, to: "Otro nombre") }
        await measure("añadir pista (playlist de 2.850)") { await fixture.editor.addTracks([track("502")], toPlaylist: big) }
        await measure("quitar pista (de 500, por el principio)") { await fixture.editor.removeTrack(removed, fromPlaylist: medium) }
        await measure("borrar playlist (2.853 pistas)") { await fixture.editor.removePlaylist(.init(id: big)) }
        print("Cambio local, ms:", measured.map { "\($0.0) \((($0.1) * 100).rounded() / 100)" }.joined(separator: "; "))
        #expect(measured.count == 10)
        // Con las demás pruebas a la vez, casi todo es esperar turno: el límite solo caza un desastre. Sola, unos 30 ms como mucho.
        #expect(measured.map(\.1).sorted()[5] < 2_000)
        fixture.writes.release()
        await fixture.editor.idle()
    }
}
