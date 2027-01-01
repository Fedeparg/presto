import Foundation
import LibrarySync
import LibraryTestSupport
import MusicAPI
import PrestoUI
@testable import Store
import Synchronization
import Testing
@testable import AppCore

// Fijados, carpetas y orden de las canciones, contra una cuenta de mentira que se comporta como se vio la de verdad
// (`docs/API-SIN-DOCUMENTAR.md`): borrar lo que no existe da 500, una carpeta vacía da 404 y los fijados se mueven
// con su código.

private final class FakeAccount: LibraryWriteTransport {
    struct State {
        var pins: [String] = []
        var log: [String] = []
        /// Lo que contesta a las peticiones que empiecen así, y si antes la hace.
        var failures: [(prefix: String, error: any Error, isDone: Bool)] = []
        var folders = 0
        /// Lo que pasa después de cada escritura, además de lo pedido.
        var afterWrite: (@Sendable (String) -> Void)?
        /// La cuenta como estaba antes: es lo que sigue enseñando mientras no se entera de lo que ha guardado.
        var late: LibraryTestSupport.FakeAppleMusic?
    }

    let server: LibraryTestSupport.FakeAppleMusic
    private let state = Mutex(State())
    static let unableToDelete = MusicAPIError.http(status: 500, detail: nil)

    init(_ server: LibraryTestSupport.FakeAppleMusic) { self.server = server }

    var pins: [String] {
        get { state.withLock { $0.pins } }
        set { state.withLock { $0.pins = newValue } }
    }
    var log: [String] { state.withLock { $0.log } }
    var writes: [String] { log.filter { !$0.hasPrefix("GET") } }
    func fail(_ prefix: String, _ error: any Error, isDone: Bool = false) { state.withLock { $0.failures.append((prefix, error, isDone)) } }
    /// Desde ahora, y hasta que se diga otra cosa, las listas salen como están ahora.
    func isLate(_ isLate: Bool) { state.withLock { $0.late = isLate ? LibraryTestSupport.FakeAppleMusic(server.content) : nil } }
    func afterWrite(_ body: @escaping @Sendable (String) -> Void) { state.withLock { $0.afterWrite = body } }

    private func failure(_ line: String) -> (error: any Error, isDone: Bool)? {
        state.withLock { state in
            state.log.append(line)
            guard let index = state.failures.firstIndex(where: { line.hasPrefix($0.prefix) }) else { return nil }
            let failure = state.failures.remove(at: index)
            return (failure.error, failure.isDone)
        }
    }

    private static let library = "/v1/me/library/"

    func send<Response>(_ request: APIWriteRequest<Response>) async throws -> Data {
        let path = String(request.pathAndQuery.removingPercentEncoding!.dropFirst(Self.library.count))
        let line = "\(request.method.rawValue) \(path)"
        let failure = failure(line)
        if let failure, !failure.isDone { throw failure.error }
        let reply = try apply(request.method.rawValue, path, request.body)
        state.withLock { $0.afterWrite }?(line)
        if let failure { throw failure.error }
        return reply
    }

    private func apply(_ method: String, _ path: String, _ body: Data?) throws -> Data {
        let url = URLComponents(string: path.replacing("[", with: "%5B").replacing("]", with: "%5D"))!
        let parts = url.path.split(separator: "/").map(String.init), query = url.queryItems ?? []
        let json = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let ids = (json["data"] as? [[String: String]] ?? []).compactMap { $0["id"] }
        let name = (json["attributes"] as? [String: Any])?["name"] as? String
        switch (method, parts[0], parts.count) {
        case ("POST", "pins", 2):
            guard let after = query.first(where: { $0.name == "after" })?.value else {
                pins.append(parts[1])
                break
            }
            guard after == "top" || pins.contains(where: { "sitio-\($0)" == after }) else {
                throw MusicAPIError.http(status: 500, detail: nil)
            }
            pins.removeAll { $0 == parts[1] }
            pins.insert(parts[1], at: (pins.firstIndex { "sitio-\($0)" == after } ?? -1) + 1)
        case ("DELETE", "pins", 2):
            guard pins.contains(parts[1]) else { throw Self.unableToDelete }
            pins.removeAll { $0 == parts[1] }
        case ("POST", "playlist-folders", 1):
            let id = "p.f\(state.withLock { state in state.folders += 1; return state.folders })"
            let parent = (((json["relationships"] as? [String: Any])?["parent"] as? [String: Any])?["data"] as? [[String: String]])?.first?["id"]
            server.change { $0.put(.folder(id, name!), in: parent ?? PlaylistFolder.rootID) }
            return Data(#"{"data":[{"id":"\#(id)","type":"library-playlist-folders","attributes":{"name":"\#(name!)","canEdit":false}}]}"#.utf8)
        case ("PATCH", "playlist-folders", 2):
            server.change { content in
                for (folder, nodes) in content.folders { content.folders[folder] = nodes.map { $0.id == parts[1] ? .folder(parts[1], name!) : $0 } }
            }
        case ("PUT", _, 3) where parts[2] == "parent":
            server.change { content in
                guard let node = content.folders.values.joined().first(where: { $0.id == parts[1] }) else { return }
                content.put(node, in: ids[0])
            }
        case ("PUT", "playlists", 3):
            server.change { content in
                content.edit(playlist: parts[1]) { playlist in
                    var pool = playlist.tracks
                    playlist.tracks = ids.map { id in pool.remove(at: pool.firstIndex { $0.id == id }!) }
                }
            }
        case ("POST", "playlists", 3):
            server.change { content in
                let songs = ids.compactMap { id in content.songs.first { $0.id == id } }
                content.edit(playlist: parts[1]) { $0.tracks += songs }
            }
        case ("DELETE", "playlists", 3):
            server.change { content in
                content.edit(playlist: parts[1]) { playlist in playlist.tracks.removeAll { track in query.contains { $0.value == track.id } } }
            }
        case ("DELETE", _, 2):
            guard exists(parts[0], parts[1]) else { throw Self.unableToDelete }
            server.change { $0.remove(parts[1]) }
        default: break
        }
        return Data()
    }

    private func exists(_ type: String, _ id: String) -> Bool {
        let content = server.content
        return switch type {
        case "songs": content.songs.contains { $0.id == id }
        case "albums": content.albums.contains { $0.id == id }
        case "playlists": content.playlists.contains { $0.id == id }
        default: content.folders.values.joined().contains { $0.id == id }
        }
    }

    func data<Response>(for request: APIRequest<Response>) async throws -> Data {
        let path = String(request.path.dropFirst(Self.library.count))
        if let failure = failure("GET \(path)") { throw failure.error }
        let parts = path.split(separator: "/").map(String.init)
        if path == "pins" {
            return try JSONSerialization.data(withJSONObject: ["data": pins.map { ["id": $0, "type": "library-albums", "meta": ["libraryPin": ["positionUUID": "sitio-\($0)"]]] }])
        }
        guard parts.count == 2 else { return try await (state.withLock { $0.late } ?? server).data(for: request) }
        if exists(parts[0], parts[1]) { return Data(#"{"data":[{"id":"\#(parts[1])","attributes":{"name":"Sigue"}}]}"#.utf8) }
        // Una playlist o una carpeta borradas contestan 200 sin nombre.
        if parts[0].hasPrefix("playlist") { return Data(#"{"data":[{"id":"\#(parts[1])","attributes":{"canEdit":false}}]}"#.utf8) }
        throw MusicAPIError.http(status: 404, detail: nil)
    }
}

extension LibraryTestSupport.FakeAppleMusic.Node {
    fileprivate var id: String {
        switch self {
        case .playlist(let id), .folder(let id, _): id
        }
    }
}

extension LibraryTestSupport.FakeAppleMusic.Content {
    /// Las vacías no salen: así contestan 404, como en Apple.
    fileprivate mutating func put(_ node: LibraryTestSupport.FakeAppleMusic.Node, in folder: String) {
        for (key, nodes) in folders { folders[key] = nodes.filter { $0.id != node.id } }
        folders[folder, default: []].append(node)
        folders = folders.filter { !$1.isEmpty }
    }

    fileprivate mutating func remove(_ id: String) {
        songs.removeAll { $0.id == id }
        albums.removeAll { $0.id == id }
        playlists.removeAll { $0.id == id }
        for (key, nodes) in folders { folders[key] = nodes.filter { $0.id != id } }
        folders = folders.filter { !$1.isEmpty }
    }
}

@MainActor
private struct Fixture {
    let store = LocalStore.inMemory()
    let server: LibraryTestSupport.FakeAppleMusic
    let account: FakeAccount
    let service: LibraryService
    let editor: LibraryEditor
    let sync: LibrarySynchronizer
    let waited = Waits(), clock = Clock()

    final class Clock: Sendable {
        private let date = Mutex(Date())
        var now: Date { date.withLock { $0 } }
        func advance(_ seconds: TimeInterval) { date.withLock { $0 += seconds } }
    }

    final class Waits: Sendable {
        private let all = Mutex<[Duration]>([])
        private let body = Mutex<(@Sendable (Int) -> Void)?>(nil)
        var durations: [Duration] { all.withLock { $0 } }
        /// Lo que pasa en la cuenta durante cada espera.
        func during(_ change: @escaping @Sendable (Int) -> Void) { body.withLock { $0 = change } }
        func add(_ duration: Duration) {
            let count = all.withLock { $0.append(duration); return $0.count }
            body.withLock { $0 }?(count)
        }
    }

    var library: LibraryStore { store.library }

    init(isEnabled: Bool = true, _ change: (inout LibraryTestSupport.FakeAppleMusic.Content) -> Void = { _ in }) async throws {
        var content = LibraryTestSupport.FakeAppleMusic.Content.small(songs: 6, albums: 2, artists: 2)
        content.folders = [PlaylistFolder.rootID: [.folder("p.viajes", "Viajes"), .playlist("p.1"), .playlist("p.2"), .folder("p.vacia", "Vacía")], "p.viajes": [.playlist("p.3")]]
        change(&content)
        server = LibraryTestSupport.FakeAppleMusic(content)
        account = FakeAccount(server)
        service = LibraryService(store: store.library, transport: server)
        editor = LibraryEditor(library: service, transport: account, editing: .fixed(isEnabled), now: { [clock] in clock.now }, sleep: { [waited] in waited.add($0) })
        sync = LibrarySynchronizer(library: store.library, transport: server)
        try await sync.sync()
        _ = server.takeRequests()
        // Lo que hace la página con los fijados.
        let pins = [String](["l.a0", "p.1", firstSong])
        account.pins = pins
        editor.pinned = { [account, library = store.library] in library.withPinEdits(account.pins.map(LibraryPinPlace.init), id: \.id) { LibraryPinPlace(id: $0.id) }.map(\.id) }
    }

    func tree() throws -> String { Self.text(try library.playlistTree()) }
    func tracks(_ id: String) throws -> [String] { try library.tracks(ofPlaylist: id).map { String($0.song.id.suffix(1)) } }
    /// Mueve canciones de «Corta» viéndola como está aquí.
    func move(_ places: IndexSet, to destination: Int) async throws {
        await editor.moveTracks(at: places, to: destination, of: try library.tracks(ofPlaylist: "p.1").map(\.song.id), inPlaylist: "p.1")
    }
    /// Cambia el orden de «Corta» en otro dispositivo.
    func reorderElsewhere(_ places: [Int]) {
        server.change { $0.edit(playlist: "p.1") { playlist in playlist.tracks = places.map { [tracks = playlist.tracks] in tracks[$0] } } }
    }
    func remoteTracks(_ id: String) -> [String] { server.content.playlists.first { $0.id == id }!.tracks.map { String($0.id.suffix(1)) } }
    func remoteFolder(_ id: String) -> [String] { (server.content.folders[id] ?? []).map(\.id) }

    private static func text(_ nodes: [LibraryPlaylistNode]) -> String {
        nodes.map { node in
            guard case .folder(_, let name, let children) = node else { return node.id }
            return "\(name)(\(text(children)))"
        }.joined(separator: " ")
    }
}

private struct LibraryPinPlace: Equatable { var id: String }

private let firstSong = "i.s1000000"
/// Una canción que solo está en una playlist, como la llama Apple.
private let outsider = "a.1500000004"

extension LibraryTestSupport.FakeAppleMusic.Content {
    fileprivate mutating func addOutsider(toPlaylist id: String, isVideo: Bool = false) {
        var song = Self.song(0, album: 900, artist: 900)
        song.id = isVideo ? "i.v1500000004" : outsider
        song.isVideo = isVideo
        edit(playlist: id) { $0.tracks.append(song) }
    }
}

@MainActor
@Suite("Organizar la biblioteca")
struct LibraryOrganizingTests {
    /// Todos los avisos que se han enseñado hasta ahora. Con `spoken`, los que solo se dicen.
    private func messages(_ notices: AsyncStream<LibraryNotice>, _ fixture: Fixture, spoken: Bool = false) async -> [String] {
        fixture.editor.hub.send("fin")
        return await collect(notices) { $0.message == "fin" }.dropLast().filter { $0.isSpokenOnly == spoken }.map(\.message)
    }
    private func texts(_ keys: String...) -> [String] { keys.map { Strings.text($0) } }

    private func album(_ id: String) -> LibraryTarget { .card(MediaCard(id: id, title: id, route: .album(id: id, library: true))) }
    private func playlist(_ id: String) -> LibraryTarget { .card(MediaCard(id: id, title: id, route: .playlist(id: id, library: true))) }

    // MARK: 1. Fijados

    @Test func fijarDesfijarYMover() async throws {
        let fixture = try await Fixture(), editor = fixture.editor
        #expect(editor.menu(for: album("l.a1"))?.pin == .canPin)
        await editor.perform(.pin, on: album("l.a1"), content: nil)
        // Se ve antes de que conteste Apple.
        #expect(editor.pinned() == ["l.a0", "p.1", firstSong, "l.a1"])
        #expect(editor.menu(for: album("l.a1"))?.pin == .pinned(moves: .up))
        #expect(editor.menu(for: album("l.a0"))?.pin == .pinned(moves: .down))
        #expect(editor.menu(for: playlist("p.1"))?.pin == .pinned(moves: [.up, .down]))
        await editor.perform(.movePin(.up), on: album("l.a1"), content: nil)
        await editor.perform(.unpin, on: album("l.a0"), content: nil)
        #expect(editor.pinned() == ["p.1", "l.a1", firstSong])
        await editor.perform(.movePin(.up), on: album("l.a1"), content: nil)
        await editor.perform(.movePin(.down), on: playlist("p.1"), content: nil)
        #expect(editor.pinned() == ["l.a1", firstSong, "p.1"])
        await editor.idle()
        #expect(fixture.account.pins == ["l.a1", firstSong, "p.1"])
        // Se mueve con el código de sitio, que se pregunta cada vez, y no con el identificador.
        #expect(fixture.account.log.first == "POST pins/l.a1")
        #expect(fixture.account.writes[1...] == ["POST pins/l.a1?after=sitio-p.1", "DELETE pins/l.a0", "POST pins/l.a1?after=top", "POST pins/p.1?after=sitio-\(firstSong)"])
        #expect(fixture.account.log.count { $0 == "GET pins" } == 3)
    }

    /// Como las demás órdenes: VoiceOver lo dice cuando Apple lo acepta, y de lo que rechaza no se dice que se ha hecho.
    @Test func loQueSeOrganizaSeDiceAlConfirmarse() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        fixture.account.fail("DELETE pins", MusicAPIError.http(status: 403, detail: nil))
        await fixture.editor.perform(.pin, on: album("l.a1"), content: nil)
        await fixture.editor.perform(.movePin(.up), on: album("l.a1"), content: nil)
        await fixture.editor.perform(.unpin, on: album("l.a0"), content: nil)
        await fixture.editor.organize(.createFolder(name: "Viajes 2"))
        await fixture.editor.organize(.renameFolder(id: "p.viajes", name: "Otros"))
        await fixture.editor.organize(.move(id: "p.1", folder: "p.viajes"))
        await fixture.editor.organize(.removeFolder(id: "p.vacia"))
        try await fixture.move([0], to: 2)
        await fixture.editor.idle()
        #expect(await messages(notices, fixture, spoken: true) == [
            LibraryNotice.pinChanged(isPinned: true), .moved, .folderCreated("Viajes 2"), .folderRenamed("Otros"), .moved, .folderDeleted, .moved,
        ].map(\.message))
    }

    /// «Archivo › Nueva › Playlist…»: sin canciones y fuera de las carpetas.
    @Test func unaPlaylistVacía() async throws {
        let fixture = try await Fixture(), before = Set(try fixture.library.editablePlaylists().map(\.id))
        await fixture.editor.organize(.createPlaylist(name: "  "))
        #expect(Set(try fixture.library.editablePlaylists().map(\.id)) == before)
        await fixture.editor.organize(.createPlaylist(name: " Otoño "))
        let new = try #require(try fixture.library.editablePlaylists().first { !before.contains($0.id) })
        #expect(try new.name == "Otoño" && fixture.library.tracks(ofPlaylist: new.id).isEmpty, "se ve en el acto")
        await fixture.editor.idle()
        #expect(fixture.account.log == ["POST playlists"])
    }

    /// Lo que se arrastra puede caer donde ya estaba.
    @Test func moverUnFijadoAdondeEstáNoEnvíaNada() async throws {
        let fixture = try await Fixture()
        await fixture.editor.organize(.movePin(id: "l.a0", after: nil))
        await fixture.editor.organize(.movePin(id: "p.1", after: "l.a0"))
        await fixture.editor.organize(.movePin(id: "p.1", after: "p.1"))
        await fixture.editor.organize(.movePin(id: "p.1", after: "no-existe"))
        await fixture.editor.idle()
        #expect(fixture.account.log.isEmpty)
    }

    @Test func conSeisNoSeOfreceFijarMás() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        fixture.account.pins = ["l.a0", "p.1", "p.2", "p.3", "r.0", firstSong]
        #expect(fixture.editor.menu(for: album("l.a1"))?.pin == nil)
        #expect(fixture.editor.menu(for: album("l.a0"))?.pin == .pinned(moves: .down))
        await fixture.editor.perform(.pin, on: album("l.a1"), content: nil)
        await fixture.editor.idle()
        #expect(fixture.account.log.isEmpty)
        #expect(await messages(notices, fixture) == texts("edit.pinLimit"))
    }

    /// Se ha fijado algo en otro dispositivo y Presto aún no lo sabe.
    @Test func siAppleDiceQueNoCabenMásSeExplica() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        fixture.account.fail("POST pins", PinLimitReached())
        var answered: [Set<LibraryChange>] = []
        fixture.editor.onAnswer = { answered.append($0) }
        await fixture.editor.perform(.pin, on: album("l.a1"), content: nil)
        #expect(fixture.editor.pinned()?.count == 4)
        await fixture.editor.idle()
        #expect(fixture.editor.pinned() == ["l.a0", "p.1", firstSong])
        #expect(await messages(notices, fixture) == texts("edit.pinLimit"))
        // Hay que volver a preguntar qué está fijado.
        #expect(answered == [[.pins]])
    }

    @Test func siLoFijadoHaCambiadoEnOtroSitioNoSeMueve() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        let seen = fixture.account.pins
        fixture.editor.pinned = { seen }
        fixture.account.pins = ["l.a0", firstSong]
        await fixture.editor.organize(.movePin(id: firstSong, after: nil))
        await fixture.editor.organize(.movePin(id: firstSong, after: "l.a0"))
        await fixture.editor.organize(.movePin(id: "l.a0", after: "p.1"))
        await fixture.editor.idle()
        #expect(fixture.account.writes == ["POST pins/\(firstSong)?after=top", "POST pins/\(firstSong)?after=sitio-l.a0"])
        #expect(await messages(notices, fixture) == texts("edit.pinsChanged"))
    }

    /// Sin saber qué hay fijado, o si algo aún no tiene identificador de Apple, no se ofrece.
    @Test func quéSePuedeFijar() async throws {
        let fixture = try await Fixture(), editor = fixture.editor
        func pin(_ target: LibraryTarget) -> LibraryPinState? { editor.menu(for: target)?.pin }
        func song(_ id: String, isVideo: Bool = false) -> LibraryTarget { .track(TrackRow(id: id, title: "x", artist: "y", isVideo: isVideo), route: .librarySongs) }
        #expect(pin(song("i.s1000001")) == .canPin && pin(song(firstSong)) == .pinned(moves: .up))
        #expect(pin(.card(MediaCard(id: "r.1", title: "x", route: .artist(id: "r.1", library: true)))) == .canPin)
        // Del catálogo, un vídeo y una playlist recién creada.
        #expect(pin(.card(MediaCard(id: "77", title: "x", route: .album(id: "77", library: false)))) == nil)
        #expect(pin(song("99")) == nil && pin(song("i.v1", isVideo: true)) == nil)
        fixture.account.fail("POST playlists", URLError(.notConnectedToInternet))
        let local = try await #require( editor.createPlaylist(name: "Nueva"))
        #expect(pin(playlist(local)) == nil)
        await editor.idle()
        editor.pinned = { nil }
        #expect(pin(album("l.a0")) == nil && pin(album("l.a1")) == nil)
        await editor.perform(.pin, on: album("l.a1"), content: nil)
        await editor.idle()
        #expect(!fixture.account.log.contains { $0.contains("pins") })
    }

    /// Al confirmar un fijado se vuelve a pedir la lista en el acto, y Apple tarda hasta un segundo en enseñarlo.
    @Test func loReciénFijadoNoSeVaConUnaListaQueAúnNoLoSabe() async throws {
        let library = LocalStore.inMemory().library, presenter = PinPresenter(library: library), confirmed = Date(timeIntervalSince1970: 1_000)
        func shown() -> [String] { presenter.pins([]).map(\.id) }
        try await library.confirmEdit(library.applyEdit(.pin(LibraryPinRecord(id: "l.a1", kind: .album, title: "Uno"))), at: confirmed)
        for seconds in [0, 1, PinPresenter.delay] {
            presenter.received(requestedAt: confirmed.addingTimeInterval(seconds))
            #expect(shown() == ["l.a1"], "pedida \(seconds) s después")
        }
        // Una pedida bastante más tarde ya manda: si no viene, es que lo han quitado en otro sitio.
        presenter.received(requestedAt: confirmed.addingTimeInterval(PinPresenter.delay + 1))
        #expect(shown().isEmpty)
    }

    // MARK: 2. Carpetas

    @Test func crearRenombrarYMoverCarpetas() async throws {
        let fixture = try await Fixture(), editor = fixture.editor
        #expect(try fixture.tree() == "Viajes(p.3) p.1 p.2 Vacía()")
        await editor.organize(.createFolder(name: "  Verano ", parent: "p.viajes", containing: "p.1"))
        #expect(try fixture.tree() == "Viajes(p.3 Verano(p.1)) p.2 Vacía()")
        await editor.organize(.move(id: "p.3", folder: nil))
        await editor.organize(.move(id: "p.vacia", folder: "p.viajes"))
        await editor.organize(.renameFolder(id: "p.viajes", name: "Mundo"))
        #expect(try fixture.tree() == "Mundo(Verano(p.1) Vacía()) p.2 p.3")
        await editor.idle()
        #expect(fixture.account.writes == [
            "POST playlist-folders", "PUT playlists/p.1/parent", "PUT playlists/p.3/parent", "PUT playlist-folders/p.vacia/parent", "PATCH playlist-folders/p.viajes",
        ])
        #expect(fixture.remoteFolder("p.viajes") == ["p.f1", "p.vacia"] && fixture.remoteFolder("p.f1") == ["p.1"])
        // La sincronización que ya lo sabe lo deja igual, con el identificador de Apple.
        try await fixture.sync.sync()
        #expect(try fixture.tree() == "Mundo(Verano(p.1) Vacía()) p.2 p.3")
        #expect(try fixture.library.sidebarPlace(id: "p.f1")?.folder == "p.viajes")
    }

    /// Apple tarda hasta 17 s en enseñar un cambio de carpeta.
    @Test func unaSincronizaciónConLoDeAntesNoDevuelveNadaASuSitio() async throws {
        let fixture = try await Fixture()
        let before = fixture.server.content.folders
        await fixture.editor.organize(.move(id: "p.1", folder: "p.viajes"))
        await fixture.editor.organize(.renameFolder(id: "p.vacia", name: "Otra"))
        await fixture.editor.idle()
        let now = fixture.server.content.folders
        fixture.server.change { $0.folders = before }
        try await fixture.sync.sync()
        #expect(try fixture.tree() == "Viajes(p.3 p.1) p.2 Otra()")
        fixture.server.change { $0.folders = now }
        try await fixture.sync.sync()
        #expect(try fixture.tree() == "Viajes(p.3 p.1) p.2 Otra()")
    }

    @Test func siAppleRechazaElCambioVuelveASuSitioYSeAvisa() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        fixture.account.fail("PUT", MusicAPIError.http(status: 400, detail: nil))
        await fixture.editor.organize(.move(id: "p.1", folder: "p.viajes"))
        await fixture.editor.idle()
        #expect(try fixture.tree() == "Viajes(p.3) p.1 p.2 Vacía()")
        #expect(await messages(notices, fixture).first?.hasPrefix(Strings.text("edit.movePlaylist")) == true)
    }

    /// Lo que se metía en una carpeta que no se llega a crear se queda donde estaba, y se avisa una vez.
    @Test func siNoSeCreaLaCarpetaCaeLoQueIbaDentro() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        fixture.account.fail("POST playlist-folders", MusicAPIError.http(status: 400, detail: nil))
        let outer = try await #require( fixture.editor.createFolder(name: "Fuera", containing: "p.1"))
        let inner = try await #require( fixture.editor.createFolder(name: "Dentro", in: outer, containing: "p.2"))
        await fixture.editor.organize(.renameFolder(id: inner, name: "Más dentro"))
        #expect(try fixture.tree() == "Viajes(p.3) Vacía() Fuera(p.1 Más dentro(p.2))")
        await fixture.editor.idle()
        #expect(fixture.account.log == ["POST playlist-folders"])
        #expect(try fixture.tree() == "Viajes(p.3) p.1 p.2 Vacía()")
        #expect(await messages(notices, fixture).count == 1)
    }

    @Test func unaCarpetaNoSeMeteDentroDeSíMisma() async throws {
        let fixture = try await Fixture()
        await fixture.editor.organize(.move(id: "p.vacia", folder: "p.viajes"))
        await fixture.editor.organize(.move(id: "p.viajes", folder: "p.vacia"))
        await fixture.editor.organize(.move(id: "p.viajes", folder: "p.viajes"))
        // Tampoco dentro de una playlist, ni donde ya está.
        await fixture.editor.organize(.move(id: "p.1", folder: "p.2"))
        await fixture.editor.organize(.move(id: "p.1", folder: nil))
        await fixture.editor.idle()
        #expect(fixture.account.writes == ["PUT playlist-folders/p.vacia/parent"])
    }

    @Test func soloSeBorranCarpetasVacías() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        await fixture.editor.organize(.removeFolder(id: "p.viajes"))
        await fixture.editor.organize(.removeFolder(id: "p.vacia"))
        #expect(try fixture.tree() == "Viajes(p.3) p.1 p.2")
        await fixture.editor.idle()
        // El 404 de `/children` es que está vacía.
        #expect(fixture.account.log == ["GET playlist-folders/p.vacia/children", "DELETE playlist-folders/p.vacia"])
        #expect(await messages(notices, fixture) == texts("edit.folderNotEmpty"))
        #expect(!fixture.remoteFolder(PlaylistFolder.rootID).contains("p.vacia"))
    }

    /// En otro dispositivo le han metido algo y aquí aún no se sabe: no se borra.
    @Test func siAppleTieneAlgoDentroNoSeBorra() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        fixture.server.change { $0.put(.playlist("p.2"), in: "p.vacia") }
        await fixture.editor.organize(.removeFolder(id: "p.vacia"))
        await fixture.editor.idle()
        #expect(fixture.account.writes.isEmpty && fixture.waited.durations.isEmpty)
        #expect(try fixture.library.sidebarPlace(id: "p.vacia") != nil)
        #expect(await messages(notices, fixture) == texts("edit.folderNotEmptyAtApple"))
    }

    /// Lo recién sacado sigue saliendo dentro un rato: se espera, y solo se borra cuando Apple la da por vacía.
    @Test(arguments: [2, 9])
    func reciénVaciadaSeEsperaAQueAppleLoSepa(attempts: Int) async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices(), server = fixture.server
        // El cambio llega tarde a la lista.
        fixture.account.afterWrite { [stale = server.content.folders] line in if line.hasPrefix("PUT") { server.change { $0.folders = stale } } }
        fixture.waited.during { count in if count == attempts { server.change { $0.put(.playlist("p.3"), in: PlaylistFolder.rootID) } } }
        await fixture.editor.organize(.move(id: "p.3", folder: nil))
        await fixture.editor.organize(.removeFolder(id: "p.viajes"))
        await fixture.editor.idle()
        if attempts == 2 {
            #expect(fixture.waited.durations == [.seconds(2), .seconds(3)])
            #expect(fixture.account.writes.last == "DELETE playlist-folders/p.viajes")
            #expect(await messages(notices, fixture).isEmpty)
        } else {
            #expect(fixture.waited.durations.reduce(.zero, +) == .seconds(20))
            #expect(fixture.account.writes == ["PUT playlists/p.3/parent"])
            #expect(await messages(notices, fixture) == texts("edit.folderNotEmptyAtApple"))
            #expect(try fixture.tree() == "Viajes() p.1 p.2 Vacía() p.3")
        }
    }

    /// Lo que se pide mientras tanto no espera a que Apple se entere.
    @Test func laEsperaDeUnaCarpetaNoParaLasDemásÓrdenes() async throws {
        let fixture = try await Fixture(), server = fixture.server
        fixture.account.afterWrite { [stale = server.content.folders] line in if line.hasPrefix("PUT") { server.change { $0.folders = stale } } }
        fixture.waited.during { count in if count == 2 { server.change { $0.put(.playlist("p.3"), in: PlaylistFolder.rootID) } } }
        await fixture.editor.organize(.move(id: "p.3", folder: nil))
        await fixture.editor.organize(.removeFolder(id: "p.viajes"))
        await fixture.editor.setFavorite(.album, .init(id: "l.a0"), true)
        await fixture.editor.renamePlaylist(id: "p.1", to: "Otra")
        await fixture.editor.idle()
        let writes = fixture.account.writes.map { $0.split(separator: "?")[0] }
        #expect(writes.count == 4 && writes[0] == "PUT playlists/p.3/parent" && writes[2] == "PATCH playlists/p.1" && writes[3] == "DELETE playlist-folders/p.viajes", "\(writes)")
        #expect(try fixture.tree() == "p.1 p.2 Vacía() p.3" && fixture.library.pendingEditCount == 0)
    }

    /// Una carpeta que llevaba dentro otra que también se borra: lo que tarde la de dentro no cuenta para la de fuera.
    @Test func unaCarpetaDentroDeOtraSeBorraAntes() async throws {
        let fixture = try await Fixture { content in
            content.folders[PlaylistFolder.rootID] = [.folder("p.fuera", "Fuera"), .playlist("p.1"), .playlist("p.2")]
            content.folders["p.fuera"] = [.folder("p.viajes", "Viajes")]
        }
        let notices = fixture.editor.notices(), server = fixture.server, waits = fixture.waited, deletedAt = Mutex<Int?>(nil)
        fixture.account.afterWrite { [stale = server.content.folders] line in
            if line.hasPrefix("PUT") { server.change { $0.folders = stale } }
            if line == "DELETE playlist-folders/p.viajes" {
                deletedAt.withLock { $0 = waits.durations.count }
                server.change { $0.folders["p.fuera"] = [.folder("p.viajes", "Viajes")] }
            }
        }
        // Apple se entera de lo de dentro en la última espera de la primera, y de su borrado, tres esperas después.
        waits.during { count in
            if waits.durations.contains(.seconds(10)), deletedAt.withLock({ $0 }) == nil { server.change { $0.put(.playlist("p.3"), in: PlaylistFolder.rootID) } }
            if let deleted = deletedAt.withLock({ $0 }), count == deleted + 3 { server.change { $0.remove("p.viajes") } }
        }
        await fixture.editor.organize(.move(id: "p.3", folder: nil))
        await fixture.editor.organize(.removeFolder(id: "p.viajes"))
        await fixture.editor.organize(.removeFolder(id: "p.fuera"))
        await fixture.editor.idle()
        #expect(fixture.account.writes == ["PUT playlists/p.3/parent", "DELETE playlist-folders/p.viajes", "DELETE playlist-folders/p.fuera"])
        #expect(await messages(notices, fixture).isEmpty)
        #expect(try fixture.tree() == "p.1 p.2 p.3")
    }

    // MARK: 4. Orden de las canciones

    private func track(_ id: String, occurrence: Int = 0) -> LibraryTarget {
        var row = TrackRow(id: id, title: "x", artist: "y")
        row.occurrence = occurrence
        return .track(row, route: .playlist(id: "p.1", library: true))
    }

    /// «Corta» es 0 1 2 0: la primera está repetida.
    @Test func cambiarElOrdenEnvíaLasMismasCanciones() async throws {
        let fixture = try await Fixture(), editor = fixture.editor
        #expect(editor.menu(for: track(firstSong))?.moves == .down && editor.menu(for: track(firstSong, occurrence: 1))?.moves == .up)
        #expect(editor.menu(for: track("i.s1000001"))?.moves == [.up, .down])
        await editor.perform(.moveInPlaylist(.up), on: track(firstSong, occurrence: 1), content: nil)
        #expect(try fixture.tracks("p.1") == ["0", "1", "0", "2"])
        await editor.perform(.moveInPlaylist(.down), on: track("i.s1000001"), content: nil)
        #expect(try fixture.tracks("p.1") == ["0", "0", "1", "2"])
        try await fixture.move([0, 3], to: 3)
        #expect(try fixture.tracks("p.1") == ["0", "1", "0", "2"])
        await editor.idle()
        #expect(fixture.remoteTracks("p.1") == ["0", "1", "0", "2"])
        // Antes de cada una se lee la lista, y después se mira que no falte nada.
        #expect(fixture.account.log == Array(repeating: ["GET playlists/p.1/tracks", "PUT playlists/p.1/tracks", "GET playlists/p.1/tracks"], count: 3).flatMap(\.self))
    }

    /// «Corta» se ve como 0 1 2 0, y la sincronización ya ha guardado otro orden que la página aún no ha pintado.
    @Test(arguments: [[2, 0, 1, 3], [0, 3, 1, 2], [0, 2, 1, 3]])
    func siLoQueSeVeYaNoEsLoGuardadoNoSeMueveNada(places: [Int]) async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices(), changes = Mutex<[Set<LibraryChange>]>([])
        let shown = try fixture.library.tracks(ofPlaylist: "p.1").map(\.song.id)
        fixture.reorderElsewhere(places)
        try await fixture.service.refreshPlaylist(id: "p.1")
        let saved = try fixture.tracks("p.1")
        #expect(saved == places.map { ["0", "1", "2", "0"][$0] })
        fixture.editor.onChange = { new in changes.withLock { $0.append(new) } }
        // La repetida, al principio: en el último caso la que se mueve y su destino están en su puesto, pero lo de en medio no.
        await fixture.editor.moveTracks(at: [3], to: 0, of: shown, inPlaylist: "p.1")
        await fixture.editor.idle()
        #expect(try fixture.tracks("p.1") == saved && fixture.account.log.isEmpty)
        #expect(changes.withLock { $0 } == [[.playlist(id: "p.1")]], "la página se vuelve a leer")
        #expect(await messages(notices, fixture) == texts("edit.playlistChanged"))
        // Con lo que hay ahora, sí.
        try await fixture.move([3], to: 0)
        #expect(try fixture.tracks("p.1") == [saved[3]] + saved[..<3])
        await fixture.editor.idle()
    }

    /// Si solo han añadido alguna detrás, los puestos que se ven son los de verdad.
    @Test func conMásCancionesDetrásSeMueveLoQueSeVe() async throws {
        let fixture = try await Fixture(), shown = try fixture.library.tracks(ofPlaylist: "p.1").map(\.song.id)
        fixture.server.change { content in
            let new = content.songs[5]
            content.edit(playlist: "p.1") { $0.tracks.append(new) }
        }
        try await fixture.service.refreshPlaylist(id: "p.1")
        await fixture.editor.moveTracks(at: [1], to: 4, of: shown, inPlaylist: "p.1")
        await fixture.editor.idle()
        #expect(try fixture.tracks("p.1") == ["0", "2", "0", "1", "5"] && fixture.remoteTracks("p.1") == ["0", "2", "0", "1", "5"])
    }

    /// Enviar la lista que hay aquí borraría lo que han añadido en el teléfono.
    @Test func siLaPlaylistHaCambiadoEnAppleNoSeEnvíaNada() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        fixture.server.change { content in
            let new = content.songs[5]
            content.edit(playlist: "p.1") { $0.tracks.append(new) }
        }
        try await fixture.move([0], to: 2)
        #expect(try fixture.tracks("p.1") == ["1", "0", "2", "0"])
        await fixture.editor.idle()
        #expect(fixture.account.writes.isEmpty && fixture.remoteTracks("p.1") == ["0", "1", "2", "0", "5"])
        #expect(await messages(notices, fixture) == texts("edit.playlistChanged"))
        // Se trae como está, con la nueva.
        #expect(await eventually { @MainActor in (try? fixture.tracks("p.1")) == ["0", "1", "2", "0", "5"] })
    }

    // En estas, «Corta» es 0 1 2 0. Mover la primera al final la deja en 1 2 0 0.

    /// Tiene las mismas canciones, pero en otro orden: el de aquí borraría sin avisar el que han puesto en el teléfono.
    @Test func siHanCambiadoElOrdenEnOtroDispositivoNoSePisa() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        fixture.reorderElsewhere([2, 0, 1, 3])
        try await fixture.move([0], to: 4)
        await fixture.editor.idle()
        #expect(fixture.account.writes.isEmpty && fixture.remoteTracks("p.1") == ["2", "0", "1", "0"])
        #expect(await messages(notices, fixture) == texts("edit.playlistChanged"))
        #expect(await eventuallyOnMain { (try? fixture.tracks("p.1")) == ["2", "0", "1", "0"] })
        // Ya puesta al día, se puede.
        try await fixture.move([0], to: 4)
        await fixture.editor.idle()
        #expect(fixture.remoteTracks("p.1") == ["0", "1", "0", "2"])
    }

    /// Un orden de aquí manda en pantalla 10 minutos. Si entretanto lo cambian en otro dispositivo, al ir a mover
    /// se nota y manda el suyo: si no, seguiría fallando sin que se viera por qué.
    @Test func elOrdenDeOtroDispositivoQuitaElReciénPuestoAquí() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices(), changes = Mutex(0)
        try await fixture.move([0], to: 4)
        await fixture.editor.idle()
        fixture.reorderElsewhere([1, 0, 2, 3])
        try await fixture.service.refreshPlaylist(id: "p.1")
        #expect(try fixture.tracks("p.1") == ["1", "2", "0", "0"] && fixture.remoteTracks("p.1") == ["2", "1", "0", "0"])
        try await fixture.move([3], to: 0)
        await fixture.editor.idle()
        fixture.editor.onChange = { _ in changes.withLock { $0 += 1 } }
        #expect(fixture.account.writes.count == 1 && fixture.remoteTracks("p.1") == ["2", "1", "0", "0"])
        #expect(await messages(notices, fixture) == texts("edit.playlistChanged"))
        #expect(await eventuallyOnMain { (try? fixture.tracks("p.1")) == ["2", "1", "0", "0"] })
        #expect(fixture.library.pendingEditCount == 0)
        try await fixture.move([0], to: 2)
        await fixture.editor.idle()
        #expect(fixture.remoteTracks("p.1") == ["1", "2", "0", "0"])
    }

    /// Apple tarda en enseñar lo que acaba de guardar. Eso no es un cambio de otro dispositivo.
    @Test(arguments: [false, true])
    func moverVariasVecesSeguidasNoEsUnConflicto(waits: Bool) async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        fixture.account.isLate(true)
        for (places, destination) in [([0], 4), ([1], 0), ([3], 1)] as [(IndexSet, Int)] {
            try await fixture.move(places, to: destination)
            if waits { await fixture.editor.idle() }
        }
        await fixture.editor.idle()
        #expect(try fixture.tracks("p.1") == ["2", "0", "1", "0"] && fixture.remoteTracks("p.1") == ["2", "0", "1", "0"])
        #expect(fixture.account.writes.count == 3)
        #expect(await messages(notices, fixture).isEmpty)
    }

    /// Mover y devolver: Apple aún la enseña como al principio, que es justo como se pide. Hay que enviarlo igual.
    @Test(arguments: [false, true])
    func devolverUnaCanciónASuSitioSeEnvía(waits: Bool) async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        fixture.account.isLate(true)
        try await fixture.move([0], to: 4)
        if waits { await fixture.editor.idle() }
        try await fixture.move([3], to: 0)
        await fixture.editor.idle()
        #expect(try fixture.tracks("p.1") == ["0", "1", "2", "0"] && fixture.remoteTracks("p.1") == ["0", "1", "2", "0"])
        #expect(await messages(notices, fixture).isEmpty)
    }

    /// Si además falla, que Apple la enseñe como se pide no quiere decir que lo haya hecho.
    @Test func siFallaAlDevolverlaNoSeDaPorHecho() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        fixture.account.isLate(true)
        try await fixture.move([0], to: 4)
        await fixture.editor.idle()
        fixture.account.fail("PUT", MusicAPIError.http(status: 500, detail: nil))
        try await fixture.move([3], to: 0)
        await fixture.editor.idle()
        #expect(try fixture.tracks("p.1") == ["1", "2", "0", "0"] && fixture.remoteTracks("p.1") == ["1", "2", "0", "0"])
        #expect(await messages(notices, fixture) == texts("edit.unconfirmed"))
    }

    /// Falla la primera, antes o al enviarla, o no se sabe si llegó: en Apple queda un orden que también es de aquí.
    @Test(arguments: [
        ("GET playlists", MusicAPIError.transport(URLError(.notConnectedToInternet)), false), ("PUT", MusicAPIError.http(status: 403, detail: nil), false),
        ("PUT", MusicAPIError.transport(URLError(.timedOut)), true),
    ])
    func siFallaUnaLaSiguienteSeEnvía(prefix: String, error: MusicAPIError, isDone: Bool) async throws {
        for waits in [false, true] {
            let fixture = try await Fixture(), notices = fixture.editor.notices()
            fixture.account.fail(prefix, error, isDone: isDone)
            try await fixture.move([0], to: 4)
            if waits { await fixture.editor.idle() }
            try await fixture.move([1], to: 0)
            let wanted = try fixture.tracks("p.1")
            await fixture.editor.idle()
            #expect(fixture.remoteTracks("p.1") == wanted, "\(waits)")
            #expect(try fixture.tracks("p.1") == wanted, "\(waits)")
            #expect(await messages(notices, fixture).count == 1, "\(waits)")
        }
    }

    /// Pasados 10 minutos Apple ya se ha enterado: si está como antes, es que alguien la ha dejado así.
    @Test func unOrdenDeHaceRatoYaNoEsDeAquí() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        try await fixture.move([0], to: 4)
        await fixture.editor.idle()
        fixture.reorderElsewhere([2, 0, 1, 3])
        #expect(fixture.remoteTracks("p.1") == ["0", "1", "2", "0"], "como al principio")
        fixture.clock.advance(LibraryStore.confirmedEditLifetime)
        try await fixture.move([0], to: 2)
        await fixture.editor.idle()
        #expect(fixture.account.writes.count == 1 && fixture.remoteTracks("p.1") == ["0", "1", "2", "0"])
        #expect(await messages(notices, fixture) == texts("edit.playlistChanged"))
    }

    /// Si Apple guarda la lista con alguna de menos, se vuelve a poner. Lo mismo si además contesta con un fallo.
    @Test(arguments: [false, true])
    func siDespuésFaltaAlgunaSeVuelveAPoner(failsToo: Bool) async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices(), server = fixture.server
        fixture.account.afterWrite { line in if line.hasPrefix("PUT") { server.change { $0.edit(playlist: "p.1") { $0.tracks.removeFirst() } } } }
        if failsToo { fixture.account.fail("PUT", MusicAPIError.http(status: 500, detail: nil), isDone: true) }
        try await fixture.move([2], to: 0)
        await fixture.editor.idle()
        #expect(fixture.account.writes == ["PUT playlists/p.1/tracks", "POST playlists/p.1/tracks?representation=resources"])
        #expect(fixture.remoteTracks("p.1").sorted() == ["0", "0", "1", "2"])
        let messages = await messages(notices, fixture)
        #expect(messages == texts("edit.tracksRestored") + (failsToo ? texts("edit.unconfirmed") : []), "\(messages)")
    }

    /// Contesta con un fallo, pero lo ha hecho: se mira antes de deshacerlo.
    @Test func siElOrdenEstáComoSePidióNoHaFallado() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        fixture.account.fail("PUT", MusicAPIError.http(status: 500, detail: nil), isDone: true)
        try await fixture.move([2], to: 0)
        await fixture.editor.idle()
        #expect(try fixture.tracks("p.1") == ["2", "0", "1", "0"])
        #expect(await messages(notices, fixture).isEmpty && fixture.account.writes.count == 1)
    }

    /// Una lista a medio guardar no es una canción perdida: se mira otra vez antes de repetir nada.
    @Test func unaListaAMedioGuardarNoRepiteCanciones() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices(), server = fixture.server
        let whole = Mutex<[LibraryTestSupport.FakeAppleMusic.Song]>([])
        fixture.account.afterWrite { _ in
            whole.withLock { $0 = server.content.playlists.first { $0.id == "p.1" }!.tracks }
            server.change { $0.edit(playlist: "p.1") { $0.tracks = [] } }
        }
        fixture.waited.during { _ in server.change { $0.edit(playlist: "p.1") { $0.tracks = whole.withLock { $0 } } } }
        try await fixture.move([2], to: 0)
        await fixture.editor.idle()
        #expect(fixture.remoteTracks("p.1") == ["2", "0", "1", "0"] && fixture.account.writes.count == 1)
        #expect(await messages(notices, fixture).isEmpty)
    }

    /// Con más de cien, o si no es suya, no se ofrece.
    @Test func quéPlaylistsSePuedenOrdenar() async throws {
        let fixture = try await Fixture()
        #expect(fixture.editor.reorderable(playlist: "p.1")?.count == 4)
        #expect(fixture.editor.reorderable(playlist: "p.2") == nil && fixture.editor.reorderable(playlist: "p.3") == nil)
        let off = try await Fixture(isEnabled: false)
        #expect(off.editor.reorderable(playlist: "p.1") == nil)
        try await off.move([0], to: 2)
        await off.editor.organize(.createFolder(name: "x"))
        await off.editor.organize(.move(id: "p.1", folder: "p.viajes"))
        await off.editor.organize(.movePin(id: "p.1", after: nil))
        await off.editor.idle()
        #expect(off.account.log.isEmpty)
        #expect(try off.tree() == "Viajes(p.3) p.1 p.2 Vacía()" && off.tracks("p.1") == ["0", "1", "2", "0"])
    }

    /// Con alguna que no está en la biblioteca, o un vídeo, no se sabe si Apple guardaría la lista entera.
    @Test(arguments: [false, true])
    func conAlgoQueSePodríaPerderNoSeOrdena(isVideo: Bool) async throws {
        let fixture = try await Fixture { $0.addOutsider(toPlaylist: "p.1", isVideo: isVideo) }
        #expect(try fixture.tracks("p.1").count == 5)
        #expect(fixture.editor.reorderable(playlist: "p.1") == nil && fixture.editor.menu(for: track(firstSong))?.moves == [])
        try await fixture.move([0], to: 2)
        await fixture.editor.idle()
        #expect(fixture.account.log.isEmpty)
    }

    /// Aquí está en la biblioteca, pero la han quitado de ella en otro dispositivo y Apple ya la da como `a.<número>`.
    @Test func siAppleYaNoLaTieneEnLaBibliotecaNoSeEnvíaElOrden() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        fixture.server.change { $0.edit(playlist: "p.1") { $0.tracks[1].id = "a.91000001" } }
        try await fixture.move([0], to: 2)
        await fixture.editor.idle()
        #expect(fixture.account.writes.isEmpty)
        #expect(await messages(notices, fixture) == texts("edit.playlistChanged"))
    }

    // MARK: 5. Lo que ya no existe

    /// Borrar lo que no existe da 500: hay que mirar antes de decir que ha fallado.
    @Test func quitarLoQueYaNoEstáNoEsUnFallo() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices(), editor = fixture.editor
        fixture.server.change { content in
            for id in ["p.2", "p.vacia", "l.a1", "i.s1000002"] { content.remove(id) }
            content.edit(playlist: "p.1") { $0.tracks.removeAll { $0.id == "i.s1000001" } }
        }
        fixture.account.pins = ["p.1"]
        editor.pinned = { ["p.1", "l.a0"] }
        await editor.removePlaylist(.init(id: "p.2"))
        await editor.organize(.removeFolder(id: "p.vacia"))
        await editor.removeAlbum(.init(id: "l.a1"))
        await editor.removeSong(.init(id: "i.s1000002"))
        await editor.perform(.unpin, on: album("l.a0"), content: nil)
        fixture.account.fail("DELETE playlists/p.1/tracks", FakeAccount.unableToDelete)
        await editor.perform(.removeFromPlaylist, on: track("i.s1000001"), content: nil)
        await editor.idle()
        #expect(await messages(notices, fixture).isEmpty)
        #expect(fixture.account.writes.count == 6)
        #expect(try fixture.tree() == "Viajes(p.3) p.1" && fixture.tracks("p.1") == ["0", "2", "0"])
        #expect(try fixture.library.albums().map(\.id) == ["l.a0"])
        #expect(fixture.library.pendingEditCount == 0)
    }

    /// Si sigue ahí, o no se puede mirar, se deshace y se avisa, como hasta ahora.
    @Test(arguments: [false, true])
    func siSigueAhíSeDeshaceYSeAvisa(cannotLook: Bool) async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        if cannotLook {
            fixture.server.change { $0.remove("p.2") }
            fixture.account.fail("GET", URLError(.notConnectedToInternet))
        }
        fixture.account.fail("DELETE", FakeAccount.unableToDelete)
        await fixture.editor.removePlaylist(.init(id: "p.2"))
        await fixture.editor.idle()
        #expect(try fixture.tree().contains("p.2"))
        #expect(await messages(notices, fixture) == texts("edit.unconfirmed"))
    }

    /// Una canción que no está en la biblioteca se quita con su número de catálogo, pero Apple la da como `a.<número>`.
    @Test(arguments: [false, true])
    func unaCanciónDeFueraDeLaBibliotecaTambiénSeMira(isStillThere: Bool) async throws {
        let fixture = try await Fixture { $0.addOutsider(toPlaylist: "p.1") }, notices = fixture.editor.notices()
        #expect(try fixture.library.tracks(ofPlaylist: "p.1").last?.song.id == outsider)
        fixture.account.fail("DELETE", FakeAccount.unableToDelete)
        if !isStillThere { fixture.server.change { $0.edit(playlist: "p.1") { $0.tracks.removeLast() } } }
        await fixture.editor.perform(.removeFromPlaylist, on: track(outsider), content: nil)
        #expect(try fixture.tracks("p.1").count == 4)
        await fixture.editor.idle()
        #expect(fixture.account.writes.count == 1)
        #expect(try fixture.tracks("p.1").count == (isStillThere ? 5 : 4))
        #expect(await messages(notices, fixture) == (isStillThere ? texts("edit.unconfirmed") : []))
    }

    /// Si se corta la conexión no se pregunta: la orden puede estar aún de camino.
    @Test func sinRespuestaNoSeMira() async throws {
        let fixture = try await Fixture(), notices = fixture.editor.notices()
        fixture.account.fail("DELETE", MusicAPIError.transport(URLError(.timedOut)))
        await fixture.editor.removePlaylist(.init(id: "p.2"))
        await fixture.editor.idle()
        #expect(fixture.account.log == ["DELETE playlists/p.2"])
        #expect(await messages(notices, fixture) == texts("edit.unconfirmed"))
    }
}
