import SwiftUI
import Testing
@testable import PrestoUI

/// El clic derecho de verdad en lo que antes no tenía menú, y lo que VoiceOver ofrece en su lugar.
@MainActor
@Suite("Menús contextuales", .serialized)
struct ContextMenuTests {
    private let source = RecordingSource()
    private let artist = MediaCard(id: "9", title: "Ana", shape: .circle, route: .artist(id: "9", library: false))
    private let video = MediaCard(id: "v", title: "Faro", subtitle: "Ana", shape: .wide, playable: .video(VideoItem(id: "i.v", catalogID: "77", title: "Faro", artist: "Ana")))

    private func mount(_ view: some View, route: Route = .home) async -> Mounted {
        let root = RootModel(source: source, initialRoute: route, isDebugPanelVisible: false, defaults: .temporary())
        let mounted = Mounted(view.environment(root).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading), size: CGSize(width: 300, height: 300), isAccessible: true)
        await mounted.settle()
        return mounted
    }

    @Test func laTarjetaDeUnArtista() async {
        source.menu = LibraryMenuState(isFavorite: false)
        let mounted = await mount(MediaCardView(card: artist, side: 160))
        defer { mounted.close() }
        #expect(mounted.menu(x: 60, y: 60) == [L10n.addToFavorites.text, L10n.goToItsArtist.text])
        #expect(mounted.elements.first { $0.role == "AXButton" }?.opensMenu == true, "VoiceOver también lo abre")
        #expect(mounted.elements.contains { $0.perform(L10n.addToFavorites.text) })
        #expect(source.orders.map(\.command) == [.setFavorite(true)] && source.orders.first?.target == .card(artist))
    }

    @Test func enSuPropiaPáginaNoOfreceIrAlArtista() {
        #expect(MenuCommand.groups(for: .card(artist), on: .artist(id: "9", library: false), links: MusicLinks(), library: nil).isEmpty)
        #expect(MenuCommand.groups(for: .card(artist), on: .home, links: MusicLinks(), library: nil) == [[.goToArtist([ArtistLink(name: "Ana", route: .artist(id: "9", library: false))])]])
    }

    /// Lo mismo que en una lista: verlo, ir al artista y compartirlo. No se edita.
    @Test func laTarjetaDeUnVídeo() async {
        source.menu = nil
        source.known = MusicLinks(artists: [ArtistLink(name: "Ana", route: .artist(id: "9", library: false))], address: URL(string: "https://music.apple.com/es/music-video/77"))
        let mounted = await mount(MediaCardView(card: video, side: 160))
        defer { mounted.close() }
        #expect(mounted.menu(x: 60, y: 40) == [L10n.play.text, L10n.goToItsArtist.text, L10n.share.text, L10n.getInfo.text])
        #expect(source.linked.last == .track(TrackRow(id: "77", title: "Faro", artist: "Ana", isVideo: true), route: .libraryMusicVideos), "se pregunta por el vídeo, no por la tarjeta")
        let actions = Set(mounted.elements.flatMap { $0.actions.map(\.name) })
        #expect(actions == [L10n.play.text], "ni se marca ni va a la cola")
    }

    /// En una lista, un vídeo tampoco se marca ni va a la cola: ni con la estrella, ni con VoiceOver.
    @Test func laFilaDeUnVídeo() async {
        for isVideo in [false, true] {
            let track = TrackRow(id: "77", title: "Faro", artist: "Ana", isVideo: isVideo), route = Route.playlist(id: "pl.x", library: false)
            let root = RootModel(source: source, initialRoute: route, isDebugPanelVisible: false, defaults: .temporary())
            let row = await mount(Text(verbatim: "Faro").modifier(TrackAccessibility(track: track, route: route)).environment(\.isRowSelected, true))
            let found = await mount(Text(verbatim: "Faro").modifier(MenuAccessibility(target: .track(track, route: route), root: root)))
            let star = await mount(TrackFavoriteStar(track: track, index: 0, route: route, isActive: true))
            defer { for mounted in [row, found, star] { mounted.close() } }
            for mounted in [row, found] {
                let names = Set(mounted.elements.flatMap { $0.actions.map(\.name) })
                #expect(names.isDisjoint(with: [L10n.addToFavorites.text, L10n.playNext.text, L10n.playLast.text]) == isVideo, "\(names)")
            }
            #expect((star.element(L10n.isFavorite.text) == nil) == isVideo)
        }
    }

    @Test func lasSugerenciasDeBuscar() async {
        source.menu = LibraryMenuState(membership: .canAdd, isFavorite: false)
        let song = MediaCard(id: "5", title: "Una", playable: .track(TrackRow(id: "5", title: "Una", artist: "Ana")))
        source.suggested = [.term(search: "ana", display: "ana"), .item(artist), .item(song)]
        let root = RootModel(source: source, initialRoute: .search, search: source, isDebugPanelVisible: false, defaults: .temporary())
        root.search.setScope(.appleMusic)
        let mounted = Mounted(SearchPage(landing: root.page(for: root.navigation.current), search: root.search).environment(root), size: CGSize(width: 700, height: 500), isAccessible: true)
        defer { mounted.close() }
        await mounted.settle()
        root.search.setText("ana")
        await mounted.settle(20)
        let first = [L10n.addToLibrary.text, L10n.addToFavorites.text]
        let songMenu = [L10n.play, .playNext, .playLast, .addToLibrary, .addToFavorites, .getInfo].map(\.text)
        // El primero es el del campo de texto.
        #expect(mounted.menus(x: 200).dropFirst() == [first + [L10n.goToItsArtist.text], songMenu], "un término solo se puede buscar, y de un artista no hay información")
        #expect(mounted.elements.first { $0.label.contains("Una") }?.perform(L10n.addToFavorites.text) == true)
        #expect(source.orders.map(\.command) == [.setFavorite(true)])
    }

    @Test func lasCancionesDeLaBibliotecaMientrasSeEscribe() async {
        source.menu = LibraryMenuState(membership: .canRemove, isFavorite: true)
        source.foundInLibrary = LibrarySearchContent(songs: [TrackRow(id: "i.5", title: "Una", artist: "Ana")], songsRoute: .librarySongs)
        let root = RootModel(source: source, initialRoute: .search, search: source, isDebugPanelVisible: false, defaults: .temporary())
        root.search.setScope(.library)
        let mounted = Mounted(SearchPage(landing: root.page(for: root.navigation.current), search: root.search).environment(root), size: CGSize(width: 700, height: 500), isAccessible: true)
        defer { mounted.close() }
        root.search.setText("una")
        await mounted.settle(20)
        let titles = [L10n.play, .playNext, .playLast, .removeFromFavorites, .removeFromLibrary, .getInfo].map(\.text)
        #expect(mounted.menus(x: 200).dropFirst() == [titles])
    }

    /// Lo fijado y las playlists de la barra lateral. Con la edición apagada queda lo que no edita.
    @Test(arguments: [true, false]) func laBarraLateral(_ canEdit: Bool) async throws {
        source.canEditLibrary = canEdit
        source.menu = LibraryMenuState(membership: .canRemove, isFavorite: false)
        source.sidebar = SidebarContents(
            playlists: [SidebarPlaylist(id: "p.1", name: "Mía", route: .playlist(id: "p.1", library: true))],
            pins: [SidebarPin(id: "9", title: "Ana", shape: .circle, route: .artist(id: "9", library: false))]
        )
        let name = "presto.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "sidebar.pins.expanded")
        let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        let mounted = Mounted(SidebarView(root: root).environment(root).defaultAppStorage(defaults), size: CGSize(width: 240, height: 800), isAccessible: true)
        defer { mounted.close() }
        await mounted.settle(20)
        let artist: [L10n] = canEdit ? [.addToFavorites, .goToItsArtist, .removeFromLibrary] : [.goToItsArtist]
        let playlist: [L10n] = [.play, .playNext, .playLast] + (canEdit ? [.addToFavorites, .moveToFolder, .removeFromLibrary] : []) + [.getInfo]
        // «Todas las playlists» y su cabecera solo sirven para hacer carpetas.
        #expect(mounted.menus(x: 120) == [artist.map(\.text)] + (canEdit ? [[L10n.newFolder.text]] : []) + [playlist.map(\.text)])
        #expect(Set(source.asked.map(\.id)) == (canEdit ? ["9", "p.1"] : []), "sin edición no se enseña si es favorita: no se pregunta")
    }

    /// Lo que no tiene nada que ofrecer sigue sin menú.
    @Test func unaEmisoraNoTiene() {
        #expect(!MediaCard(id: "ra.1", title: "Emisora", playable: .station(id: "ra.1", isLive: false)).hasMenu)
        #expect(!MediaCard(id: "s", title: "Lista", route: .shelf(id: "s", title: "Lista")).hasMenu)
    }
}
