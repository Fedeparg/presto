import Foundation
import LibrarySync
import LibraryTestSupport
import MusicAPI
import PrestoUI
import Store
import Synchronization
import Testing
@testable import AppCore

// Todo contra un servidor de mentira: ninguna de estas pruebas sale a la red ni toca una cuenta.

/// Lo que Apple tiene marcado, por ruta de `ratings`.
private final class FakeRatings: Sendable {
    struct State {
        var favorites: [String: Set<String>] = [:]
        var disliked: Set<String> = []
        var status = 200
        var writeStatus = 202
        /// Lo que contesta a cada escritura, por orden. Después, `writeStatus`.
        var nextWrites: [Int] = []
        /// Las escrituras no se contestan hasta que se abre, para mirar lo que se ve mientras.
        var writeGate: Gate?
        var gate: Gate?
        /// Each question waits for its own, in the order they arrive.
        var isOneByOne = false
        var held: [Gate] = []
    }

    let state: Mutex<State>

    init(songs: Set<String> = [], library: Set<String> = [], artists: Set<String> = []) {
        state = Mutex(State(favorites: ["songs": songs, "library-songs": library, "artists": artists]))
    }

    func reply(_ url: URL) -> StubServer.Reply {
        state.withLock { state in
            // Una playlist recién creada: Apple contesta con el identificador que le da.
            if url.path == "/v1/me/library/playlists" { return .json(["data": [["id": "p.nueva", "type": "library-playlists"]]]) }
            guard url.path.hasPrefix("/v1/me/ratings/"), !ids(url).isEmpty else {
                return .init(status: state.nextWrites.isEmpty ? state.writeStatus : state.nextWrites.removeFirst(), body: Data(), gate: state.writeGate)
            }
            guard state.status == 200 else { return .init(status: state.status, gate: state.gate) }
            let type = url.lastPathComponent
            // Como Apple: solo vuelven los que tienen valoración.
            let rated = ids(url).compactMap { id -> [String: Any]? in
                let value = state.favorites[type]?.contains(id) == true ? 1 : state.disliked.contains(id) ? -1 : 0
                return value == 0 ? nil : ["id": id, "type": "ratings", "attributes": ["value": value]]
            }
            var reply = StubServer.Reply.json(["data": rated])
            reply.gate = state.gate
            if state.isOneByOne {
                let gate = Gate()
                state.held.append(gate)
                reply.gate = gate
            }
            return reply
        }
    }
}

private func ids(_ url: URL) -> [String] {
    let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "ids" }?.value
    return query?.split(separator: ",").map(String.init) ?? []
}

@MainActor
private struct App {
    let store = LocalStore.inMemory()
    let ratings: FakeRatings
    let stub: StubServer
    let editor: LibraryEditor
    let pages: LivePageSource
    let service: LibraryService

    init(_ ratings: FakeRatings, songs: Int = 6, isEnabled: Bool = true) async throws {
        self.ratings = ratings
        stub = StubServer { url, _ in ratings.reply(url) }
        try store.state.set(testContext, for: .apiContext)
        let stub = stub
        let access = APIAccess(state: store.state, preferredLanguages: ["es-ES"]) { context in
            MusicAPIClient(
                developerTokens: FakeTokens(), userTokens: FakeTokens(), storefront: context?.storefront, language: context?.language, session: stub.session,
                retryPolicy: RetryPolicy(rateLimitRetries: 0, transientRetries: 0, baseDelay: 0.01, maximumDelay: 0.05), allowsWrites: isEnabled
            )
        }
        let fake = LibraryTestSupport.FakeAppleMusic(.small(songs: songs, albums: 2, artists: 2))
        service = LibraryService(store: store.library, transport: fake)
        try await LibrarySynchronizer(library: store.library, transport: fake).sync()
        editor = LibraryEditor(library: service, transport: AppLibraryTransport(access: access), editing: .fixed(isEnabled))
        pages = LivePageSource(access: access, cache: store.responses, library: service)
        pages.editor = editor
    }

    var feed: FavoriteFeed { pages.favoriteFeed }
    var marks: FavoriteMarks { feed.marks }
    var asked: [URL] { stub.received.filter { $0.path.hasPrefix("/v1/me/ratings/") && !ids($0).isEmpty } }
    var writes: [String] {
        zip(stub.methods, stub.received).filter { $0.0 != "GET" }.map { method, url in
            let ids = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name.hasPrefix("ids") }
            return "\(method) \(url.path) \(ids?.name ?? "")=\(ids?.value ?? "")"
        }
    }

    /// La biblioteca ya es de esta cuenta. Si no, la primera orden la apunta y se olvida lo que se sabía.
    func claim() async throws { try await service.verifyAccount() }

    /// La biblioteca entera, como la tiene la página de Canciones.
    func rows() async -> [TrackRow] {
        for await state in pages.states(for: .librarySongs) {
            if !state.isRefreshing, case .tracks(_, let rows) = state.content { return rows }
        }
        return []
    }

    func show(_ rows: [TrackRow], from index: Int = 0, count: Int = 20) async {
        for index in index..<min(index + count, rows.count) { pages.loadFavorite(of: rows[index], at: index, in: .librarySongs) }
        await feed.idle()
    }

    func show(_ ids: String...) async {
        for id in ids { pages.loadFavorite(of: row(id), at: 0, in: .search) }
        await feed.idle()
    }
}

private func row(_ id: String) -> TrackRow { TrackRow(id: id, title: "x", artist: "y") }
private func song(_ id: String) -> LibraryTarget { .track(row(id), route: .search) }
private func album(_ id: String) -> MediaCard { MediaCard(id: id, title: "Disco", route: .album(id: id, library: id.hasPrefix("l."))) }
private func playlist(_ id: String) -> MediaCard { MediaCard(id: id, title: "Lista", route: .playlist(id: id, library: !id.hasPrefix("pl."))) }
private func artist(_ id: String) -> LibraryTarget { .card(MediaCard(id: id, title: "Ana", shape: .circle, route: .artist(id: id, library: false))) }

@MainActor
@Suite("Favoritos de lo que se ve")
struct FavoriteFeedTests {
    @Test func unaPeticiónPorCada300CancionesDeLaPágina() async throws {
        let app = try await App(FakeRatings(), songs: 700)
        let rows = await app.rows()
        #expect(rows.count == 700)
        await app.show(rows)
        try #require(app.asked.map(\.path) == ["/v1/me/ratings/songs"])
        #expect(ids(app.asked[0]).count == 300)
        // Las vecinas ya están preguntadas.
        await app.show(rows, from: 200)
        #expect(app.asked.count == 1)
        await app.show(rows, from: 290)
        #expect(app.asked.count == 2)
        await app.show(rows, from: 690)
        #expect(app.asked.map { ids($0).count } == [300, 300, 100])
        await app.show(rows)
        #expect(app.asked.count == 3)
    }

    /// Con la lista ordenada por el usuario, la fila que se ve no es la que tiene ese puesto en la página: se
    /// pregunta igual por las vecinas, y no de una en una.
    @Test func ordenadaPorElUsuarioTambiénSePreguntaPorLasVecinas() async throws {
        let app = try await App(FakeRatings(), songs: 700)
        let rows = await app.rows()
        app.pages.loadFavorite(of: rows[690], at: 0, in: .librarySongs)
        await app.feed.idle()
        #expect(app.asked.map { ids($0).count } == [100])
    }

    @Test func laEstrellaSaleEnTodasLasFormasDeLaMismaCanción() async throws {
        let app = try await App(FakeRatings(songs: ["91000000"]))
        for id in ["i.s1000000", "a.91000000", "91000000", "i.s1000001"] { app.pages.loadFavorite(of: row(id), at: 0, in: .search) }
        #expect(!app.marks.isFavorite(track: "91000000"), "no retiene el pintado")
        await app.feed.idle()
        #expect(app.asked.count == 1)
        for id in ["i.s1000000", "a.91000000", "91000000"] { #expect(app.marks.isFavorite(track: id)) }
        #expect(!app.marks.isFavorite(track: "i.s1000001"))
        // El menú dice lo mismo.
        #expect(app.pages.libraryMenu(for: song("i.s1000000"))?.isFavorite == true)
    }

    /// La estrella de la cabecera no espera a que Apple conteste por las canciones.
    @Test func cadaTipoSePreguntaALaVez() async throws {
        let ratings = FakeRatings(), gate = Gate()
        ratings.state.withLock { $0.gate = gate }
        let app = try await App(ratings)
        app.pages.loadFavorite(of: row("91000000"), at: 0, in: .search)
        app.feed.show(album("80000000"), at: 0, among: [album("80000000")])
        #expect(await eventuallyOnMain { Set(app.asked.map(\.path)) == ["/v1/me/ratings/songs", "/v1/me/ratings/albums"] })
        gate.open()
        await app.feed.idle()
        #expect(app.asked.count == 2)
    }

    /// Sorting by favorite asks about the whole list: a few requests at a time, and what is on screen goes ahead.
    @Test func sortingALongListAsksAFewAtATime() async throws {
        let app = try await App(FakeRatings(songs: ["500001", "502999"])), rows = (0..<3000).map { row("\(500_000 + $0)") }
        app.ratings.state.withLock { $0.isOneByOne = true }
        func songs() -> [URL] { app.asked.filter { $0.path == "/v1/me/ratings/songs" } }
        func answer(_ index: Int) { app.ratings.state.withLock { $0.held[index] }.open() }
        let sorted = Task { @MainActor in
            var all: [Set<String>] = []
            for await favorites in app.feed.favorites(among: rows) { all.append(favorites) }
            return all
        }
        #expect(await eventuallyOnMain { songs().count == 4 })
        await drain()
        #expect(songs().count == 4, "in flight at once")

        // Another kind has its own turns.
        app.feed.show(album("80"), at: 0, among: [album("80")])
        // And this one was going to be in the last request.
        app.pages.loadFavorite(of: rows[2999], at: 2999, in: .search)
        answer(0)
        #expect(await eventuallyOnMain { app.asked.count == 6 })
        await drain()
        #expect(songs().count == 5 && app.asked.count == 6, "one is answered, another goes out")
        #expect(ids(songs()[4]).contains("502999"), "it is on screen")

        for index in 1..<11 {
            #expect(await eventuallyOnMain { app.asked.count > index })
            answer(index)
        }
        #expect(await sorted.value == [[], ["500001", "502999"]])
        let asked = songs().flatMap(ids)
        #expect(songs().count == 10 && asked.count == 3000 && Set(asked).count == 3000, "each one is asked about once")
        #expect(app.marks.isFavorite(track: "502999") && !app.marks.isFavorite(track: "502998"))
    }

    @Test func loQueNoEstáEnElCatálogoSePreguntaPorLaBiblioteca() async throws {
        let app = try await App(FakeRatings(library: ["i.subida"]))
        await app.show("i.subida")
        #expect(app.asked.map(\.path) == ["/v1/me/ratings/library-songs"])
        #expect(app.marks.isFavorite(track: "i.subida"))
    }

    @Test func sugerirMenosNoEsFavorito() async throws {
        let ratings = FakeRatings()
        ratings.state.withLock { $0.disliked = ["500"] }
        let app = try await App(ratings)
        await app.show("500")
        #expect(app.asked.count == 1 && !app.marks.isFavorite(track: "500"))
        // Pero se sabe, se guarda y el menú lo dice.
        #expect(app.marks.isSuggestedLess(track: "500") && !app.marks.isSuggestedLess(track: "501"))
        #expect(app.pages.libraryMenu(for: song("500"))?.isSuggestedLess == true && app.pages.libraryMenu(for: song("500"))?.isFavorite == false)
        // Deshecho en otro sitio, deja de serlo.
        try await app.store.library.write { try $0.saveFavorites(.song, checked: ["500"], favorites: []) }
        #expect(try app.store.library.suggestedLess(.song).isEmpty)
    }

    /// Solo se puede en lo que está en el catálogo, y nunca en un vídeo ni en un artista.
    @Test func sugerirMenosSoloSeOfreceEnLoDelCatálogo() async throws {
        let app = try await App(FakeRatings())
        #expect(app.pages.libraryMenu(for: song("i.s1000000"))?.isSuggestedLess == false)
        #expect(app.pages.libraryMenu(for: song("i.subida"))?.isSuggestedLess == nil)
        #expect(app.pages.libraryMenu(for: .card(album("90")))?.isSuggestedLess == false && app.pages.libraryMenu(for: .card(playlist("pl.x")))?.isSuggestedLess == false)
        #expect(app.pages.libraryMenu(for: .card(playlist("p.suya")))?.isSuggestedLess == nil && app.pages.libraryMenu(for: artist("7"))?.isSuggestedLess == nil)
        var video = row("500")
        video.isVideo = true
        #expect(app.pages.libraryMenu(for: .track(video, route: .search))?.isSuggestedLess == nil)
        app.pages.editLibrary(.suggestLess(true), on: .track(video, route: .search))
        app.pages.editLibrary(.suggestLess(true), on: .card(playlist("p.suya")))
        app.pages.editLibrary(.suggestLess(true), on: artist("7"))
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.writes.isEmpty)
    }

    @Test func sugerirMenosYFavoritaSeExcluyen() async throws {
        let app = try await App(FakeRatings(songs: ["91000000"]))
        try await app.claim()
        await app.show("i.s1000000")
        let notices = app.pages.libraryNotices()
        func marks() -> [Bool] { [app.marks.isFavorite(track: "i.s1000000"), app.marks.isSuggestedLess(track: "i.s1000000")] }
        app.pages.editLibrary(.suggestLess(true), on: song("i.s1000000"))
        await app.editor.applied()
        #expect(marks() == [false, true], "se ve al volver")
        await app.editor.idle()
        app.pages.editLibrary(.setFavorite(true), on: song("i.s1000000"))
        await app.editor.applied()
        #expect(marks() == [true, false])
        await app.editor.idle()
        // Lo que había se quita antes: qué hace Apple con una sobre la otra no está comprobado.
        #expect(app.writes == [
            "DELETE /v1/me/favorites ids[songs]=91000000", "PUT /v1/me/ratings/songs/91000000 =", "DELETE /v1/me/ratings/songs/91000000 =", "POST /v1/me/favorites ids[songs]=91000000",
        ])
        // De cada orden, una sola cosa.
        #expect(await collect(notices, turns: 30) { _ in false }.map(\.message) == [LibraryNotice.suggestLessChanged(true), .favoriteChanged(true)].map(\.message))
        #expect(marks() == [true, false])
    }

    /// Lo mismo con un álbum y con una playlist: se sabe lo que dice Apple, se marca, se cambia por favorito y se deshace.
    @Test(arguments: [("albums", album("90")), ("playlists", playlist("pl.x"))])
    func sugerirMenosEnÁlbumesYPlaylists(_ kind: String, _ card: MediaCard) async throws {
        let ratings = FakeRatings()
        ratings.state.withLock { $0.disliked = [card.id] }
        let app = try await App(ratings)
        try await app.claim()
        app.pages.loadFavorite(of: card, at: 0, among: [card])
        await app.feed.idle()
        let target = LibraryTarget.card(card)
        func state() -> [Bool?] { [app.marks.isFavorite(card), app.marks.isSuggestedLess(card), app.pages.libraryMenu(for: target)?.isFavorite, app.pages.libraryMenu(for: target)?.isSuggestedLess] }
        #expect(app.asked.map(\.path) == ["/v1/me/ratings/\(kind)"] && state() == [false, true, false, true])

        app.pages.editLibrary(.suggestLess(false), on: target)
        await app.editor.applied()
        #expect(state() == [false, false, false, false])
        app.pages.editLibrary(.setFavorite(true), on: target)
        app.pages.editLibrary(.suggestLess(true), on: target)
        await app.editor.applied()
        #expect(state() == [false, true, false, true], "se ve al volver")
        await app.editor.idle()
        app.pages.editLibrary(.setFavorite(true), on: target)
        await app.editor.applied()
        #expect(state() == [true, false, true, false])
        await app.editor.idle()
        let id = card.id, rating = "/v1/me/ratings/\(kind)/\(id) =", favorite = "/v1/me/favorites ids[\(kind)]=\(id)"
        #expect(app.writes == ["DELETE \(rating)", "POST \(favorite)", "DELETE \(favorite)", "PUT \(rating)", "DELETE \(rating)", "POST \(favorite)"])
    }

    /// Si Apple no acepta la segunda de las dos órdenes, se repone lo que quitó la primera, y se dice una sola cosa.
    ///
    /// Los códigos son lo que contesta a cada petición. A un 500 no se sabe si la hizo: antes de reponer se deshace.
    @Test(arguments: [
        ([400], ["DELETE favorites"], [true, false], "edit.suggestLess"),
        ([202, 400], ["DELETE favorites", "PUT ratings", "POST favorites"], [true, false], "edit.suggestLess"),
        ([202, 500], ["DELETE favorites", "PUT ratings", "DELETE ratings", "POST favorites"], [true, false], "edit.suggestLess"),
        ([202, 400, 400], ["DELETE favorites", "PUT ratings", "POST favorites"], [false, false], "edit.favoriteLost"),
        ([202, 400, 500], ["DELETE favorites", "PUT ratings", "POST favorites"], [false, false], "edit.favoriteLost"),
    ]) func sugerirMenosRechazado(_ codes: [Int], _ orders: [String], _ expected: [Bool], _ message: String) async throws {
        try await expectRejection(.suggestLess(true), FakeRatings(songs: ["500"]), codes, orders, expected, message)
    }

    /// Lo mismo al revés: marcar como favorita una que tenía «Sugerir menos».
    @Test(arguments: [
        ([400], ["DELETE ratings"], [false, true], "edit.favorite"),
        ([202, 400], ["DELETE ratings", "POST favorites", "PUT ratings"], [false, true], "edit.favorite"),
        ([202, 500], ["DELETE ratings", "POST favorites", "DELETE favorites", "PUT ratings"], [false, true], "edit.favorite"),
        ([202, 400, 400], ["DELETE ratings", "POST favorites", "PUT ratings"], [false, false], "edit.suggestLessLost"),
    ]) func favoritaRechazadaConSugerirMenos(_ codes: [Int], _ orders: [String], _ expected: [Bool], _ message: String) async throws {
        let ratings = FakeRatings()
        ratings.state.withLock { $0.disliked = ["500"] }
        try await expectRejection(.setFavorite(true), ratings, codes, orders, expected, message)
    }

    private func expectRejection(_ command: LibraryCommand, _ ratings: FakeRatings, _ codes: [Int], _ orders: [String], _ expected: [Bool], _ message: String) async throws {
        let app = try await App(ratings)
        try await app.claim()
        await app.show("500")
        ratings.state.withLock { $0.nextWrites = codes }
        let notices = app.pages.libraryNotices()
        app.pages.editLibrary(command, on: song("500"))
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.writes.map { $0.split(separator: " ")[0] + ($0.contains("/ratings/") ? " ratings" : " favorites") } == orders)
        #expect([app.marks.isFavorite(track: "500"), app.marks.isSuggestedLess(track: "500")] == expected)
        #expect(try [app.store.library.isFavorite(.song, .init(id: "500")), app.store.library.isSuggestedLess(.song, .init(id: "500"))] == expected)
        let heard = await collect(notices, turns: 30) { _ in false }
        #expect(heard.count == 1 && heard.first?.isSpokenOnly == false, "un aviso, no dos")
        #expect(heard.first?.message.hasPrefix(Strings.text(message)) == true)
    }

    /// Lo que se pide después manda: si ya se ha deshecho a mano, la estrella no vuelve sola.
    @Test func loQueSePideDespuésNoSePisaAlReponer() async throws {
        let app = try await App(FakeRatings(songs: ["500"]))
        try await app.claim()
        await app.show("500")
        app.ratings.state.withLock { $0.nextWrites = [202, 400] }
        app.pages.editLibrary(.suggestLess(true), on: song("500"))
        app.pages.editLibrary(.suggestLess(false), on: song("500"))
        await app.editor.applied()
        await app.editor.idle()
        #expect(!app.writes.contains { $0.hasPrefix("POST") })
        #expect(!app.marks.isFavorite(track: "500") && !app.marks.isSuggestedLess(track: "500"))
    }

    /// Quitar una marca y poner la contraria sin esperar: si Apple no acepta lo primero, lo segundo no sale, que tendría las dos.
    @Test(arguments: [true, false]) func siNoSeQuitaUnaMarcaNoSePoneLaContraria(wasLess: Bool) async throws {
        let ratings = FakeRatings(songs: wasLess ? [] : ["500"])
        if wasLess { ratings.state.withLock { $0.disliked = ["500"] } }
        let app = try await App(ratings)
        try await app.claim()
        await app.show("500")
        // Apple contesta con las dos ya pedidas. Si lo hiciera antes, la segunda volvería a quitar la contraria, que es lo de abajo.
        let answer = Gate()
        app.ratings.state.withLock { ($0.nextWrites, $0.writeGate) = ([400], answer) }
        app.pages.editLibrary(wasLess ? .suggestLess(false) : .setFavorite(false), on: song("500"))
        app.pages.editLibrary(wasLess ? .setFavorite(true) : .suggestLess(true), on: song("500"))
        await app.editor.applied()
        answer.open()
        await app.editor.idle()
        func state() -> [Bool] { [app.marks.isFavorite(track: "500"), app.marks.isSuggestedLess(track: "500")] }
        #expect(app.writes.count == 1 && state() == [!wasLess, wasLess], "\(app.writes) \(state())")

        // Lo rechazado no estorba después.
        app.pages.editLibrary(wasLess ? .setFavorite(true) : .suggestLess(true), on: song("500"))
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.writes.count == 3 && state() == [wasLess, !wasLess])
    }

    /// Apple rechaza la orden mientras se lee cómo ha quedado: lo leído es de antes, y la estrella no se queda con ello.
    @Test func loLeídoAntesDelRechazoNoSeQuedaPuesto() async throws {
        let app = try await App(FakeRatings()), answer = Gate(), hasRead = Gate(), reading = Gate()
        try await app.claim()
        await app.show("500")
        app.ratings.state.withLock { ($0.nextWrites, $0.writeGate) = ([400], answer) }
        app.feed.read = { store in
            let saved = await FavoriteFeed.saved(in: store)
            hasRead.open()
            await reading.wait()
            return saved
        }
        var changes = 0
        let onFavoriteChange = app.editor.onFavoriteChange
        app.editor.onFavoriteChange = { onFavoriteChange?($0, $1); changes += 1 }
        app.pages.editLibrary(.setFavorite(true), on: song("500"))
        await hasRead.wait()
        #expect(changes == 1)
        answer.open()
        #expect(await eventuallyOnMain { changes == 2 }, "rechazada, con la lectura aún en marcha")
        reading.open()
        await app.editor.applied()
        await app.editor.idle()
        #expect(!app.marks.isFavorite(track: "500"))
        #expect(try !app.store.library.isFavorite(.song, .init(id: "500")))
    }

    /// Si lo segundo es lo que falla, lo primero se queda como se pidió.
    @Test func loQuitadoAPropósitoNoSeRepone() async throws {
        let ratings = FakeRatings()
        ratings.state.withLock { $0.disliked = ["500"] }
        let app = try await App(ratings)
        try await app.claim()
        await app.show("500")
        app.ratings.state.withLock { $0.nextWrites = [202, 400] }
        app.pages.editLibrary(.suggestLess(false), on: song("500"))
        app.pages.editLibrary(.setFavorite(true), on: song("500"))
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.writes.count == 2 && !app.marks.isFavorite(track: "500") && !app.marks.isSuggestedLess(track: "500"))
    }

    @Test func deshacerSugerirMenos() async throws {
        let ratings = FakeRatings()
        ratings.state.withLock { $0.disliked = ["500"] }
        let app = try await App(ratings)
        try await app.claim()
        await app.show("500")
        app.pages.editLibrary(.suggestLess(false), on: song("500"))
        await app.editor.applied()
        #expect(!app.marks.isSuggestedLess(track: "500"))
        await app.editor.idle()
        #expect(app.writes == ["DELETE /v1/me/ratings/songs/500 ="] && !app.marks.isFavorite(track: "500"))
    }

    @Test func deUnVídeoNoSePregunta() async throws {
        let app = try await App(FakeRatings())
        var video = row("500")
        video.isVideo = true
        app.pages.loadFavorite(of: video, at: 0, in: .search)
        await app.feed.idle()
        #expect(app.asked.isEmpty)
    }

    @Test func loQueNoEsUnaCanciónNoSePregunta() async throws {
        let app = try await App(FakeRatings())
        await app.show("raro-1")
        await app.show("raro-1")
        #expect(app.asked.isEmpty)
    }

    @Test func sinRedSeQuedaLoQueSeSabíaYNoInsiste() async throws {
        let ratings = FakeRatings()
        ratings.state.withLock { $0.status = 503 }
        let app = try await App(ratings)
        try await app.store.library.write { try $0.saveFavorites(.song, checked: ["500"], favorites: ["500"]) }
        for _ in 0..<3 { await app.show("500") }
        #expect(app.marks.isFavorite(track: "500"))
        #expect(app.asked.count == 1)
    }

    @Test func loQueSeDesmarcóEnOtroSitioDejaDeSerlo() async throws {
        let app = try await App(FakeRatings())
        try await app.store.library.write { try $0.saveFavorites(.song, checked: ["500"], favorites: ["500"]) }
        await app.show("500")
        #expect(!app.marks.isFavorite(track: "500"))
        #expect(try app.store.library.favorites(.song).isEmpty)
    }

    // MARK: Marcar

    @Test func marcarYDesmarcarSeVeAlVolver() async throws {
        let app = try await App(FakeRatings(songs: ["91000000"]))
        try await app.claim()
        await app.show("i.s1000000")
        // Se marcó en otro dispositivo: Presto también puede desmarcarla.
        app.pages.editLibrary(.setFavorite(false), on: song("i.s1000000"))
        await app.editor.applied()
        #expect(!app.marks.isFavorite(track: "i.s1000000"))
        app.pages.editLibrary(.setFavorite(true), on: song("i.s1000000"))
        await app.editor.applied()
        #expect(app.marks.isFavorite(track: "i.s1000000"))
        await app.editor.idle()
        #expect(app.writes == ["DELETE /v1/me/favorites ids[songs]=91000000", "POST /v1/me/favorites ids[songs]=91000000"])
    }

    @Test func siAppleLoRechazaLaEstrellaVuelveACómoEstaba() async throws {
        let ratings = FakeRatings()
        ratings.state.withLock { $0.writeStatus = 403 }
        let app = try await App(ratings)
        let notices = app.pages.libraryNotices()
        app.pages.editLibrary(.setFavorite(true), on: song("500"))
        app.pages.editLibrary(.setFavorite(true), on: artist("7"))
        await app.editor.applied()
        #expect(app.marks.isFavorite(track: "500") && app.marks.isFavorite(artist: "7"))
        await app.editor.idle()
        #expect(!app.marks.isFavorite(track: "500") && !app.marks.isFavorite(artist: "7"))
        #expect(await collect(notices, turns: 30) { _ in false }.count == 2)
    }

    /// Lo que se le dice a quien usa VoiceOver: que está hecho, cuando Apple lo acepta; o que no se ha podido.
    @Test(arguments: [202, 500]) func seAnunciaCuandoAppleContesta(_ status: Int) async throws {
        let app = try await App(FakeRatings()), answer = Gate()
        app.ratings.state.withLock { ($0.writeStatus, $0.writeGate) = (status, answer) }
        var heard: [LibraryNotice] = []
        let notices = app.pages.libraryNotices()
        let listening = Task { @MainActor in for await notice in notices { heard.append(notice) } }
        defer { listening.cancel() }
        app.pages.editLibrary(.setFavorite(true), on: song("500"))
        await app.editor.applied()
        #expect(await eventually { @MainActor in app.writes.count == 1 })
        await drain()
        #expect(heard.isEmpty, "Apple aún no ha contestado")
        answer.open()
        await app.editor.idle()
        #expect(await eventually { @MainActor in !heard.isEmpty })
        #expect(heard.count == 1 && heard.first?.isSpokenOnly == (status == 202))
        #expect((heard.first?.message == LibraryNotice.favoriteChanged(true).message) == (status == 202))
    }

    @Test func unaRespuestaAtrasadaNoDeshaceLoQueSeAcabaDeMarcar() async throws {
        let ratings = FakeRatings(), answer = Gate()
        ratings.state.withLock { $0.gate = answer }
        let app = try await App(ratings)
        app.pages.loadFavorite(of: row("500"), at: 0, in: .search)
        #expect(await eventuallyOnMain { !app.asked.isEmpty })
        // Apple ya ha mirado, y aún no lo era.
        app.pages.editLibrary(.setFavorite(true), on: song("500"))
        await app.editor.applied()
        await app.editor.idle()
        answer.open()
        await app.feed.idle()
        #expect(app.marks.isFavorite(track: "500"))
        #expect(try app.store.library.isFavorite(.song, .init(id: "500", catalogID: "500")))
    }

    // MARK: Artistas

    /// Las peticiones de una misma página van a la vez: lo marcado mientras se espera no lo deshace ninguna de las
    /// respuestas, que pueden traer lo de antes.
    @Test func loMarcadoConVariasPeticionesEnMarchaSeQueda() async throws {
        let app = try await App(FakeRatings()), answer = Gate()
        app.ratings.state.withLock { $0.gate = answer }
        app.pages.loadFavorite(of: row("500"), at: 0, in: .search)
        app.pages.loadFavorite(ofArtist: "9")
        let isWaiting = await eventually { @MainActor in app.asked.count == 2 }
        #expect(isWaiting)
        app.pages.editLibrary(.setFavorite(true), on: artist("9"))
        await app.editor.applied()
        await app.editor.idle()
        answer.open()
        await app.feed.idle()
        #expect(app.marks.isFavorite(artist: "9"))
        #expect(try app.store.library.isFavorite(.artist, .init(id: "9", catalogID: "9")))
        #expect(app.asked.count == 2, "lo recién marcado no se vuelve a preguntar")
    }

    /// Dos pulsaciones seguidas, la segunda antes de que Apple conteste a la primera: queda lo que
    /// Apple haya aceptado, en la estrella y en lo guardado.
    @Test(arguments: [([202, 202], false), ([500, 202], false), ([202, 500], true), ([500, 500], false)])
    func dosPulsacionesSeguidas(_ codes: [Int], _ isFavorite: Bool) async throws {
        let app = try await App(FakeRatings()), answer = Gate()
        app.ratings.state.withLock { ($0.nextWrites, $0.writeGate) = (codes, answer) }
        app.pages.editLibrary(.setFavorite(true), on: song("500"))
        await app.editor.applied()
        #expect(app.marks.isFavorite(track: "500"))
        let isSent = await eventually { @MainActor in app.writes.count == 1 }
        #expect(isSent)
        app.pages.editLibrary(.setFavorite(false), on: song("500"))
        await app.editor.applied()
        #expect(!app.marks.isFavorite(track: "500"), "lo último pulsado se ve al volver")
        answer.open()
        await app.editor.idle()
        #expect(app.marks.isFavorite(track: "500") == isFavorite)
        #expect(try app.store.library.isFavorite(.song, .init(id: "500", catalogID: "500")) == isFavorite)
    }

    @Test func tresPulsacionesSeguidasConLaPrimeraRechazada() async throws {
        let app = try await App(FakeRatings()), answer = Gate()
        app.ratings.state.withLock { ($0.nextWrites, $0.writeGate) = ([500, 202, 202], answer) }
        for isFavorite in [true, false, true] {
            app.pages.editLibrary(.setFavorite(isFavorite), on: song("500"))
            await app.editor.applied()
            #expect(app.marks.isFavorite(track: "500") == isFavorite)
        }
        answer.open()
        await app.editor.idle()
        #expect(app.marks.isFavorite(track: "500"))
        #expect(try app.store.library.isFavorite(.song, .init(id: "500", catalogID: "500")))
    }

    @Test func artistaFavorito() async throws {
        let app = try await App(FakeRatings(artists: ["7"]))
        app.pages.loadFavorite(ofArtist: "7")
        app.pages.loadFavorite(ofArtist: "7")
        await app.feed.idle()
        #expect(app.asked.map(\.path) == ["/v1/me/ratings/artists"])
        #expect(app.marks.isFavorite(artist: "7") && !app.marks.isFavorite(track: "7"))
        app.pages.editLibrary(.setFavorite(false), on: artist("7"))
        await app.editor.applied()
        #expect(!app.marks.isFavorite(artist: "7"))
        app.pages.editLibrary(.setFavorite(true), on: artist("8"))
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.writes == ["DELETE /v1/me/favorites ids[artists]=7", "POST /v1/me/favorites ids[artists]=8"])
        // Su tarjeta ofrece lo contrario de lo que es, y nada más: un artista no se añade a la biblioteca.
        #expect(app.pages.libraryMenu(for: artist("7")) == LibraryMenuState(isFavorite: false))
        #expect(app.pages.libraryMenu(for: artist("8")) == LibraryMenuState(isFavorite: true))
    }

    // MARK: Álbumes y playlists

    @Test func losÁlbumesYLasPlaylistsSePreguntanJuntosYPorSuCatálogo() async throws {
        let app = try await App(FakeRatings())
        app.ratings.state.withLock {
            $0.favorites["albums"] = ["90", "500"]
            $0.favorites["playlists"] = ["pl.1"]
            $0.favorites["library-playlists"] = ["p.suya"]
        }
        // El primero de la biblioteca es el 90 del catálogo. Una playlist propia puede no estar en él.
        #expect(try app.store.library.membership(ofAlbum: .init(id: "l.a0"))?.catalogID == "90")
        #expect(try app.store.library.membership(ofPlaylist: .init(id: "p.1"))?.catalogID == "pl.u-p.1")
        let cards = [album("l.a0"), album("90"), album("500"), album("501"), playlist("pl.1"), playlist("p.suya"), playlist("p.1"), MediaCard(id: "ra.1", title: "Emisora", playable: .station(id: "ra.1", isLive: false))]
        for index in cards.indices { app.pages.loadFavorite(of: cards[index], at: index, among: cards) }
        #expect(!app.marks.isFavorite(cards[0]), "no retiene el pintado")
        await app.feed.idle()
        // Van a la vez: el orden en que salen no importa.
        #expect(app.asked.count == 3)
        #expect(Dictionary(uniqueKeysWithValues: app.asked.map { ($0.path, ids($0)) }) == [
            "/v1/me/ratings/albums": ["500", "501", "90"], "/v1/me/ratings/playlists": ["pl.1", "pl.u-p.1"], "/v1/me/ratings/library-playlists": ["p.suya"]
        ])
        #expect(cards.map { app.marks.isFavorite($0) } == [true, true, true, false, true, true, false, false])
        // El menú dice lo mismo, y se guarda para la próxima vez.
        #expect(app.pages.libraryMenu(for: .card(cards[0]))?.isFavorite == true && app.pages.libraryMenu(for: .card(cards[5]))?.isFavorite == true)
        #expect(app.pages.libraryMenu(for: .card(cards[3]))?.isFavorite == false)
        #expect(try app.store.library.favorites(.album) == ["90", "500"])
        for index in cards.indices { app.pages.loadFavorite(of: cards[index], at: index, among: cards) }
        await app.feed.idle()
        #expect(app.asked.count == 3, "ya se sabe")
    }

    @Test func unaRejillaDeÁlbumesSePreguntaDe300En300() async throws {
        let app = try await App(FakeRatings())
        let cards = (0..<700).map { album("\(1000 + $0)") }
        for index in 0..<20 { app.pages.loadFavorite(of: cards[index], at: index, among: cards) }
        await app.feed.idle()
        #expect(app.asked.map { ids($0).count } == [300])
        for index in 280..<310 { app.pages.loadFavorite(of: cards[index], at: index, among: cards) }
        await app.feed.idle()
        #expect(app.asked.map { ids($0).count } == [300, 300])
    }

    /// Lo marcado en otro dispositivo se puede desmarcar, y lo que Apple rechaza vuelve a como estaba.
    @Test(arguments: [202, 403]) func marcarUnÁlbumYUnaPlaylistSeVeEnTodasSusTarjetas(_ status: Int) async throws {
        let app = try await App(FakeRatings())
        app.ratings.state.withLock {
            $0.favorites["albums"] = ["90"]
            $0.writeStatus = status
        }
        try await app.claim()
        let cards = [album("l.a0"), album("90"), playlist("p.1")]
        for card in cards { app.pages.loadFavorite(of: card) }
        await app.feed.idle()
        #expect(cards.map { app.marks.isFavorite($0) } == [true, true, false])
        app.pages.editLibrary(.setFavorite(false), on: .card(cards[1]))
        app.pages.editLibrary(.setFavorite(true), on: .card(cards[2]))
        #expect(cards.map { app.marks.isFavorite($0) } == [false, false, true], "se ve al volver, sin esperar a la base")
        await app.editor.idle()
        #expect(cards.map { app.marks.isFavorite($0) } == (status == 202 ? [false, false, true] : [true, true, false]))
        // Un rechazo se vuelve a intentar una vez con otro token.
        #expect(Set(app.writes) == ["DELETE /v1/me/favorites ids[albums]=90", "POST /v1/me/favorites ids[playlists]=pl.u-p.1"])
    }

    /// Su página sigue abierta con el identificador que tenía antes de que Apple le diera el suyo.
    @Test func unaPlaylistReciénCreadaSeMarcaConElNombreConElQueSeAbrió() async throws {
        let app = try await App(FakeRatings())
        try await app.claim()
        await app.editor.createPlaylist(name: "Nueva")
        let id = try #require(try app.store.library.editablePlaylists().map(\.id).first { $0.hasPrefix(MusicID.local) })
        app.pages.loadFavorite(of: playlist(id))
        await app.feed.idle()
        #expect(app.asked.isEmpty, "Apple aún no la conoce")
        await app.editor.idle()
        #expect(app.store.library.canonicalPlaylistID(id) == "p.nueva")
        app.pages.editLibrary(.setFavorite(true), on: .card(playlist(id)))
        await app.editor.applied()
        #expect(app.marks.isFavorite(playlist(id)) && app.marks.isFavorite(playlist("p.nueva")))
        await app.editor.idle()
        #expect(app.writes.last == "POST /v1/me/favorites ids[library-playlists]=p.nueva")
    }

    @Test func conLaEdiciónApagadaSeVePeroNoSeCambia() async throws {
        let app = try await App(FakeRatings(songs: ["500"], artists: ["7"]), isEnabled: false)
        app.pages.loadFavorite(ofArtist: "7")
        await app.show("500")
        #expect(app.marks.isFavorite(track: "500") && app.marks.isFavorite(artist: "7"))
        app.pages.editLibrary(.setFavorite(false), on: song("500"))
        app.pages.editLibrary(.setFavorite(false), on: artist("7"))
        await app.editor.applied()
        await app.editor.idle()
        #expect(app.marks.isFavorite(track: "500") && app.marks.isFavorite(artist: "7"))
        #expect(app.writes.isEmpty)
    }

    @Test func alCambiarDeCuentaNoQuedaNinguna() async throws {
        let app = try await App(FakeRatings(songs: ["500"]))
        await app.show("500")
        #expect(app.marks.isFavorite(track: "500"))
        app.feed.reset()
        #expect(!app.marks.isFavorite(track: "500"))
    }
}
