import Foundation
import LibrarySync
import LibraryTestSupport
import Store
import Testing

@testable import AppCore
@testable import Engine
@testable import EngineTestSupport
@testable import PrestoUI

/// Seguir con canciones parecidas al acabarse la cola, con el motor de verdad y un reproductor del sistema de mentira.
@MainActor
@Suite("Reproducción automática")
struct AutoplayTests {
    /// Da canciones cuando la prueba quiere: «1», «2»…, cada vez `count` distintas.
    @MainActor final class Songs {
        /// Las que se han dado como ejemplo en cada petición.
        var asked: [[String]] = []
        /// Con `true`, la respuesta se queda esperando a `answer`.
        var holds = false
        var count = 50
        /// Lo que se da en vez de las numeradas.
        var fixed: [TrackRow]?
        private var given = 0
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func songs(for request: Autoplay.Request) async -> [TrackRow] {
            asked.append(request.seeds.map(\.id))
            if holds { await withCheckedContinuation { waiting.append($0) } }
            if let fixed { return fixed }
            defer { given += count }
            return (0..<count).map { TrackRow(id: "\(given + $0 + 1)", title: "\(given + $0 + 1)", artist: "Parecido \($0 % 7)", durationMs: 200_000) }
        }

        func answer() {
            holds = false
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    let clock = ManualClock()
    let backend: FakeBackend
    let store = LocalStore.inMemory()
    let box = PlayerCoordinatorTests.Box()
    let songs = Songs()
    let coordinator: PlayerCoordinator

    init() {
        backend = FakeBackend(clock: clock)
        coordinator = PlayerCoordinatorTests.makeCoordinator(backend: backend, store: store, box: box, clock: clock)
        coordinator.connectAutoplay([songs.songs])
    }

    private var bar: PlayerBarModel { coordinator.bar }
    private var engine: PlayerEngine { box.engine! }
    /// Lo pendiente, con una barra delante de lo que no ha puesto el usuario.
    private var upcoming: String {
        let titles = bar.queue.upcoming.map(\.title), own = titles.count - bar.queue.autoplayCount
        return titles[..<own].joined() + "|" + titles[own...].joined(separator: " ")
    }
    private func numbers(_ range: ClosedRange<Int>) -> String { range.map(String.init).joined(separator: " ") }

    private func page(_ ids: String, title: String = "Disco") -> PageContent {
        .detail(DetailHeader(title: title), tracks: ids.map { TrackRow(id: String($0), title: String($0), artist: "Ana \($0)", durationMs: 200_000) }, more: [])
    }

    private func play(_ ids: String, from card: MediaCard? = nil) async {
        coordinator.playAll(in: page(ids), shuffled: false, from: card, routeName: "album")
        await settle()
    }

    private func enqueue(_ id: String, next: Bool = false) { coordinator.enqueue(TrackRow(id: id, title: id, artist: "Ana"), in: nil, next: next) }

    /// Deja acabar la orden en curso y lo que se esté eligiendo fuera del hilo principal.
    private func settle(_ ms: Int = 500) async {
        for _ in 0..<3 {
            if let engine = box.engine { await clock.finishOrder(of: engine) }
            await clock.advance(milliseconds: ms)
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    /// La canción que suena llega a su final.
    private func reachEnd() async {
        backend.reachEnd()
        await settle()
    }

    private var isStopped: Bool { bar.nowPlaying?.isPlaying == false && !backend.isPlaying && box.engine?.status == .stopped }

    /// La regla que no se puede romper.
    private func expectNoStation(_ location: SourceLocation = #_sourceLocation) {
        let queue = engine.queue
        #expect(!(queue.previous + queue.history + queue.upcoming + [queue.current].compactMap(\.self)).contains { $0.track.kind == .station }, sourceLocation: location)
        #expect(bar.nowPlaying?.isLive != true && !backend.text.contains("ra."), sourceLocation: location)
    }

    @Test("Apagada de fábrica: ni se pide nada ni sigue nada")
    func offByDefault() async {
        #expect(!bar.isAutoplayOn && bar.actions.toggleAutoplay != nil, "se puede encender antes de que suene nada")
        await play("A")
        await reachEnd()
        #expect(isStopped && songs.asked.isEmpty)
    }

    @Test("Encendida, se añaden canciones detrás de las del usuario mientras suena, y se puede ir adelante y atrás")
    func followsWithSongs() async {
        bar.actions.toggleAutoplay?()
        let card = MediaCard(id: "c", title: "Disco", route: .album(id: "1", library: false))
        await play("AB", from: card)
        #expect(songs.asked == [["B", "A"]] && upcoming == "B|" + numbers(1...10))
        #expect(bar.queue.sourceTitle == "Disco" && bar.nowPlaying?.trackIDs.contains(card.markID) == true)

        await reachEnd()
        backend.clearLog()
        await reachEnd()
        #expect(bar.nowPlaying?.title == "1" && bar.nowPlaying?.isPlaying == true && backend.isPlaying)
        #expect(!backend.log.contains { $0.hasPrefix("cola") }, "el sistema pasa solo, sin cola nueva: \(backend.log)")
        #expect(bar.queue.sourceTitle == nil && bar.queue.history.map(\.title) == ["A", "B"])
        #expect(bar.nowPlaying?.trackIDs.contains(card.markID) == false, "la tarjeta del disco ya no es lo que suena")

        bar.actions.next?()
        await settle()
        #expect(bar.nowPlaying?.title == "2")
        for _ in 0..<2 {
            bar.actions.previous?()
            await settle()
        }
        #expect(bar.nowPlaying?.title == "B" && bar.queue.sourceTitle == "Disco" && upcoming == "|" + numbers(1...12), "según suenan se añaden más")
        #expect(songs.asked.count == 1)
        expectNoStation()
    }

    @Test("Al encenderla se ponen en el acto, por larga que sea la cola, sin tocar la del sistema ni lo que suena")
    func appearsAtOnce() async {
        await play("ABCDEFGHIJKL")
        await settle(2000)
        backend.clearLog()
        bar.actions.toggleAutoplay?()
        await settle()
        #expect(songs.asked == [["L", "K", "J"]] && upcoming == "BCDEFGHIJKL|" + numbers(1...10))
        #expect(!backend.log.contains { $0.hasPrefix("cola") || $0.hasPrefix("posición") || $0 == "pausa" }, "\(backend.log)")
        #expect(backend.isPlaying && bar.nowPlaying?.title == "A")
    }

    @Test("Antes de que se acaben se añaden más: primero las que sobraron, y luego parecidas a las últimas")
    func neverRunsOut() async throws {
        songs.count = 30
        bar.actions.toggleAutoplay?()
        await play("A")
        #expect(upcoming == "|" + numbers(1...10))
        var seen = ["A"]
        for _ in 0..<45 {
            let next = try #require(bar.queue.upcoming.first)
            bar.actions.playEntry?(next.id)
            await settle(200)
            seen.append(bar.nowPlaying?.title ?? "")
            #expect(bar.queue.upcoming.count >= 10 && backend.isPlaying)
        }
        #expect(seen == ["A"] + (1...45).map(String.init), "sin repetir ni saltarse ninguna")
        #expect(songs.asked.count <= 3 && songs.asked[0] == ["A"] && songs.asked[1].count == 3 && !songs.asked[1].contains("A"), "\(songs.asked)")
        expectNoStation()
    }

    @Test("Ni lo que está en la cola, ni lo que acaba de sonar, ni otra edición de lo mismo")
    func noRepeats() async {
        bar.actions.toggleAutoplay?()
        await play("7")
        songs.fixed = [
            TrackRow(id: "A", title: "A", artist: "Ana A"), TrackRow(id: "a.7", title: "otra", artist: "Otra"), TrackRow(id: "50", title: "b (Remastered 2011)", artist: "Ana B & Eva"),
            TrackRow(id: "51", title: "Nueva", artist: "Eva"), TrackRow(id: "52", title: "Nueva", artist: "Eva"), TrackRow(id: "53", title: "Sin permiso", artist: "Eva", isPlayable: false),
            TrackRow(id: "54", title: "Vídeo", artist: "Eva", isVideo: true), TrackRow(id: "7", title: "7", artist: "Ana 7"),
        ]
        await play("AB")
        #expect(upcoming == "B|Nueva", "\(upcoming)")
    }

    @Test("Apagarla quita las que no han sonado y deja lo del usuario; al volver a encenderla son las mismas, sin pedirlas")
    func turningItOff() async {
        bar.actions.toggleAutoplay?()
        await play("AB")
        bar.actions.toggleAutoplay?()
        #expect(upcoming == "B|" && store.state.value(for: .playerAutoplay) == false, "en la misma llamada")
        await settle()
        #expect(backend.text == "[A]B" && backend.isPlaying)
        bar.actions.toggleAutoplay?()
        await settle()
        #expect(upcoming == "B|" + numbers(1...10) && songs.asked.count == 1)
        // Con una de ellas sonando, sigue hasta que acaba.
        for _ in 0..<2 { await reachEnd() }
        bar.actions.toggleAutoplay?()
        await settle()
        #expect(bar.nowPlaying?.title == "1" && backend.isPlaying && upcoming == "|")
        await reachEnd()
        #expect(isStopped)
    }

    @Test("Se recuerda entre arranques")
    func remembered() async {
        bar.actions.toggleAutoplay?()
        let other = PlayerCoordinatorTests.makeCoordinator(backend: backend, store: store, box: box, clock: clock)
        other.connectAutoplay([songs.songs])
        #expect(other.bar.isAutoplayOn)
        other.playAll(in: page("A"), shuffled: false, routeName: "album")
        await settle()
        #expect(other.bar.queue.autoplayCount == 10)
    }

    @Test("Lo que añade el usuario va delante, y puede mezclarlo, quitarlo y moverlo todo")
    func editing() async throws {
        bar.actions.toggleAutoplay?()
        await play("AB")
        enqueue("X")
        enqueue("Y", next: true)
        #expect(upcoming == "YBX|" + numbers(1...10))
        // Soltadas en medio de las otras y debajo de la última: las que quedan por delante ya son suyas.
        func id(_ title: String) throws -> QueueEntry.ID { try #require(bar.queue.upcoming.first { $0.title == title }).id }
        coordinator.enqueueAll(in: page("MN"), at: .before(try id("3")))
        #expect(upcoming == "YBX12MN|" + numbers(3...10))
        bar.removeEntry(try id("4"))
        bar.moveEntry(try id("6"), before: try id("3"))
        bar.moveEntry(try id("7"), before: try id("Y"))
        #expect(upcoming == "7YBX12MN|6 3 5 " + numbers(8...10))
        coordinator.enqueueAll(in: page("PQ"), at: .bottom)
        #expect(upcoming.hasSuffix("8910PQ|"))
        #expect(engine.queue.upcoming.map(\.track.title) == bar.queue.upcoming.map(\.title))
        await settle()
        #expect(backend.isPlaying && bar.nowPlaying?.title == "A")
        // Ya son todas suyas: llegan otras, y «Borrar» no se las lleva.
        let added = bar.queue.upcoming.suffix(10).map(\.title)
        #expect(bar.queue.autoplayCount == 10 && Set(added).isDisjoint(with: (1...10).map(String.init)))
        bar.clearUpcoming()
        #expect(!bar.queue.hasOwnUpcoming && engine.queue.upcoming.map(\.track.title) == bar.queue.upcoming.map(\.title))
        await settle()
        #expect(upcoming == "|" + added.joined(separator: " ") && backend.isPlaying)
    }

    @Test("El aleatorio baraja solo lo del usuario, y al quitarlo cada cosa vuelve a su sitio")
    func shuffle() async {
        bar.actions.toggleAutoplay?()
        await play("ABCDEFG")
        bar.actions.toggleShuffle?()
        await settle()
        let own = bar.queue.upcoming.prefix(6).map(\.title)
        #expect(own.sorted() == ["B", "C", "D", "E", "F", "G"] && upcoming.hasSuffix("|" + numbers(1...10)))
        enqueue("X")
        bar.actions.toggleShuffle?()
        await settle()
        #expect(upcoming == "BCDEFGX|" + numbers(1...10))
    }

    @Test("Repitiendo se da vueltas a lo del usuario; al dejar de repetir vuelven las demás")
    func repeating() async {
        bar.actions.toggleAutoplay?()
        await play("AB")
        bar.actions.cycleRepeat?()
        #expect(upcoming == "B|")
        await reachEnd()
        await reachEnd()
        #expect(bar.nowPlaying?.title == "A" && songs.asked.count == 1)
        for _ in 0..<2 { bar.actions.cycleRepeat?() }
        await settle()
        #expect(upcoming == "B|" + numbers(1...10) && songs.asked.count == 1)
    }

    enum Meanwhile: CaseIterable { case nothing, plays, turnsOff, turnsOffAndOn, opensVideo, resumes, addsASong }

    @Test("Si tardan más que la canción, suenan al llegar; salvo que entretanto se haya elegido otra cosa", arguments: Meanwhile.allCases)
    func lateSongs(meanwhile: Meanwhile) async {
        songs.holds = true
        bar.actions.toggleAutoplay?()
        await play("A")
        await reachEnd()
        #expect(isStopped && songs.asked == [["A"]])
        switch meanwhile {
        case .nothing: break
        case .plays: await play("XY")
        case .turnsOff: bar.actions.toggleAutoplay?()
        case .turnsOffAndOn: for _ in 0..<2 { bar.actions.toggleAutoplay?() }
        // Lo que hace un vídeo al abrirse.
        case .opensVideo: coordinator.cancelLoading()
        case .resumes: bar.actions.togglePlayPause?()
        case .addsASong: enqueue("X")
        }
        songs.answer()
        await settle()
        switch meanwhile {
        case .nothing: #expect(bar.nowPlaying?.title == "1" && backend.isPlaying && bar.queue.history.map(\.title) == ["A"])
        case .plays: #expect(bar.nowPlaying?.title == "X" && backend.isPlaying && bar.queue.upcoming.first?.title == "Y")
        case .turnsOff, .turnsOffAndOn, .opensVideo: #expect(isStopped && bar.queue.upcoming.isEmpty)
        case .resumes: #expect(bar.nowPlaying?.title == "A" && backend.isPlaying && bar.queue.autoplayCount == 10)
        case .addsASong:
            #expect(isStopped && bar.nowPlaying?.title == "X", "lo siguiente es lo que se ha añadido")
            bar.actions.togglePlayPause?()
            await settle()
            #expect(backend.currentTitle?.title == "X" && backend.isPlaying)
        }
        expectNoStation()
    }

    enum AfterSkipping: CaseIterable { case nothing, endsFirst, seeks, pauses, adds, repeats }

    @Test("Si no han llegado al pulsar «siguiente» en la última, sigue sonando y se pasa a ellas al llegar; salvo que se haga otra cosa", arguments: AfterSkipping.allCases)
    func skipsToLateSongs(then: AfterSkipping) async {
        songs.holds = true
        bar.actions.toggleAutoplay?()
        await play("A")
        bar.actions.next?()
        await settle()
        #expect(bar.nowPlaying?.title == "A" && backend.isPlaying)
        switch then {
        case .nothing: break
        case .endsFirst: await reachEnd()
        case .seeks: bar.actions.seek?(0.1)
        case .pauses: bar.actions.togglePlayPause?()
        case .adds: enqueue("X")
        case .repeats: bar.actions.cycleRepeat?()
        }
        await settle()
        songs.answer()
        await settle()
        let enters = then == .nothing || then == .endsFirst
        #expect(bar.nowPlaying?.title == (enters ? "1" : "A"))
        #expect(backend.isPlaying == (then != .pauses))
    }

    @Test("Turning it on never cuts the song off, even if “Next” was pressed on it earlier", arguments: [false, true])
    func turnedOnAfterSkipping(wasOn: Bool) async {
        songs.holds = wasOn
        if wasOn { bar.actions.toggleAutoplay?() }
        await play("A")
        bar.actions.next?()
        if wasOn { bar.actions.toggleAutoplay?() }
        await settle(5000)
        bar.actions.toggleAutoplay?()
        songs.answer()
        await settle()
        #expect(bar.nowPlaying?.title == "A" && backend.isPlaying && bar.queue.autoplayCount == 10)
        let next = bar.queue.upcoming.first?.title
        await reachEnd()
        #expect(bar.nowPlaying?.title == next && backend.isPlaying)
    }

    /// There was nothing to skip to yet, and nobody was asking for similar songs.
    @Test("“Next” on the last song loaded, with the rest of the list on its way, does not cut it off later", arguments: ["A", "ABC"])
    func skippingBeforeTheRestArrives(whole: String) async {
        bar.actions.toggleAutoplay?()
        coordinator.playAll(in: page("A"), shuffled: false, routeName: "playlist")
        coordinator.restTask = Task {}
        await settle()
        bar.actions.next?()
        await settle()
        #expect(bar.nowPlaying?.title == "A" && songs.asked.isEmpty)
        coordinator.appendRest(of: page(whole), after: page("A"))
        await settle()
        #expect(bar.nowPlaying?.title == "A" && backend.isPlaying && upcoming == whole.dropFirst() + "|" + numbers(1...10))
    }

    @Test("Si llegan con la canción acabándose, esperan a que acabe")
    func rightAtTheEnd() async {
        songs.holds = true
        bar.actions.toggleAutoplay?()
        await play("A")
        backend.setTime(199)
        bar.actions.seek?(0.995)
        songs.answer()
        try? await Task.sleep(for: .milliseconds(30))
        await reachEnd()
        #expect(bar.nowPlaying?.title == "1" && backend.isPlaying && songs.asked.count == 1)
    }

    @Test("Sin ninguna, se insiste con cada canción y al acabar, no más; y la cola se acaba como siempre, sin avisar de nada")
    func nothingToFollow() async {
        var errors: [PlayerError] = []
        coordinator.onError = { errors.append($0) }
        bar.actions.toggleAutoplay?()
        songs.fixed = []
        await play("AB")
        await settle(20_000)
        #expect(songs.asked.count == 1, "no se insiste mientras suena")
        await reachEnd()
        #expect(songs.asked.count == 2)
        await reachEnd()
        #expect(isStopped && songs.asked.count == 3 && errors.isEmpty)
        await settle(20_000)
        #expect(songs.asked.count == 3)
        expectNoStation()
    }

    @Test("Si la primera fuente no tiene bastantes, se completa con la segunda")
    func secondSource() async {
        let second = Songs()
        songs.fixed = [TrackRow(id: "900", title: "Una", artist: "Eva")]
        coordinator.connectAutoplay([songs.songs, second.songs])
        bar.actions.toggleAutoplay?()
        await play("A")
        #expect(upcoming == "|Una " + numbers(1...9) && second.asked == [["A"]])
    }

    @Test("Aunque una fuente diera una emisora, no entra en la cola")
    func stationsAreRefused() async {
        await play("A")
        engine.appendAutoplay([PlayableTrack(id: "ra.1", kind: .station, playParams: .init(id: "ra.1", kind: "radioStation"), title: "Emisora")])
        #expect(engine.queue.upcoming.isEmpty)
        await reachEnd()
        #expect(isStopped)
        expectNoStation()
    }

    @Test("En una emisora que ha puesto el usuario no se añade nada")
    func ownStation() async {
        bar.actions.toggleAutoplay?()
        coordinator.playStation(MediaCard(id: "s", title: "Radio", playable: .station(id: "ra.1", isLive: false)))
        await settle()
        #expect(bar.nowPlaying?.isStation == true && backend.isPlaying && songs.asked.isEmpty && bar.queue.upcoming.isEmpty)
    }

    @Test("Con una tarjeta cargando manda la tarjeta")
    func pendingCardWins() async {
        bar.actions.toggleAutoplay?()
        songs.holds = true
        await play("A")
        coordinator.showLoading(MediaCard(id: "c", title: "Lenta"))
        songs.answer()
        await reachEnd()
        #expect(bar.nowPlaying?.title == "Lenta" && !backend.isPlaying)
    }

    @Test("Al irse la cuenta no queda nada pedido")
    func accountForgotten() async {
        songs.holds = true
        bar.actions.toggleAutoplay?()
        await play("A")
        await reachEnd()
        coordinator.forgetAccount()
        songs.answer()
        await settle()
        #expect(bar.nowPlaying == nil && !backend.isPlaying)
    }
}

/// De dónde salen las canciones, contra un servidor de mentira y una biblioteca en memoria.
@MainActor
@Suite("Canciones parecidas")
struct SimilarSongsTests {
    private let store = LocalStore.inMemory()

    private func track(_ id: String, kind: PlayableTrack.Kind = .song) -> PlayableTrack {
        PlayableTrack(id: id, kind: kind, playParams: .init(id: id, kind: "song"), title: "Tema \(id)", artist: "Artista \(id)")
    }

    private func request(_ tracks: [PlayableTrack]) -> Autoplay.Request {
        var queue = PlaybackQueue(), random = SystemRandomNumberGenerator()
        queue.load(tracks, startingAt: 0, using: &random)
        return .init(seeds: tracks, queue: queue)
    }

    /// La canción 10N la firma el artista N, que se parece a los 2N y 2N+1. Cada uno tiene tres canciones: N01, N02 y N03.
    private func server(similar: Bool = true, fails: Bool = false) -> StubServer {
        StubServer { url, _ in
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String { items.first { $0.name == name }?.value ?? "" }
            let ids = value("ids").split(separator: ",").compactMap { Int($0) }
            func artist(_ id: Int) -> [String: Any] { ["id": "\(id)", "type": "artists", "attributes": ["name": "Artista \(id)"]] }
            switch url.path {
            case "/v1/me/storefront": return .json(Sample.storefront)
            case "/v1/catalog/es/songs":
                return .json(Sample.page(ids.map { ["id": "\($0)", "type": "songs", "attributes": ["name": "Tema"], "relationships": ["artists": Sample.page([artist($0 - 100)])]] }))
            case "/v1/catalog/es/artists" where !fails:
                return .json(Sample.page(ids.map { id in
                    var views: [String: Any] = ["top-songs": Sample.page((1...3).map { Sample.song("\(id)0\($0)", library: false) })]
                    if value("views").contains("similar-artists") { views["similar-artists"] = Sample.page(similar ? [artist(id * 2), artist(id * 2 + 1)] : []) }
                    return artist(id).merging(["views": views]) { $1 }
                }))
            default: return .offline
            }
        }
    }

    private func source(_ server: StubServer) -> SimilarSongs { SimilarSongs(access: makeAccess(server, store: store), library: store.library) }

    @Test("Las más escuchadas de quien suena y de sus parecidos, por turnos, con tres lecturas y ninguna emisora")
    func fromCatalog() async {
        let server = server()
        let rows = await source(server).fromCatalog(request([track("103")]))
        #expect(Set(rows.map(\.id)) == ["301", "302", "303", "601", "602", "603", "701", "702", "703"])
        let artists = rows.map { String($0.id.prefix(1)) }
        #expect(Array(artists[0..<3]) == Array(artists[3..<6]) && Set(artists[0..<3]).count == 3 && artists[2] == "3", "las de quien suena, las últimas de cada turno: \(artists)")
        let paths = server.received.map(\.path).filter { $0 != "/v1/me/storefront" }
        #expect(paths == ["/v1/catalog/es/songs", "/v1/catalog/es/artists", "/v1/catalog/es/artists"])
        #expect(Set(server.methods) == ["GET"] && !server.received.contains { $0.path.contains("station") })
    }

    @Test("Lo que se sugiere menos no sale, y sin parecidos quedan las del propio artista")
    func lessAndAlone() async throws {
        try await store.library.write { _ = try $0.saveFavorites(.song, checked: ["302"], favorites: [], suggestedLess: ["302"]) }
        let rows = await source(server(similar: false)).fromCatalog(request([track("103")]))
        #expect(rows.map(\.id).sorted() == ["301", "303"])
    }

    @Test("Las de la biblioteca se buscan por su número de catálogo; una sin él no pregunta a Apple")
    func librarySongs() async throws {
        try await store.library.write { try $0.save([LibrarySongRecord(id: "i.1", title: "Tema", artist: "Artista", catalogID: "103")]) }
        let server = server()
        #expect(await source(server).fromCatalog(request([track("i.1", kind: .librarySong)])).count == 9)
        let before = server.received.count
        #expect(await source(server).fromCatalog(request([track("i.2", kind: .librarySong)])).isEmpty && server.received.count == before)
    }

    @Test("Sin red salen de la biblioteca, sin repetir lo que hay en la cola; y sin biblioteca, nada")
    func fromLibrary() async throws {
        let similar = source(server(fails: true))
        let playing = request([track("9001"), track("i.2", kind: .librarySong)])
        #expect(await similar.fromCatalog(playing).isEmpty)
        #expect(await similar.fromLibrary(playing).isEmpty)
        try await store.library.write { try $0.save((0..<100).map { LibraryMixerTests.record($0) }) }
        let rows = await similar.fromLibrary(playing)
        #expect(rows.count == LibraryMix.refill && Set(rows.map(\.id)).isDisjoint(with: ["i.1", "i.2"]))
        // Con canciones que no están en la biblioteca, también.
        #expect(await similar.fromLibrary(request([track("5")])).count == LibraryMix.refill)
    }

    @Test("Los ejemplos son las últimas canciones, de artistas distintos, y nunca una emisora")
    func seeds() {
        var queue = PlaybackQueue(), random = SystemRandomNumberGenerator()
        func song(_ id: String, _ artist: String) -> PlayableTrack { PlayableTrack(id: id, kind: .song, playParams: nil, title: id, artist: artist) }
        queue.load([song("1", "Ana"), song("2", "Eva"), song("3", "Luz"), song("4", "Mar"), song("5", "Mar")], startingAt: 2, using: &random)
        queue.appendAutoplay([song("6", "Sol")])
        #expect(Autoplay.seeds(in: queue, ownOnly: true).map(\.id) == ["5", "3", "2"])
        #expect(Autoplay.seeds(in: queue, ownOnly: false).map(\.id) == ["6", "5", "3"])
        #expect(Autoplay.recording("Faro (Remastered 2011)", "Ana & Eva") == Autoplay.recording("Faro", "Ana"))
        #expect(Autoplay.recording("Faro (Live)", "Ana") != Autoplay.recording("Faro", "Ana"))
    }
}
