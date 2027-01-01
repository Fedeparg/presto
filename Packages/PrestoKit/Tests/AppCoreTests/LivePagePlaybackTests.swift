import Foundation
@testable import PrestoUI
import Store
import Testing

@testable import AppCore
@testable import Engine
@testable import EngineTestSupport

/// Las órdenes de reproducir que da la interfaz, con páginas de un servidor de mentira.
@MainActor
@Suite("Reproducir desde las páginas")
struct LivePagePlaybackTests {
    let music = FakeAppleMusic()
    let store = LocalStore.inMemory()
    let clock = ManualClock()
    let backend: FakeBackend
    let source: LivePageSource
    let player: PlayerCoordinator
    let album = Route.album(id: "l.1", library: true)

    init() {
        backend = FakeBackend(clock: clock)
        let access = makeAccess(music.server, store: store)
        source = LivePageSource(access: access, cache: store.responses, library: makeLibrary(store, access: access))
        player = PlayerCoordinatorTests.makeCoordinator(backend: backend, store: store, box: .init(), clock: clock)
        source.player = player
    }

    private var bar: PlayerBarModel { player.bar }

    private func wait(_ what: Comment, until condition: () -> Bool) async {
        await clock.wait(until: condition)
        #expect(condition(), what)
    }

    @discardableResult
    private func loadAlbum(_ route: Route? = nil) async -> [TrackRow] {
        var rows: [TrackRow] = []
        for await state in source.states(for: route ?? album) {
            if case .detail(_, let tracks, _) = state.content, !state.isRefreshing {
                rows = tracks
                break
            }
        }
        return rows
    }

    @Test("Una tarjeta de álbum sin abrir: enseña la tarjeta cargando, pide el álbum y lo reproduce")
    func cardNotLoaded() async {
        let card = MediaCard(id: "c", title: "Tarjeta", subtitle: "Artista", route: album)
        source.play(card)
        #expect(bar.nowPlaying?.title == "Tarjeta")
        #expect(bar.nowPlaying?.isLoading == true)
        await wait("suena la primera canción del álbum") { bar.nowPlaying?.title != "Tarjeta" && bar.nowPlaying != nil }
        #expect(bar.queue.current != nil)
        #expect(bar.queue.upcoming.count == 1)
        #expect(bar.queue.sourceTitle == "Disco")
        #expect(bar.nowPlaying?.trackIDs == ["i.1", card.markID])
        // Sigue siendo lo que se puso con esa tarjeta aunque cambie de canción, y hasta poner otra cosa.
        bar.actions.next?()
        #expect(bar.nowPlaying?.trackIDs.last == card.markID && bar.nowPlaying?.trackIDs.first != "i.1")
        source.playAll(in: album, shuffled: false)
        #expect(bar.nowPlaying?.trackIDs == ["i.1"])
    }

    @Test("Las canciones más escuchadas de un artista suenan en orden, sin pedir ninguna página")
    func artistSongs() {
        let rows = ["11", "12", "13"].map { TrackRow(id: $0, title: "Canción \($0)", artist: "Ana") }
        let card = MediaCard(id: "top-songs:1", title: "Ana", playable: .tracks(rows))
        source.play(card)
        #expect(bar.nowPlaying?.trackIDs == ["11", "a.11", card.markID])
        #expect(bar.queue.upcoming.map(\.title) == ["Canción 12", "Canción 13"] && bar.queue.sourceTitle == "Ana")
        #expect(music.server.received.isEmpty)
    }

    @Test("Varias elegidas en un álbum: la cola son ellas, en su orden y con la carátula del álbum")
    func severalRows() async {
        let rows = await loadAlbum()
        source.play([rows[1], TrackRow(id: "88", title: "Retirada", artist: "Ana", isPlayable: false), rows[0]], in: album)
        #expect(bar.nowPlaying?.trackIDs == ["i.2"])
        #expect(bar.queue.upcoming.count == 1 && bar.queue.sourceTitle == "Disco")
        // Lo mismo que si se hubiera puesto la página entera.
        let artwork = bar.queue.upcoming.first?.artwork
        source.playAll(in: album, shuffled: false)
        #expect(bar.queue.current?.artwork == artwork)
    }

    /// Ordenada o filtrada por el usuario, la cola es lo que se ve y no la página.
    @Test("Una lista ordenada suena en el orden en que se ve, desde la que se pulsa")
    func arrangedList() async {
        let rows = await loadAlbum(), last = TrackRow(id: "99", title: "Última", artist: "Ana")
        source.play([last, rows[1], rows[0]], from: rows[1], shuffled: false, in: album, as: ListArrangement())
        #expect(bar.nowPlaying?.trackIDs == ["i.2"] && bar.queue.history.map(\.title) == ["Última"] && bar.queue.sourceTitle == "Disco")
        #expect(bar.queue.upcoming.map(\.title) == [rows[0].title])
        source.play([last, rows[1]], from: nil, shuffled: false, in: album, as: ListArrangement())
        #expect(bar.nowPlaying?.title == "Última" && bar.queue.upcoming.count == 1)
        source.play([last, rows[1], rows[0]], from: nil, shuffled: true, in: album, as: ListArrangement())
        #expect(bar.nowPlaying?.isShuffled == true && bar.queue.upcoming.count == 2)
    }

    @Test("Varias a la cola: juntas detrás de la que suena, o al final; sin cola, suenan ellas")
    func enqueueingSeveralRows() {
        func rows(_ ids: String...) -> [TrackRow] { ids.map { TrackRow(id: $0, title: $0, artist: "Ana") } }
        source.enqueue(rows("11", "12"), in: .home, next: true)
        #expect(bar.nowPlaying?.title == "11" && bar.queue.upcoming.map(\.title) == ["12"] && bar.queue.sourceTitle == nil)
        source.enqueue(rows("13", "14"), in: .home, next: true)
        source.enqueue(rows("15", "16"), in: .home, next: false)
        #expect(bar.nowPlaying?.title == "11")
        #expect(bar.queue.upcoming.map(\.title) == ["13", "14", "12", "15", "16"])
    }

    @Test("Una tarjeta de un álbum ya guardado suena en la misma llamada")
    func cardAlreadyLoaded() async {
        _ = await loadAlbum()
        source.play(MediaCard(id: "c", title: "Tarjeta", route: album))
        #expect(bar.nowPlaying?.trackIDs == ["i.1", "card:c"])
        #expect(bar.nowPlaying?.isLoading == true)
    }

    @Test("Una tarjeta que no trae nada devuelve la barra a como estaba")
    func cardWithNothing() async {
        source.play(MediaCard(id: "c", title: "No existe", route: .album(id: "l.404", library: true)))
        #expect(bar.nowPlaying?.title == "No existe")
        await wait("la barra se retira") { bar.nowPlaying == nil }
    }

    @Test("Pulsar una canción mientras carga una tarjeta gana la canción")
    func rowBeatsPendingCard() async throws {
        let rows = await loadAlbum()
        try #require(rows.count == 2)
        let missing = Route.album(id: "l.404", library: true)
        source.play(MediaCard(id: "c", title: "Lenta", route: missing))
        source.play(rows[1], in: album)
        #expect(bar.nowPlaying?.trackIDs == ["i.2"])
        for await state in source.states(for: missing) where state.errorMessage != nil { break }
        await clock.advance(milliseconds: 300)
        #expect(bar.nowPlaying?.trackIDs == ["i.2"])
    }

    enum Order: CaseIterable { case row, page, card }

    /// La tarjeta tiene canciones y llegan de verdad después: si nadie la cancela, suenan ellas.
    @Test("Una tarjeta que se estaba cargando no pisa lo que se pone después", arguments: Order.allCases)
    func laterOrderBeatsPendingCard(order: Order) async {
        let other = Route.album(id: "l.2", library: true)
        await loadAlbum(other)
        source.play(MediaCard(id: "c", title: "Lenta", route: album))
        #expect(bar.nowPlaying?.title == "Lenta")
        switch order {
        case .row: source.play(TrackRow(id: "77", title: "Suelta", artist: "Ana"), in: .home)
        case .page: source.playAll(in: other, shuffled: false)
        case .card: source.play(Self.songs)
        }
        let expected = switch order {
        case .row: "77"
        case .page: "i.21"
        case .card: "11"
        }
        #expect(bar.nowPlaying?.trackIDs.first == expected)
        #expect(await loadAlbum().count == 2, "las canciones de la tarjeta han llegado")
        for _ in 0..<50 { await Task.yield() }
        #expect(bar.nowPlaying?.trackIDs.first == expected)
    }

    enum BarOrder: CaseIterable { case next, previous, entry }

    /// Lo mismo desde la barra y desde la cola, con algo sonando antes de pulsar la tarjeta.
    @Test("Ni pisa lo que se elige después en la barra o en la cola", arguments: BarOrder.allCases)
    func barOrderBeatsPendingCard(order: BarOrder) async throws {
        let other = Route.album(id: "l.2", library: true)
        await loadAlbum(other)
        source.playAll(in: other, shuffled: false)
        if order == .previous { bar.actions.next?() }
        source.play(MediaCard(id: "c", title: "Lenta", route: album))
        #expect(bar.nowPlaying?.title == "Lenta")
        switch order {
        case .next: bar.actions.next?()
        case .previous: bar.actions.previous?()
        case .entry: bar.actions.playEntry?(try #require(bar.queue.upcoming.first).id)
        }
        let expected = order == .previous ? "i.21" : "i.22"
        #expect(bar.nowPlaying?.trackIDs.first == expected)
        #expect(await loadAlbum().count == 2, "las canciones de la tarjeta han llegado")
        for _ in 0..<50 { await Task.yield() }
        #expect(bar.nowPlaying?.trackIDs.first == expected && bar.nowPlaying?.isPlaying == true)
    }

    @Test("«Siguiente» en la última canción no hace nada, y la tarjeta acaba sonando")
    func nextOnTheLastSongKeepsThePendingCard() async {
        source.play(Self.songs)
        bar.actions.next?()
        bar.actions.next?()
        source.play(MediaCard(id: "c", title: "Lenta", route: album))
        bar.actions.next?()
        #expect(bar.nowPlaying?.title == "Lenta")
        await loadAlbum()
        for _ in 0..<50 { await Task.yield() }
        #expect(bar.nowPlaying?.trackIDs.first == "i.1")
    }

    @Test("Con la cola vacía, añadir una canción no quita la tarjeta que se está cargando: va detrás; y si no trae nada, suena ella", arguments: [true, false])
    func enqueueingOnAnEmptyQueueWaitsForThePendingCard(exists: Bool) async {
        source.play(MediaCard(id: "c", title: "Lenta", route: exists ? album : .album(id: "l.404", library: true)))
        source.playLast(TrackRow(id: "77", title: "Suelta", artist: "Ana"), in: .home)
        #expect(bar.nowPlaying?.title == "Lenta" && order.isEmpty)
        await wait("está todo") { !order.isEmpty }
        #expect(order == (exists ? ["i.1", "i.2", "77"] : ["77"]))
        await wait("suena") { backend.isPlaying }
        #expect(bar.nowPlaying?.trackIDs.first == order.first)
    }

    /// Ordenar la cola no cambia lo que suena: la tarjeta sigue su curso, y la barra la sigue enseñando.
    @Test("Lo que no cambia lo que suena no la cancela", arguments: [true, false])
    func otherOrdersKeepThePendingCard(removes: Bool) async throws {
        let other = Route.album(id: "l.2", library: true)
        await loadAlbum(other)
        source.playAll(in: other, shuffled: false)
        source.play(MediaCard(id: "c", title: "Lenta", route: album))
        if removes { bar.actions.removeEntry?(try #require(bar.queue.upcoming.first).id) } else { bar.actions.toggleShuffle?() }
        #expect(bar.nowPlaying?.title == "Lenta" && bar.nowPlaying?.isLoading == true)
        await loadAlbum()
        for _ in 0..<50 { await Task.yield() }
        #expect(bar.nowPlaying?.trackIDs.first.map(["i.1", "i.2"].contains) == true)
    }

    // MARK: Añadir a la cola lo que hay que pedir

    private static let late = Route.album(id: "l.1", library: true)
    private static let cached = Route.album(id: "l.2", library: true)
    private func card(_ route: Route) -> MediaCard { MediaCard(id: "c", title: "Disco", route: route) }
    private func row(_ id: String) -> TrackRow { TrackRow(id: id, title: "Canción \(id)", artist: "Ana") }
    /// Lo que suena y lo que viene, por sus identificadores.
    private var order: [String] { ([player.engine?.queue.current].compactMap(\.self) + (player.engine?.queue.upcoming ?? [])).map(\.track.id) }

    @Test("Lo que se añade a la cola queda en el orden en que se ha pulsado, aunque lo primero tarde", arguments: [true, false])
    func additionsKeepTheirOrder(next: Bool) async {
        await loadAlbum(Self.cached)
        source.play(card(Self.cached))
        source.enqueue(card(Self.late), next: next)
        source.enqueue(card(Self.cached), next: next)
        if next { source.playNext(row("77"), in: .home) } else { source.playLast(row("77"), in: .home) }
        #expect(order == ["i.21", "i.22"], "el primero aún se está pidiendo")
        await wait("está todo") { order.count == 7 }
        // «A continuación» va siempre justo detrás de la que suena, así que lo último que se pulsa es lo primero.
        #expect(order == (next ? ["i.21", "77", "i.21", "i.22", "i.1", "i.2", "i.22"] : ["i.21", "i.22", "i.1", "i.2", "i.21", "i.22", "77"]))
    }

    @Test("Si lo primero no llega, se avisa y lo demás entra igual")
    func failedAdditionDoesNotBlockTheRest() async {
        let messages = messages()
        await loadAlbum(Self.cached)
        source.play(card(Self.cached))
        source.enqueue(card(.album(id: "l.404", library: true)), next: false)
        source.enqueue(card(Self.late), next: false)
        await wait("está lo que sí ha llegado") { order.count == 4 }
        #expect(order == ["i.21", "i.22", "i.1", "i.2"])
        #expect(messages.all.count == 2 && messages.all.last == LibraryNotice.queued(2, next: false).message, "el fallo, y lo que sí ha entrado")
    }

    @Test("Con la cola vacía suena al llegar; si entretanto se ha abierto un vídeo, queda lista sin sonar", arguments: [true, false])
    func lateAdditionOnAnEmptyQueue(opensVideo: Bool) async {
        let messages = messages()
        source.enqueue(card(Self.late), next: true)
        // Lo que hace un vídeo al abrirse.
        if opensVideo { player.cancelLoading() }
        await wait("ha llegado") { bar.nowPlaying != nil }
        #expect(order.count == 2 && bar.nowPlaying?.trackIDs.first == "i.1")
        #expect(bar.queue.sourceTitle == "Disco" && bar.queue.upcoming.count == 1)
        #expect(bar.nowPlaying?.isPlaying == !opensVideo)
        await clock.advance(milliseconds: 500)
        #expect(backend.isPlaying == !opensVideo)
        guard opensVideo else { return }
        bar.actions.togglePlayPause?()
        await wait("suena al pulsar reproducir") { backend.isPlaying }
        #expect(bar.nowPlaying?.trackIDs.first == "i.1")
        await wait("se dice") { !opensVideo || !messages.all.isEmpty }
        #expect(messages.all == (opensVideo ? [LibraryNotice.queued(2, next: true).message] : []), "si suena, ya se oye")
    }

    @Test("Lo que se añade con una tarjeta cargando va detrás de sus canciones")
    func additionsWaitForThePendingCard() async {
        await loadAlbum(Self.cached)
        source.play(card(Self.cached))
        source.play(card(Self.late))
        source.playNext(row("77"), in: .home)
        source.enqueue(card(Self.cached), next: false)
        #expect(order == ["i.21", "i.22"])
        await wait("suena la tarjeta") { order.first == "i.1" }
        #expect(order == ["i.1", "77", "i.2", "i.21", "i.22"])
    }

    @Test("Si la tarjeta no llega a sonar, va a la cola que había")
    func additionsSurviveACancelledCard() async {
        await loadAlbum(Self.cached)
        source.play(card(Self.cached))
        source.play(card(Self.late))
        source.playNext(row("77"), in: .home)
        // Pausar mientras carga la descarta.
        bar.actions.togglePlayPause?()
        #expect(order == ["i.21", "77", "i.22"])
        #expect(bar.queue.upcoming.first?.title == "Canción 77")
    }

    @Test("Al cambiar de cuenta no llega nada de lo que se había pedido", arguments: [true, false])
    func accountChangeDropsAdditions(another: Bool) async {
        source.enqueue(card(Self.late), next: true)
        if another { player.forgetAccount() } else { player.cancelAdditions() }
        await loadAlbum()
        for _ in 0..<50 { await Task.yield() }
        #expect(order.isEmpty && bar.nowPlaying == nil)
        // Y lo siguiente ya no espera a nadie.
        source.enqueue(card(Self.late), next: true)
        #expect(order == ["i.1", "i.2"])
    }

    @Test("Pulsar una fila que no se puede reproducir no deja la tarjeta cargando para siempre")
    func unplayableRowKeepsThePendingCard() async {
        source.play(MediaCard(id: "c", title: "Lenta", route: album))
        source.play(TrackRow(id: "88", title: "Retirada", artist: "Ana", isPlayable: false), in: .home)
        await loadAlbum()
        for _ in 0..<50 { await Task.yield() }
        #expect(bar.nowPlaying?.trackIDs.first == "i.1")
    }

    @Test("El botón de un artista pone su emisora y queda marcada para poder pausarla")
    func artistStation() async {
        let card = MediaCard(id: "ra.a-1", title: "Artista", route: .station(id: "ra.a-1"), playable: .station(id: "ra.a-1", isLive: false))
        source.play(card)
        #expect(bar.nowPlaying?.trackIDs == [card.id, card.markID])
        await wait("suena") { bar.nowPlaying?.isLoading == false }
        #expect(bar.nowPlaying?.isPlaying == true)
        bar.actions.togglePlayPause?()
        #expect(bar.nowPlaying?.isPlaying == false)
        #expect(bar.nowPlaying?.trackIDs == [card.id, card.markID])
    }

    // MARK: Emisoras de una canción o de un artista

    private static let artist = LibraryTarget.card(MediaCard(id: "11", title: "Ana", shape: .circle, route: .artist(id: "11", library: false)))

    @Test("Crear emisora: enseña de quién es mientras llega, y suena la de Apple", arguments: [("11", "ra.11", false), ("12", "ra.12", false), ("11", "ra.11", true)])
    func createsAStation(id: String, station: String, isArtist: Bool) async {
        let messages = messages(), target = isArtist ? Self.artist : .track(row(id), route: .home)
        let seed = source.links(of: target).station
        #expect(seed == (isArtist ? .artist(id) : .song(id)))
        guard let seed else { return }
        source.createStation(from: seed, of: target)
        #expect(bar.nowPlaying?.isLoading == true && bar.nowPlaying?.title == (isArtist ? "Ana" : "Canción \(id)"))
        await wait("suena la emisora") { bar.nowPlaying?.trackIDs.first == station && bar.nowPlaying?.isLoading == false }
        #expect(bar.nowPlaying?.isPlaying == true && bar.queue.upcoming.isEmpty)
        await wait("se dice") { !messages.all.isEmpty }
        #expect(messages.all == [LibraryNotice.stationPlaying("Emisora \(station)").message])
    }

    @Test("Si Apple no tiene la emisora, o falla, se dice y sigue lo que sonaba", arguments: ["13", "14"])
    func stationThatIsNotThere(id: String) async {
        let messages = messages()
        source.play(row("77"), in: .home)
        await wait("suena") { bar.nowPlaying?.isLoading == false }
        source.createStation(from: .song(id), of: .track(row(id), route: .home))
        await wait("se avisa") { !messages.all.isEmpty }
        #expect(messages.all.count == 1 && messages.all[0].hasPrefix(Strings.text(id == "13" ? "error.noStation" : "error.station")))
        #expect(bar.nowPlaying?.trackIDs.first == "77" && bar.nowPlaying?.isPlaying == true)
    }

    @Test("Si mientras llega se pone otra cosa, la emisora ya no entra")
    func stationArrivesLate() async {
        source.createStation(from: .song("11"), of: .track(row("11"), route: .home))
        source.play(row("77"), in: .home)
        for _ in 0..<50 { await turn() }
        #expect(bar.nowPlaying?.trackIDs.first == "77")
    }

    /// La respuesta puede estar ya aquí cuando se pone otra cosa: entonces cancelar no la para.
    @Test("Ni si Apple ya había contestado al poner otra cosa, y de su fallo tampoco se avisa", arguments: [true, false])
    func stationAnsweredBeforeTheOtherOrder(exists: Bool) async {
        let messages = messages(), (answer, arrive) = AsyncStream<Void>.makeStream()
        var hasArrived = false
        source.createStation(showing: MediaCard(id: "s", title: "Emisora")) {
            // En una tarea suya, que no se entera de la cancelación.
            await Task { for await _ in answer {} }.value
            hasArrived = true
            return exists ? Self.station : nil
        }
        source.play(row("77"), in: .home)
        await wait("suena") { bar.nowPlaying?.isLoading == false }
        arrive.finish()
        await wait("ha llegado") { hasArrived }
        for _ in 0..<50 { await turn() }
        #expect(bar.nowPlaying?.trackIDs.first == "77" && bar.nowPlaying?.isPlaying == true)
        #expect(messages.all.isEmpty)
    }

    @Test("Un vídeo, un álbum o lo que no está en el catálogo no tienen emisora")
    func withoutStation() {
        var video = row("11")
        video.isVideo = true
        for target in [LibraryTarget.track(video, route: .home), .track(row("i.9"), route: .home), .card(card(album)), .card(card(.playlist(id: "pl.1", library: false)))] {
            #expect(source.links(of: target).station == nil)
        }
    }

    // MARK: Cuando no llega a sonar

    private static let station = MediaCard(id: "ra.a-1", title: "Emisora", playable: .station(id: "ra.a-1", isLive: false))
    private static let songs = MediaCard(id: "top-songs:1", title: "Ana", playable: .tracks([TrackRow(id: "11", title: "Una", artist: "Ana"), TrackRow(id: "12", title: "Dos", artist: "Ana")]))

    @MainActor final class Messages { var all: [String] = [] }

    private func messages() -> Messages {
        let messages = Messages(), stream = source.libraryNotices()
        Task { for await notice in stream { messages.all.append(notice.message) } }
        return messages
    }

    @Test("Si la emisora de un artista falla, suenan sus canciones y no se avisa")
    func artistFallsBackToTheSongs() async {
        let messages = messages()
        backend.refused = ["ra.a-1"]
        source.play(Self.station, orElse: [Self.songs])
        #expect(bar.nowPlaying?.trackIDs.first == "ra.a-1")
        await wait("suena la canción") { bar.nowPlaying?.trackIDs.first == "11" && bar.nowPlaying?.isLoading == false }
        #expect(bar.nowPlaying?.isPlaying == true && bar.nowPlaying?.trackIDs.last == Self.songs.markID)
        #expect(bar.queue.upcoming.map(\.title) == ["Dos"])
        // Ya suena: un fallo posterior no vuelve a probar nada.
        #expect(player.fallback == nil && messages.all.isEmpty)
    }

    @Test("Si no arranca ninguna, se avisa una vez y queda en pausa")
    func artistWithNothingThatPlays() async {
        let messages = messages()
        backend.refused = ["ra.a-1", "11"]
        source.play(Self.station, orElse: [Self.songs])
        await wait("avisa") { !messages.all.isEmpty }
        await clock.advance(milliseconds: 200)
        #expect(messages.all == [Strings.text("error.playback")])
        #expect(bar.nowPlaying?.isPlaying == false && bar.nowPlaying?.trackIDs.first == "11")
    }

    @Test("Si puede ser la cuenta sonando en otro sitio, solo se prueba una más; si no, todas")
    func fewTriesWhenTheAccountMayBeBusy() async {
        for (error, tries) in [(PlayerError.notLoaded(title: ""), 2), (.timedOut(title: ""), 2), (.notPlayable(title: ""), 4)] {
            let messages = messages()
            backend.playError = error
            backend.clearLog()
            let others = (1...3).map { MediaCard(id: "top-songs:\($0)", title: "Ana", playable: .tracks([TrackRow(id: "\($0)1", title: "Una", artist: "Ana")])) }
            source.play(Self.station, orElse: others)
            await wait("avisa") { !messages.all.isEmpty }
            await clock.advance(milliseconds: 3000)
            #expect(backend.log.count { $0.hasPrefix("cola") } == tries)
            #expect(messages.all == [ErrorText.describe(error)])
        }
    }

    @Test("Sin suscripción no se prueba lo demás: se dice por qué")
    func artistWithoutSubscription() async {
        let messages = messages()
        backend.playError = PlayerError.noSubscription
        source.play(Self.station, orElse: [Self.songs])
        await wait("avisa") { !messages.all.isEmpty }
        #expect(messages.all == [Strings.text("error.subscription")] && bar.nowPlaying?.trackIDs.first == "ra.a-1")
    }

    @Test("Si el usuario pone otra cosa entretanto, la reserva se olvida")
    func anotherOrderForgetsTheFallback() async throws {
        let rows = await loadAlbum()
        try #require(rows.count == 2)
        source.play(Self.station, orElse: [Self.songs])
        backend.refused = ["i.2"]
        source.play(rows[1], in: album)
        await wait("falla") { bar.nowPlaying?.isPlaying == false }
        await clock.advance(milliseconds: 200)
        #expect(bar.nowPlaying?.trackIDs == ["i.2"])
    }

    @Test("Un álbum del que no llega nada también cae a la reserva")
    func missingAlbumFallsBack() async {
        source.play(MediaCard(id: "c", title: "No existe", route: .album(id: "l.404", library: true)), orElse: [Self.songs])
        await wait("suenan las canciones") { bar.nowPlaying?.trackIDs.first == "11" }
    }

    @Test("La tarjeta de una emisora suena sin pedir ninguna página")
    func stationCard() {
        source.play(MediaCard(id: "s", title: "Radio", route: .station(id: "ra.9")))
        #expect(bar.nowPlaying?.title == "Radio")
        #expect(bar.nowPlaying?.isStation == true)
        #expect(music.server.received.isEmpty)
    }

    @Test("Reproducir y aleatorio de la cabecera, y los dos «añadir a la cola»")
    func headerAndMenu() async throws {
        let rows = await loadAlbum()
        try #require(rows.count == 2)
        source.playAll(in: album, shuffled: false)
        #expect(bar.nowPlaying?.trackIDs == ["i.1"])
        #expect(bar.nowPlaying?.isShuffled == false)
        source.playLast(rows[0], in: album)
        source.playNext(rows[1], in: album)
        #expect(bar.queue.upcoming.count == 3)
        #expect(bar.queue.upcoming.first?.title == rows[1].title)
        #expect(bar.queue.upcoming.last?.title == rows[0].title)

        source.playAll(in: album, shuffled: true)
        #expect(bar.nowPlaying?.isShuffled == true)
        #expect(bar.queue.upcoming.count == 1)
    }

    @Test("Aleatorio desde una tarjeta sin abrir: la enseña mientras llega y suena entero y barajado")
    func shuffledCard() async {
        let card = MediaCard(id: "c", title: "Tarjeta", route: album)
        source.shuffle(card)
        #expect(bar.nowPlaying?.title == "Tarjeta" && bar.nowPlaying?.isLoading == true)
        await wait("suena") { bar.queue.current != nil }
        #expect(bar.nowPlaying?.isShuffled == true && bar.queue.upcoming.count == 1)
        #expect(bar.nowPlaying?.trackIDs.last == card.markID, "su botón sabe que suena lo suyo")
        // Y con la página ya guardada, en el acto.
        source.play(MediaCard(id: "s", title: "Radio", route: .station(id: "ra.9")))
        source.shuffle(card)
        #expect(bar.nowPlaying?.isShuffled == true && bar.queue.upcoming.count == 1)
    }

    @Test("Una tarjeta de canción suena ella sola, sin pedir ninguna página")
    func songCard() {
        let row = TrackRow(id: "1440857781", title: "Canción", artist: "Artista", durationMs: 200_000)
        source.play(MediaCard(id: row.id, title: row.title, subtitle: row.artist, playable: .track(row)))
        #expect(bar.nowPlaying?.title == "Canción")
        #expect(bar.nowPlaying?.isLoading == true)
        #expect(bar.queue.upcoming.isEmpty)
        #expect(music.server.received.isEmpty)
    }

    @Test("Una emisora del catálogo se reproduce por lo que dice la tarjeta, tenga o no destino")
    func catalogStationCard() {
        source.play(MediaCard(id: "ra.7", title: "En directo", playable: .station(id: "ra.7", isLive: true)))
        #expect(bar.nowPlaying?.title == "En directo")
        #expect(bar.nowPlaying?.isLive == true)
        #expect(music.server.received.isEmpty)
    }

    @Test("Una tarjeta sin destino no hace nada")
    func cardWithoutRoute() {
        source.play(MediaCard(id: "x", title: "Suelta"))
        #expect(bar.nowPlaying == nil)
    }
}
