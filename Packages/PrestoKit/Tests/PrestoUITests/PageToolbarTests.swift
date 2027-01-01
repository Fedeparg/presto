import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Lo que cada página pone en la barra de herramientas y en la de menús.
@MainActor
@Suite("Barra de herramientas de la página", .serialized)
struct PageToolbarTests {
    private let source = RecordingSource()

    private func root(_ route: Route, _ content: PageContent) -> RootModel {
        source.page = content
        return RootModel(source: source, initialRoute: route, isDebugPanelVisible: false, defaults: .temporary())
    }

    private func current(_ root: RootModel) -> PageModel { root.page(for: root.navigation.current) }
    private let songs = PageContent.tracks(title: "Canciones", [("a", "Zoe"), ("b", "Ana")].map { TrackRow(id: $0.0, title: $0.0, artist: $0.1) })

    @Test func laTarjetaEsLaDeLaPágina() {
        let album = Route.album(id: "7", library: false), artist = Route.artist(id: "r.1", library: true)
        #expect(current(root(album, .detail(DetailHeader(title: "Costa", subtitle: "Ana"), tracks: [], more: []))).card?.route == album)
        #expect(current(root(artist, .grid(title: "Ana", []))).card == MediaCard(id: artist.name, title: "Ana", shape: .circle, route: artist))
        #expect(current(root(.artist(id: "1", library: false), .artist(ArtistHeader(id: "1", name: "Ana"), []))).card?.title == "Ana")
        #expect(current(root(.librarySongs, songs)).card == nil && current(root(.home, .shelves(title: "Inicio", []))).card == nil)
    }

    @Test func dóndeSeBusca() {
        func prompt(_ route: Route) -> String { PageModel(route: route, source: source, defaults: .temporary()).findPrompt }
        #expect(prompt(.album(id: "7", library: false)) == L10n.findInAlbum.text && prompt(.playlist(id: "7", library: false)) == L10n.findInPlaylist.text)
        #expect(prompt(.librarySongs) == L10n.findIn.text(L10n.songs.text))
        #expect(root(.librarySongs, songs).canFindInPage && !root(.home, .shelves(title: "Inicio", [])).canFindInPage)
        let covered = root(.librarySongs, songs)
        covered.toggleLyricsFullScreen()
        covered.findInPage()
        #expect(!covered.canFindInPage && covered.findRequest == 0, "la página no se ve")
    }

    /// Con el cursor en el campo es del campo; fuera, primero lo elegido y luego lo buscado.
    @Test func escapeSueltaLoElegidoYLuegoLoBuscado() {
        let root = root(.librarySongs, songs), page = current(root)
        page.say = { _ in }
        page.filter("a")
        page.isFilterFocused = true
        #expect(root.escapeTarget == .other)
        page.isFilterFocused = false
        page.selectFirstFound()
        #expect(root.escapeTarget == .selection)
        root.escape()
        #expect(page.selection.isEmpty && root.escapeTarget == .filter)
        root.escape()
        #expect(page.request.filter.isEmpty && root.escapeTarget == .nothing)
    }

    @Test func introPasaALaPrimeraEncontrada() {
        let page = current(root(.librarySongs, songs))
        var said: [String] = []
        page.say = { said.append($0) }
        page.selectFirstFound()
        #expect(page.selection.isEmpty, "sin buscar nada, Intro no elige")
        page.filter("ana")
        page.selectFirstFound()
        #expect(page.selection.rows == [0] && page.shown?.tracks.first?.id == "b" && said == [L10n.findResults.text("1"), "b, Ana"])
    }

    /// Con miles, lo que se ve al pulsar Intro es todavía la lista de antes: ni se elige ni se dice su primera.
    @Test func introEsperaALoBuscado() async {
        let many = (0..<ListIndex.inlineLimit + 200).map { TrackRow(id: "\($0)", title: "Tema \($0)", artist: "Ana") }
        let page = current(root(.librarySongs, .tracks(title: "Canciones", many)))
        var said: [String] = []
        page.say = { said.append($0) }
        page.filter("499")
        page.selectFirstFound()
        #expect(page.selection.isEmpty && said.isEmpty)
        for _ in 0..<1000 where page.selection.isEmpty { try? await Task.sleep(for: .milliseconds(2)) }
        #expect(page.selection.rows == [0] && page.shown?.tracks.map(\.id) == ["499"] && said == [L10n.findResults.text("1"), "Tema 499, Ana"])

        // Si después se elige otra cosa, o se sigue escribiendo, ese Intro ya no cuenta.
        page.filter("49")
        page.selectFirstFound()
        page.filter("48")
        await page.listing?.value
        for _ in 0..<20 { await Task.yield() }
        #expect(page.selection.isEmpty && page.shown?.tracks.first?.id == "48")
    }

    /// Cambiarla a la vez que la página hacía tardar el doble en ver la página.
    @Test func laBarraCambiaCuandoLaPáginaYaSeHaVisto() {
        let root = root(.librarySongs, songs), first = current(root)
        #expect(root.toolbarPage == nil)
        root.updateToolbar()
        #expect(root.toolbarPage === first)
        first.isFilterFocused = true
        root.navigation.open(.libraryAlbums)
        #expect(root.toolbarPage === first, "hasta que se vea la otra")
        root.updateToolbar()
        #expect(root.toolbarPage === current(root) && root.toolbarPage !== first && !first.isFilterFocused, "el teclado no se queda en el campo de la de antes")
    }

    // MARK: «…»

    @MainActor @Observable fileprivate final class Shown {
        var card = PageToolbarTests.album("7")
        @ObservationIgnored weak var window: NSWindow?
        /// Cuántas veces se ha esperado y cuántas de esas esperas se han soltado, por orden.
        @ObservationIgnored var waits = 0
        @ObservationIgnored var released = 0

        func settle() async {
            waits += 1
            let turn = waits
            while released < turn, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        }
    }

    fileprivate static func album(_ id: String) -> MediaCard { MediaCard(id: id, title: "Costa \(id)", route: .album(id: id, library: false)) }

    private struct Bar: View {
        let shown: Shown, root: RootModel, opensUnannounced: Bool
        var body: some View {
            Color.clear.toolbar {
                ToolbarItem { PageMoreButton(card: shown.card, root: root, settle: { await shown.settle() }, opensUnannounced: { opensUnannounced }, window: { shown.window }) }
            }
        }
    }

    private final class Focusable: NSView { override var acceptsFirstResponder: Bool { true } }

    /// El botón en una barra de verdad: fuera de ella, el sistema no hace las órdenes hasta que se abre el menú.
    private func bar(_ shown: Shown, opensUnannounced: Bool = false) async -> Mounted {
        let mounted = Mounted(Bar(shown: shown, root: root(.home, .shelves(title: "Inicio", [])), opensUnannounced: opensUnannounced), styleMask: [.titled, .closable])
        shown.window = mounted.window
        #expect(await mounted.until { mounted.window.toolbar?.items.isEmpty == false })
        await mounted.settle()
        return mounted
    }

    /// Hechas con el botón, las órdenes paraban la app justo al acabar de verse la página.
    @Test func lasÓrdenesDelMenúLleganConLaBarraYaPuesta() async {
        let shown = Shown(), mounted = await bar(shown)
        defer { mounted.close() }
        #expect(source.linked.isEmpty, "con el botón ya puesto, aún no se ha mirado qué órdenes lleva")
        shown.released += 1
        #expect(await mounted.until { source.linked.contains(.card(shown.card)) })
        // De un álbum a otro el botón es el mismo: las suyas se hacen otra vez.
        shown.card = Self.album("8")
        await mounted.settle(10)
        #expect(!source.linked.contains(.card(Self.album("8"))))
        shown.released += 1
        #expect(await mounted.until { source.linked.contains(.card(Self.album("8"))) })
    }

    /// Abierto vacío ya no se rellena: con el ratón encima no se espera.
    @Test func conElRatónEncimaNoSeEspera() async throws {
        let shown = Shown(), mounted = await bar(shown)
        defer { mounted.close() }
        #expect(source.linked.isEmpty)
        #expect(mounted.pointAtToolbar() > 0)
        #expect(await mounted.until { source.linked.contains(.card(shown.card)) })
        // Y sin moverlo, al pasar a otro álbum tampoco.
        shown.card = Self.album("8")
        #expect(await mounted.until { source.linked.contains(.card(Self.album("8"))) })
    }

    @Test func conElTecladoEnÉlNoSeEspera() async throws {
        let shown = Shown(), mounted = await bar(shown)
        defer { mounted.close() }
        // Sin enseñar la ventana, el botón no está puesto en ella. Hace de él algo que está en su sitio, encima del contenido.
        let button = Focusable(), frame = try #require(mounted.window.contentView?.superview)
        frame.addSubview(button)
        // El primero se pone antes de que se sepa en qué ventana está.
        shown.card = Self.album("8")
        await mounted.settle()
        #expect(source.linked.isEmpty)
        #expect(mounted.window.makeFirstResponder(button))
        #expect(await mounted.until { source.linked.contains(.card(Self.album("8"))) })
        // Y si sigue ahí al pasar a otro álbum, tampoco.
        shown.card = Self.album("9")
        #expect(await mounted.until { source.linked.contains(.card(Self.album("9"))) })
    }

    @Test func conVoiceOverTampocoSeEspera() async {
        let shown = Shown(), mounted = await bar(shown, opensUnannounced: true)
        defer { mounted.close() }
        #expect(await mounted.until { source.linked.contains(.card(shown.card)) })
    }

    @Test func buscandoSeDiceCuántasQuedan() {
        let page = current(root(.album(id: "7", library: false), .detail(DetailHeader(title: "Costa"), tracks: ["Faro", "Fuego", "Mar"].map { TrackRow(id: $0, title: $0, artist: "Ana") }, more: [Shelf(id: "x", title: "Más", items: [MediaCard(id: "1", title: "Otro")])])))
        var said: [String] = []
        page.say = { said.append($0) }
        for text in ["f", "f ", "fa", "fax", ""] { page.filter(text) }
        #expect(said == ["2", "1", "0"].map { L10n.findResults.text($0) }, "un espacio no cambia nada, y al borrarlo no hay nada que contar")
    }

    @Test func elBotónDiceElOrden() {
        let page = current(root(.libraryArtists, .grid(title: "Artistas", [])))
        #expect(page.sortDescription == "\(L10n.sortName.text), \(L10n.sortAscending.text)")
        page.sort(by: ListSort(.title, reversed: true))
        #expect(page.sortDescription == "\(L10n.sortName.text), \(L10n.sortDescending.text)")
        #expect(PageModel(route: .playlist(id: "p.1", library: true), source: source, defaults: .temporary()).sortDescription == L10n.sortPlaylistOrder.text)
    }

    // MARK: Barra de menús

    private func items(_ menu: NSMenu) -> [NSMenuItem] {
        menu.delegate?.menuNeedsUpdate?(menu)
        return menu.items.filter { !$0.isSeparatorItem }.flatMap { [$0] + ($0.submenu.map(items) ?? []) }
    }

    @Test func ordenarPorEstáEnElMenú() throws {
        _ = NSApplication.shared
        let root = root(.librarySongs, songs), menu = NSHostingMenu(rootView: PageMenu(root: root))
        // Sin reproducciones, que aquí no se saben.
        #expect(items(menu).map(\.title) == [L10n.sortBy, .columnTitle, .columnArtist, .columnAlbum, .columnGenre, .columnTime, .columnFavorite, .sortAscending, .sortDescending].map(\.text))
        #expect(items(menu).filter { $0.state == .on }.map(\.title) == [L10n.columnTitle, .sortAscending].map(\.text))
        let artist = try #require(items(menu).first { $0.title == L10n.columnArtist.text }), owner = try #require(artist.menu)
        owner.performActionForItem(at: owner.index(of: artist))
        #expect(current(root).request.sort == ListSort(.artist) && current(root).shown?.tracks.map(\.id) == ["b", "a"])
        // Al revés, sin cambiar de criterio.
        let reversed = try #require(items(menu).first { $0.title == L10n.sortDescending.text }), list = try #require(reversed.menu)
        list.performActionForItem(at: list.index(of: reversed))
        #expect(current(root).request.sort == ListSort(.artist, reversed: true))
    }

    @Test func unaPlaylistTieneAdemásSuOrden() {
        _ = NSApplication.shared
        let root = root(.playlist(id: "p.1", library: true), .detail(DetailHeader(title: "Lista"), tracks: [], more: []))
        let titles = items(NSHostingMenu(rootView: PageMenu(root: root))).map(\.title)
        #expect(titles.contains(L10n.sortPlaylistOrder.text) && !titles.contains(L10n.sortAscending.text), "su orden no tiene sentido al revés")
    }

    @Test func dondeNoHayListaSeApagan() {
        _ = NSApplication.shared
        func enabled(_ root: RootModel?) -> [Bool] {
            [items(NSHostingMenu(rootView: PageMenu(root: root))).dropFirst().contains(where: \.isEnabled), items(NSHostingMenu(rootView: FindInPageButton(root: root))).first?.isEnabled ?? false]
        }
        #expect(enabled(root(.librarySongs, songs)) == [true, true])
        #expect(enabled(root(.album(id: "7", library: false), .detail(DetailHeader(title: "Costa"), tracks: [], more: []))) == [false, true], "un álbum se lee en su orden")
        #expect(enabled(root(.home, .shelves(title: "Inicio", []))) == [false, false] && enabled(nil) == [false, false])
        let find = items(NSHostingMenu(rootView: FindInPageButton(root: root(.librarySongs, songs)))).first
        #expect(find?.keyEquivalent == "f" && find?.keyEquivalentModifierMask.intersection([.command, .option, .shift, .control]) == [.command, .option])
    }

    // MARK: Mezcla de la biblioteca

    @Test func laMezclaVaDetrásDeAnteriorConSuAtajo() throws {
        _ = NSApplication.shared
        var mixes = 0
        let player = PlayerBarModel(actions: PlayerBarActions(playLibraryMix: { mixes += 1 }))
        let menu = NSHostingMenu(rootView: PlayerMenu(player: player, root: nil)), all = items(menu)
        let index = try #require(all.firstIndex { $0.title == L10n.libraryMix.text }), mix = all[index]
        #expect(all[index - 1].title == L10n.previousTrack.text)
        #expect(mix.keyEquivalent == " " && mix.keyEquivalentModifierMask.intersection([.command, .option, .shift, .control]) == .option)
        #expect(mix.isEnabled && !all[index - 1].isEnabled, "no hace falta que suene nada")
        menu.performActionForItem(at: menu.index(of: mix))
        #expect(mixes == 1)
        #expect(items(NSHostingMenu(rootView: PlayerMenu(player: PlayerBarModel(), root: nil))).first { $0.title == L10n.libraryMix.text }?.isEnabled == false)
    }

    @Test func laMezclaTieneBotónEnCancionesYSoloAhí() async throws {
        #expect(NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: nil) != nil)
        func labels(_ route: Route, _ player: PlayerBarModel) async throws -> [String] {
            _ = NSApplication.shared
            source.page = route == .librarySongs ? songs : .grid(title: "Álbumes", [])
            let mounted = Mounted(RootView(source: source, initialRoute: route, player: player), size: CGSize(width: 1_000, height: 600), styleMask: [.titled, .fullSizeContentView], isAccessible: true)
            defer { mounted.close() }
            await mounted.settle(20)
            return mounted.elements(in: try #require(mounted.window.contentView?.superview)).map(\.label)
        }
        let player = PlayerBarModel(actions: PlayerBarActions(playLibraryMix: {}))
        #expect(try await labels(.librarySongs, player).contains(L10n.libraryMix.text))
        #expect(try await !labels(.libraryAlbums, player).contains(L10n.libraryMix.text))
        #expect(try await !labels(.librarySongs, PlayerBarModel()).contains(L10n.libraryMix.text))
    }
}
