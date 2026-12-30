import SwiftUI
import Testing
@testable import PrestoUI

/// Lo que se puede hacer con un álbum o una playlist desde su cabecera.
@MainActor
@Suite("Cabecera de álbum y de playlist", .serialized)
struct DetailHeaderActionsTests {
    private static let header = DetailHeader(title: "Disco", subtitle: "Ana")
    private static let tracks = [TrackRow(id: "1", title: "Una", artist: "Ana", isExplicit: true)]

    private func mount(_ route: Route, _ source: RecordingSource, tracks: [TrackRow] = tracks) async -> Mounted {
        let root = RootModel(source: source, initialRoute: route, isDebugPanelVisible: false, defaults: .temporary())
        let mounted = Mounted(DetailHeaderView(header: Self.header, tracks: tracks, page: PageModel(route: route, source: source)).environment(root), isAccessible: true)
        await mounted.settle()
        return mounted
    }

    @Test func laTarjetaEsLaDeLaPágina() throws {
        let album = try #require(Self.header.card(for: .album(id: "7", library: false), tracks: Self.tracks))
        #expect(album == MediaCard(id: "7", title: "Disco", subtitle: "Ana", isExplicit: true, route: .album(id: "7", library: false)))
        #expect(Self.header.card(for: .playlist(id: "p.1", library: true), tracks: Self.tracks)?.hasMenu == true)
        #expect(Self.header.card(for: .librarySongs, tracks: Self.tracks) == nil)
    }

    @Test(arguments: [Route.album(id: "7", library: false), .playlist(id: "p.1", library: true)])
    func llevaLaEstrellaYElMenú(_ route: Route) async throws {
        let source = RecordingSource()
        let mounted = await mount(route, source)
        defer { mounted.close() }
        #expect(source.asked.map(\.route) == [route], "se pregunta si es favorito, una vez")
        #expect(mounted.element(L10n.more.text) != nil)
        try #require(mounted.element(L10n.isFavorite.text)).press()
        #expect(source.orders.count == 1 && source.orders.first?.command == .setFavorite(true))
        guard case .card(let card)? = source.orders.first?.target else { return #expect(Bool(false)) }
        #expect(card.route == route && card.title == "Disco" && card.subtitle == "Ana")
    }

    /// Un álbum que ya no se puede escuchar se puede quitar de la biblioteca.
    @Test func sinNadaQueSuenaSiguenEncendidos() async throws {
        let source = RecordingSource()
        let mounted = await mount(.album(id: "7", library: false), source, tracks: [])
        defer { mounted.close() }
        #expect(mounted.element(L10n.play.text)?.isEnabled == false && mounted.element(L10n.shuffle.text)?.isEnabled == false)
        #expect(mounted.element(L10n.isFavorite.text)?.isEnabled == true && mounted.element(L10n.more.text)?.isEnabled == true)
    }

    @Test func conLaEdiciónApagadaLaEstrellaSoloSaleSiLoEs() async {
        let source = RecordingSource()
        source.canEditLibrary = false
        let mounted = await mount(.album(id: "7", library: false), source)
        defer { mounted.close() }
        #expect(mounted.element(L10n.isFavorite.text) == nil && mounted.element(L10n.more.text) != nil)
        source.favorites?.set(album: "7", true)
        await mounted.settle()
        #expect(mounted.element(L10n.isFavorite.text) != nil)
        mounted.element(L10n.isFavorite.text)?.press()
        #expect(source.orders.isEmpty)
    }

    /// Ajustes está en otra ventana: el cambio se tiene que ver en la página que ya hay, y sin montarla otra
    /// vez, que perdería la posición y lo elegido.
    @Test func encenderYApagarLaEdiciónSeVeSinMontarLaPáginaOtraVez() async throws {
        let source = RecordingSource()
        source.page = .detail(Self.header, tracks: Self.tracks, more: [Shelf(id: "más", title: "Más", items: [MediaCard(id: "8", title: "Otro", route: .album(id: "8", library: false))])])
        source.canEditLibrary = false
        let mounted = Mounted(RootView(source: source, initialRoute: .album(id: "7", library: false)), size: CGSize(width: 1000, height: 900), isAccessible: true)
        defer { mounted.close() }
        await mounted.settle(20)
        func row() -> [String] { mounted.elements.first { $0.label.hasPrefix("Una") && !$0.actions.isEmpty }?.actions.map(\.name) ?? [] }
        #expect(source.askedTracks == ["1"] && !row().isEmpty && !row().contains(L10n.addToFavorites.text))
        #expect(mounted.element(L10n.isFavorite.text) == nil)
        let asked = source.asked.map(\.id)

        source.canEditLibrary = true
        await mounted.settle(20)
        #expect(row().contains(L10n.addToFavorites.text) && mounted.element(L10n.isFavorite.text) != nil)
        #expect(source.asked.map(\.id) == asked + ["8"], "de las tarjetas que ya se ven se pregunta ahora")
        source.canEditLibrary = false
        await mounted.settle(20)
        #expect(!row().contains(L10n.addToFavorites.text) && mounted.element(L10n.isFavorite.text) == nil)
        #expect(source.askedTracks == ["1"], "es la misma página")
    }
}
