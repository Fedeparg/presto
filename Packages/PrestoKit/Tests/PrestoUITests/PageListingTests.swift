import Foundation
import Testing
@testable import PrestoUI

@MainActor
private final class Source: PageSource {
    var cached: PageState?
    /// What the library has ready in another order.
    var first: [ListSort: PageContent] = [:]
    /// Cada orden de reproducir: qué lista, desde cuál y si barajada. Sin lista, la de la página.
    private(set) var orders: [(tracks: [String]?, from: String?, isShuffled: Bool)] = []

    func cachedState(for route: Route) -> PageState? { cached }
    func firstRows(of route: Route, by sort: ListSort) -> PageContent? { first[sort] }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) { orders.append((nil, track.id, false)) }
    func playAll(in route: Route, shuffled: Bool) { orders.append((nil, nil, shuffled)) }
    func play(_ tracks: [TrackRow], from track: TrackRow?, shuffled: Bool, in route: Route, as arrangement: ListArrangement) { orders.append((tracks.map(\.id), track?.id, shuffled)) }
}

private func song(_ id: String, _ title: String, _ artist: String = "Ana", _ album: String = "Disco", _ place: AlbumPlace? = nil, ms: Int? = nil) -> TrackRow {
    TrackRow(id: id, title: title, artist: artist, album: album, durationMs: ms, place: place)
}

private func ids(_ content: PageContent?) -> [String] {
    if case .grid(_, let cards) = content { return cards.map(\.id) }
    return content?.tracks.map(\.id) ?? []
}

/// Como vienen de la biblioteca: por el título.
private let songs = [
    song("a", "Alba", "The Zeta", "Uno", AlbumPlace(disc: 2, track: 1), ms: 200),
    song("b", "Barrio", "Ángel", "Dos", AlbumPlace(disc: 1, track: 2), ms: 100),
    song("c", "Casa", "The Zeta", "Uno", AlbumPlace(disc: 1, track: 9)),
    song("d", "Duna", "Ángel", "Dos", AlbumPlace(disc: 1, track: 1), ms: 300),
]

struct ListIndexTests {
    private func list(_ rows: [TrackRow] = songs, _ sort: ListSort? = nil, filter: String = "", natural: ListSort? = ListSort(.title)) -> [String] {
        var index = ListIndex(.tracks(title: "Canciones", rows), natural: natural)
        return ids(index.list(ListRequest(sort: sort, filter: filter)))
    }

    /// Dentro de un artista, por álbum y por su sitio en él. Al revés solo van los artistas.
    @Test func porArtistaSigueElOrdenDeSusDiscos() {
        #expect(list(songs, ListSort(.artist)) == ["d", "b", "c", "a"])
        #expect(list(songs, ListSort(.artist, reversed: true)) == ["c", "a", "d", "b"])
    }

    @Test func porÁlbumYPorDuración() {
        #expect(list(songs, ListSort(.album)) == ["d", "b", "c", "a"])
        #expect(list(songs, ListSort(.time)) == ["b", "a", "d", "c"])
        // La que no tiene duración va siempre la última.
        #expect(list(songs, ListSort(.time, reversed: true)) == ["d", "a", "b", "c"])
    }

    @Test func alRevésDeComoYaVienenEsDarleLaVuelta() {
        #expect(list(songs, ListSort(.title, reversed: true)) == ["d", "c", "b", "a"])
        // Una playlist no viene por el título.
        #expect(list(songs.reversed(), ListSort(.title), natural: nil) == ["a", "b", "c", "d"])
    }

    @Test func porGéneroYDentroPorArtista() {
        let rows = [("a", "Zoe", "Rock"), ("b", "Ana", "Pop"), ("c", "Ana", "Rock")].map { TrackRow(id: $0.0, title: $0.0, artist: $0.1, genre: $0.2) }
        #expect(list(rows, ListSort(.genre)) == ["b", "c", "a"])
    }

    /// Lo que no llega con las canciones: los empates se quedan como venían, también al revés.
    @Test func porFavoritasYPorReproducciones() {
        let facts = SongFacts(favorites: ["c"], plays: ["b": 7, "d": 2])
        func list(_ sort: ListSort) -> [String] {
            var index = ListIndex(.tracks(title: "Canciones", songs), natural: ListSort(.title)).with(facts)
            return ids(index.list(ListRequest(sort: sort)))
        }
        #expect(list(ListSort(.favorite, reversed: true)) == ["c", "a", "b", "d"])
        #expect(list(ListSort(.plays, reversed: true)) == ["b", "d", "a", "c"])
        #expect(list(ListSort(.plays)) == ["a", "c", "d", "b"])
    }

    /// Sin mayúsculas ni acentos, por cualquiera de los tres textos, con las palabras en cualquier orden.
    @Test func seBuscaPorTítuloArtistaYÁlbum() {
        #expect(list(filter: "angel") == ["b", "d"])
        #expect(list(filter: "ZETA cas") == ["c"])
        #expect(list(filter: "uno") == ["a", "c"])
        #expect(list(filter: "  ") == ["a", "b", "c", "d"])
        #expect(list(filter: "nada de esto").isEmpty)
        #expect(list([song("m", "Final", "MØ")], filter: "mo") == ["m"])
        #expect(list(songs, ListSort(.artist, reversed: true), filter: "o") == ["c", "a", "d", "b"])
    }

    /// La búsqueda no junta el final de un texto con el principio de otro.
    @Test func loQueSeBuscaNoSaltaDeUnTextoAOtro() {
        #expect(list([song("x", "Sol", "Ana", "Mar")], filter: "sola").isEmpty)
    }

    @Test func lasClavesSonComoLasDeLaBiblioteca() {
        func sorted(_ titles: [String]) -> [String] { titles.sorted { ListText.sortKey($0) < ListText.sortKey($1) } }
        #expect(sorted(["Vol. 10", "Vol. 2", "vol. 1"]) == ["vol. 1", "Vol. 2", "Vol. 10"])
        #expect(sorted(["Nube", "Ñu", "Oro", "The Beatles", "Águila", "1999", "«Zeta»", "", "夜"]) == ["Águila", "The Beatles", "Nube", "Ñu", "Oro", "«Zeta»", "1999", "夜", ""])
        // «La» sola no es un artículo.
        #expect(ListText.sortKey("La") == "la" && ListText.sortKey("La playa") == "playa")
    }

    @Test func lasTarjetasSeOrdenanPorSuArtistaYLuegoPorTítulo() {
        let cards = [("1", "Alba", "Zoe"), ("2", "Barrio", "Ana"), ("3", "Casa", "Ana")].map { MediaCard(id: $0.0, title: $0.1, subtitle: $0.2) }
        var index = ListIndex(.grid(title: "Álbumes", cards), natural: ListSort(.title))
        #expect(ids(index.list(ListRequest(sort: ListSort(.artist)))) == ["2", "3", "1"])
        #expect(ids(index.list(ListRequest(filter: "ana"))) == ["2", "3"])
    }

    /// Buscando, el pie («12 canciones, 43 minutos») y las filas de abajo hablarían de lo que no se ve.
    @Test func filtrandoUnÁlbumSoloQuedanSusCanciones() {
        let shelf = Shelf(id: "s", title: "Más", items: [MediaCard(id: "m", title: "Otro")])
        var index = ListIndex(.detail(DetailHeader(title: "Disco", footnote: "4 canciones"), tracks: songs, more: [shelf]))
        guard case .detail(let header, let tracks, let more) = index.list(ListRequest(filter: "alba")) else { return #expect(Bool(false)) }
        #expect(header.footnote == nil && tracks.map(\.id) == ["a"] && more.isEmpty)
        guard case .detail(let same, _, let shelves) = index.list(ListRequest(sort: ListSort(.time))) else { return #expect(Bool(false)) }
        #expect(same.footnote != nil && shelves == [shelf])
    }
}

struct ListAbilitiesTests {
    /// Canciones ya viene por el título: solo hay ida y vuelta.
    @Test func pulsarLasCabecerasDeCanciones() {
        let songs = ListAbilities(.librarySongs)
        #expect(songs.sort(afterPressing: .title, from: nil) == ListSort(.title, reversed: true))
        #expect(songs.sort(afterPressing: .title, from: ListSort(.title, reversed: true)) == nil)
        #expect(songs.sort(afterPressing: .artist, from: nil) == ListSort(.artist))
        #expect(songs.sort(afterPressing: .artist, from: ListSort(.artist)) == ListSort(.artist, reversed: true))
        #expect(songs.sort(afterPressing: .artist, from: ListSort(.artist, reversed: true)) == ListSort(.artist))
        #expect(songs.sort(afterPressing: .title, from: ListSort(.artist)) == nil)
    }

    /// De las favoritas y de lo más escuchado interesa ver antes lo que más tiene.
    @Test func lasFavoritasYLasReproduccionesEmpiezanDeMásAMenos() {
        let songs = ListAbilities(.librarySongs)
        for field in [ListSort.Field.favorite, .plays] {
            #expect(songs.sort(afterPressing: field, from: nil) == ListSort(field, reversed: true))
            #expect(songs.sort(afterPressing: field, from: ListSort(field, reversed: true)) == ListSort(field))
            #expect(songs.sort(afterPressing: field, from: ListSort(field)) == ListSort(field, reversed: true))
        }
    }

    /// Una playlist tiene su propio orden: a la tercera se vuelve a él.
    @Test func pulsarLasDeUnaPlaylist() {
        let list = ListAbilities(.playlist(id: "p", library: true))
        #expect(list.sort(afterPressing: .title, from: nil) == ListSort(.title))
        #expect(list.sort(afterPressing: .title, from: ListSort(.title)) == ListSort(.title, reversed: true))
        #expect(list.sort(afterPressing: .title, from: ListSort(.title, reversed: true)) == nil)
    }

    @Test func soloSePuedeDondeTieneSentido() {
        #expect(ListAbilities(.album(id: "1", library: false)).fields.isEmpty && ListAbilities(.album(id: "1", library: false)).canFilter)
        #expect(ListAbilities(.album(id: "1", library: false)).sort(afterPressing: .title, from: nil) == nil)
        #expect(!ListAbilities(.home).canFilter && !ListAbilities(.search).canFilter && !ListAbilities(.artist(id: "1", library: false)).canFilter)
    }

    @Test func elOrdenSeGuardaEnUnaPalabra() {
        for sort in [ListSort(.album), ListSort(.time, reversed: true)] { #expect(ListSort(code: sort.code) == sort) }
        #expect(ListSort(code: "género") == nil && ListSort(code: "") == nil)
    }
}

@MainActor
struct PageListingTests {
    private let source = Source(), defaults = UserDefaults.temporary()

    private func page(_ rows: [TrackRow] = songs, route: Route = .librarySongs) -> PageModel {
        source.cached = PageState(content: .tracks(title: "Canciones", rows))
        let page = PageModel(route: route, source: source, defaults: defaults)
        page.say = { _ in }
        return page
    }

    private func root(_ content: PageContent, route: Route) -> (RootModel, PageModel) {
        source.cached = PageState(content: content)
        let root = RootModel(source: source, initialRoute: route, isDebugPanelVisible: false, defaults: defaults)
        let page = root.page(for: root.navigation.current)
        page.say = { _ in }
        return (root, page)
    }

    @Test func sinPedirNadaSePintaLoQueVino() {
        let page = page()
        #expect(page.shown == page.state.content && page.listing == nil)
    }

    @Test func seOrdenaEnElActoYSeRecuerda() {
        let page = page()
        page.press(.artist)
        #expect(ids(page.shown) == ["d", "b", "c", "a"])
        // Lo que se pide a la fuente sigue siendo lo suyo.
        #expect(ids(page.state.content) == ["a", "b", "c", "d"])
        // Otra ventana, u otro día: ya sale así desde el primer momento.
        #expect(ids(self.page().shown) == ["d", "b", "c", "a"])
        page.sort(by: ListSort(.title))
        #expect(page.request.sort == nil && ids(self.page().shown) == ["a", "b", "c", "d"])
    }

    /// El de una playlist es para leerla: no se queda para las demás.
    @Test func elOrdenDeUnaPlaylistNoSeGuarda() {
        let page = page(route: .playlist(id: "p", library: true))
        page.press(.title)
        #expect(page.request.sort == ListSort(.title))
        #expect(self.page(route: .playlist(id: "p", library: true)).request.sort == nil)
    }

    @Test func loElegidoSigueALasCanciones() {
        let page = page()
        page.click(0)
        page.click(3, .toggle)
        page.press(.artist)
        #expect(page.selection.tracks(in: page.shown?.tracks ?? []).map(\.id) == ["d", "a"])
        page.filter("alba")
        #expect(page.selection.tracks(in: page.shown?.tracks ?? []).map(\.id) == ["a"])
        page.filter("")
        #expect(ids(page.shown) == ["d", "b", "c", "a"] && page.selection.rows == [3])
    }

    /// Llegan canciones nuevas: salen ya en su sitio.
    @Test func loQueLlegaSeOrdenaIgual() {
        let page = page()
        page.press(.artist)
        page.apply(PageState(content: .tracks(title: "Canciones", songs + [song("e", "Eco", "Bea")])))
        #expect(ids(page.shown) == ["d", "b", "e", "c", "a"])
        page.filter("bea")
        #expect(ids(page.shown) == ["e"])
        page.apply(PageState(content: .tracks(title: "Canciones", songs)))
        #expect(ids(page.shown).isEmpty && page.shown != nil)
    }

    /// Una lista larga se ordena fuera del hilo principal. Hasta que esté se ve la de antes, y si ha llegado sin
    /// orden, el esqueleto: nunca en un orden que no es el pedido.
    @Test func unaListaLargaNoSeEnseñaDesordenada() async {
        let many = (0..<ListIndex.inlineLimit + 50).map { song("\($0)", "Título \($0)", "Artista \(($0 * 7) % 50)") }
        let page = page(many)
        page.press(.artist)
        #expect(page.listing != nil && ids(page.shown) == many.map(\.id))
        // Otra petición antes de que acabe: gana la última.
        page.press(.artist)
        await page.listing?.value
        let expected = many.enumerated().sorted { a, b in
            let (first, second) = ((a.offset * 7) % 50, (b.offset * 7) % 50)
            return first == second ? a.offset < b.offset : first > second
        }.map(\.element.id)
        #expect(ids(page.shown) == expected && page.listing == nil)

        let again = self.page(many)
        #expect(again.state.content != nil && again.shown == nil)
        await again.listing?.value
        #expect(ids(again.shown) == expected)
    }

    /// La biblioteca da primero las cien primeras por el título: puestas por otro orden saltarían al llegar las demás.
    @Test func conUnOrdenRecordadoSeEsperaATenerlaEntera() {
        page().press(.artist)
        source.cached = PageState(content: .tracks(title: "Canciones", Array(songs.prefix(2))), isRefreshing: true, isPartial: true)
        let page = PageModel(route: .librarySongs, source: source, defaults: defaults)
        #expect(page.shown == nil && page.state.content != nil)
        page.apply(PageState(content: .tracks(title: "Canciones", songs)))
        #expect(ids(page.shown) == ["d", "b", "c", "a"])

        // Era todo lo que había: el contenido no cambia, pero ya se sabe entero.
        let short = PageModel(route: .librarySongs, source: source, defaults: defaults)
        short.apply(PageState(content: .tracks(title: "Canciones", Array(songs.prefix(2)))))
        #expect(ids(short.shown) == ["b", "a"])
        // Lo que falta no va a llegar: mejor lo que hay que nada.
        let offline = PageModel(route: .librarySongs, source: source, defaults: defaults)
        offline.apply(PageState(content: .tracks(title: "Canciones", Array(songs.prefix(2))), errorMessage: "Sin red", isPartial: true))
        #expect(ids(offline.shown) == ["b", "a"])
        // En su orden no hay nada que esperar.
        page.sort(by: nil)
        #expect(ids(PageModel(route: .librarySongs, source: source, defaults: defaults).shown) == ["a", "b"])
    }

    /// The library keeps its own orders: the beginning is seen at once, without the placeholder, and the rest comes in behind it.
    @Test func inARememberedOrderTheBeginningIsSeenAtOnce() {
        page().press(.artist)
        source.cached = PageState(content: .tracks(title: "Canciones", Array(songs.prefix(2))), isRefreshing: true, isPartial: true)
        source.first = [ListSort(.artist): .tracks(title: "Canciones", [songs[3], songs[1]]), ListSort(.artist, reversed: true): .tracks(title: "Canciones", [songs[2], songs[0]])]
        let page = PageModel(route: .librarySongs, source: source, defaults: defaults)
        #expect(ids(page.shown) == ["d", "b"] && page.arrangement?.isWhole == false)
        // Another order before the rest arrives, and more of it in the order of the library: neither mixes the two.
        page.press(.artist)
        #expect(ids(page.shown) == ["c", "a"])
        page.apply(PageState(content: .tracks(title: "Canciones", Array(songs.prefix(3))), isRefreshing: true, isPartial: true))
        #expect(ids(page.shown) == ["c", "a"] && page.arrangement?.isWhole == false)
        page.apply(PageState(content: .tracks(title: "Canciones", songs)))
        #expect(ids(page.shown) == ["c", "a", "d", "b"] && page.arrangement?.isWhole == true)
    }

    /// With everything in memory but not in this order, its beginning is seen while it is sorted.
    @Test func aLongListShowsItsBeginningWhileItIsSorted() async {
        let many = (0..<ListIndex.inlineLimit + 50).map { song("\($0)", "Título \($0)", "Artista \($0 % 50)") }
        page(many).press(.artist)
        source.first = [ListSort(.artist): .tracks(title: "Canciones", [many[0]])]
        let again = page(many)
        #expect(ids(again.shown) == ["0"] && again.listing != nil && again.arrangement?.isWhole == false)
        await again.listing?.value
        #expect(ids(again.shown).count == many.count && again.arrangement?.isWhole == true)
    }

    /// ⌘A with only the beginning on screen is for the whole list, not for the songs that happened to be there.
    @Test func choosingAllBeforeTheRestArrivesChoosesAll() async {
        let many = (0..<ListIndex.inlineLimit + 50).map { song("\($0)", "Título \($0)", "Artista \($0 % 50)") }
        page(many).press(.artist)
        source.first = [ListSort(.artist): .tracks(title: "Canciones", Array(many.prefix(2)))]
        let all = page(many), one = page(many), some = page(many)
        all.selectAll(count: 2)
        one.click(1)
        // Changing one's mind before the rest arrives.
        some.selectAll(count: 2)
        some.click(0, .toggle)
        for page in [all, one, some] { await page.listing?.value }
        #expect(all.selection.count == many.count && ids(all.shown).count == many.count)
        #expect(one.selection.count == 1 && some.selection.count == 1)

        // Also when what is missing comes from the library or from Apple, in several parts.
        source.cached = PageState(content: .tracks(title: "Lista", Array(songs.prefix(2))), isRefreshing: true, isPartial: true)
        let arriving = PageModel(route: .playlist(id: "p", library: false), source: source, defaults: defaults)
        arriving.selectAll(count: 2)
        arriving.apply(PageState(content: .tracks(title: "Lista", Array(songs.prefix(3))), isRefreshing: true, isPartial: true))
        #expect(arriving.selection.count == 3)
        arriving.apply(PageState(content: .tracks(title: "Lista", songs)))
        #expect(arriving.selection.count == 4)
        // Once whole, a song added later is not chosen.
        arriving.apply(PageState(content: .tracks(title: "Lista", songs + [song("x", "Nueva")])))
        #expect(arriving.selection.count == 4)
    }

    /// What is being put in order takes a moment: no placeholder. It comes if it takes longer, and only one that has been seen for a while fades.
    @Test func thePlaceholderWaitsForWhatIsBeingSorted() async {
        page().press(.genre)
        source.cached = PageState(content: .tracks(title: "Canciones", Array(songs.prefix(2))), isRefreshing: true, isPartial: true)
        let page = PageModel(route: .librarySongs, source: source, defaults: defaults)
        #expect(page.shown == nil && page.wait == .brief)
        await page.keepWaiting()
        #expect(page.wait == .placeholder)
        await page.keepWaiting()
        #expect(page.wait == .long)
        source.cached = nil
        #expect(PageModel(route: .home, source: source, defaults: defaults).wait == .placeholder)
    }

    /// Ordenada ya con la página a la vista, lo que llega se va poniendo en su sitio.
    @Test func siYaSeVeíaNoSeQuita() {
        let route = Route.playlist(id: "p", library: false)
        source.cached = PageState(content: .tracks(title: "Lista", Array(songs.prefix(2))), isRefreshing: true, isPartial: true)
        let page = PageModel(route: route, source: source, defaults: defaults)
        page.press(.artist)
        #expect(ids(page.shown) == ["b", "a"] && page.arrangement?.isWhole == false)
        page.apply(PageState(content: .tracks(title: "Lista", songs)))
        #expect(ids(page.shown) == ["d", "b", "c", "a"] && page.arrangement?.isWhole == true)
    }

    @Test func alVolverAEntrarSaleYaOrdenada() async {
        let many = (0..<ListIndex.inlineLimit + 50).map { song("\($0)", "Título \($0)", "Artista \(($0 * 7) % 50)") }
        let (root, first) = root(.tracks(title: "Canciones", many), route: .librarySongs)
        first.press(.artist)
        await first.listing?.value
        root.select(section: .home)
        root.select(section: .librarySongs)
        let second = root.page(for: root.navigation.current)
        #expect(second !== first && second.listing == nil && second.shown != nil && second.shown == first.shown)
        // Con algo nuevo no vale lo de antes.
        source.cached = PageState(content: .tracks(title: "Canciones", many + [song("x", "Nueva", "Ana")]))
        root.select(section: .home)
        root.select(section: .librarySongs)
        let third = root.page(for: root.navigation.current)
        #expect(third.shown == nil)
        await third.listing?.value
        #expect(ids(third.shown).first == "x")
    }

    // MARK: Lo que suena

    @Test func suenaLaListaQueSeVe() {
        let (root, page) = root(.tracks(title: "Canciones", songs), route: .librarySongs)
        root.play(songs[1], in: .librarySongs)
        #expect(source.orders.last?.tracks == nil && source.orders.last?.from == "b")
        page.press(.artist)
        root.play(songs[1], in: .librarySongs)
        #expect(source.orders.last?.tracks == ["d", "b", "c", "a"] && source.orders.last?.from == "b")
        page.filter("zeta")
        root.play(songs[0], in: .librarySongs)
        #expect(source.orders.last?.tracks == ["c", "a"] && source.orders.last?.from == "a")
        // Las órdenes para varias elegidas también van por lo que se ve.
        page.selectAll(count: 2)
        #expect(root.selectedTracks?.tracks.map(\.id) == ["c", "a"])
    }

    @Test func losBotonesDeLaCabeceraTambién() {
        let route = Route.playlist(id: "p", library: true)
        let (root, page) = root(.detail(DetailHeader(title: "Lista"), tracks: songs, more: []), route: route)
        root.playAll(in: route, shuffled: false)
        #expect(source.orders.last?.tracks == nil)
        page.press(.time)
        root.playAll(in: route, shuffled: false)
        #expect(source.orders.last?.tracks == ["b", "a", "d", "c"] && source.orders.last?.from == nil)
        root.playAll(in: route, shuffled: true)
        #expect(source.orders.last?.isShuffled == true && source.orders.last?.tracks?.count == 4)
        // Sin nada que se vea, lo de la página entera: el botón no se queda mudo.
        page.filter("nada")
        root.playAll(in: route, shuffled: false)
        #expect(source.orders.last?.tracks == nil)
    }
}

/// Lo que tarda con una biblioteca como la del encargo. Para que valgan las cifras:
///
///     swift test -c release -Xswiftc -enable-testing --filter ListingPerformanceTests
@Suite(.serialized) struct ListingPerformanceTests {
    private static let rows: [TrackRow] = {
        let words = ["Neón", "de", "madrugada", "Cassette", "The", "ciudad", "Vértigo", "Northern", "Lines", "Azotea", "Ámbar", "Late", "Checkout", "Marea", "Polaroid", "sin", "cobertura", "Ñandú"]
        return (0..<3000).map { index in
            let title = (0..<(2 + index % 4)).map { words[(index * 7 + $0 * 5 + index / 18) % words.count] }.joined(separator: " ")
            return TrackRow(
                id: "i.\(index)", title: title, artist: "\(words[index * 11 % words.count]) \(index % 400)", album: "\(words[index * 13 % words.count]) \(index % 700)",
                durationMs: 120_000 + index * 37_123 % 240_000, place: AlbumPlace(disc: 1 + index % 2, track: 1 + index % 14)
            )
        }
    }()

    @Test func ordenarYFiltrar3000() {
        let clock = ContinuousClock(), content = PageContent.tracks(title: "Canciones", Self.rows)
        func text(_ time: Duration) -> String { String(format: "%.2f ms", Double(time.components.attoseconds) / 1e15) }
        func median(_ name: String, _ request: ListRequest, after previous: ListRequest? = nil) {
            var count = 0
            let times = (0..<21).map { _ in
                var index = ListIndex(content, natural: ListSort(.title))
                if let previous { _ = index.list(previous) }
                return clock.measure { count = index.list(request).elementCount }
            }.sorted()
            print("MEDIDA lista de 3.000 · \(name): mediana \(text(times[10])) · máximo \(text(times[20])) · quedan \(count)")
            // Generosa: en Debug y con el Mac ocupado. Va fuera del hilo principal, así que ni así se nota.
            #expect(times[10] < .seconds(1), "\(name)")
        }
        median("ordenar por artista, la primera vez", ListRequest(sort: ListSort(.artist)))
        median("ordenar por artista, ya sabidas las claves", ListRequest(sort: ListSort(.artist)), after: ListRequest(sort: ListSort(.artist, reversed: true)))
        median("ordenar por duración", ListRequest(sort: ListSort(.time)))
        median("la primera letra", ListRequest(filter: "a"))
        median("otra letra", ListRequest(filter: "am"), after: ListRequest(filter: "a"))
        median("otra letra, ordenada por artista", ListRequest(sort: ListSort(.artist), filter: "am"), after: ListRequest(sort: ListSort(.artist), filter: "a"))
        // Lo que se queda en el hilo principal: poner lo elegido en su sitio, con todas elegidas.
        let ids = Self.rows.map(\.id), new = Array(ids.reversed())
        var all = TrackSelection()
        all.selectAll(count: ids.count)
        let times = (0..<21).map { _ in clock.measure { all = all.relocated(from: ids, to: new) } }.sorted()
        print("MEDIDA lista de 3.000 · recolocar las 3.000 elegidas (hilo principal): mediana \(text(times[10])) · máximo \(text(times[20]))")
    }
}
