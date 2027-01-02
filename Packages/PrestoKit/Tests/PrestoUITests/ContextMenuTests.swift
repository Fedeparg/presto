import PreferencesTestSupport
import SwiftUI
import Testing
@testable import PrestoUI

/// El clic derecho de verdad en lo que antes no tenía menú, y lo que VoiceOver ofrece en su lugar.
@MainActor
@Suite("Menús contextuales", .alone)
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

    enum SongList: CaseIterable { case playlist, album, artist, libraryArtist, search }

    /// VoiceOver opens the menu of any song, wherever it is listed.
    @Test(arguments: SongList.allCases) func everySongOpensItsMenu(_ list: SongList) async throws {
        let songs = (0..<6).map { TrackRow(id: "\($0)", title: "Tema \($0)", artist: "Ana", album: "Costa", durationMs: 61_000) }
        func mount(_ content: PageContent, _ route: Route) async -> Mounted {
            source.page = content
            let root = RootModel(source: source, initialRoute: route, isDebugPanelVisible: false, defaults: .temporary()), page = root.page(for: root.navigation.current)
            page.activate(paint: nil)
            return Mounted(PageStateView(page: page).environment(root), size: CGSize(width: 1000, height: 900), isAccessible: true)
        }
        let mounted: Mounted
        var restore: () -> Void = {}
        switch list {
        case .playlist: mounted = await mount(.tracks(title: "Lista", songs), .playlist(id: "1", library: true))
        case .album: mounted = await mount(.detail(DetailHeader(title: "Costa", subtitle: "Ana"), tracks: songs, more: []), .album(id: "1", library: false))
        case .artist:
            mounted = await mount(.artist(ArtistHeader(name: "Ana", highlights: ArtistHighlights(release: nil, title: "Populares", songs: songs, details: [])), []), .artist(id: "1", library: false))
        case .libraryArtist:
            let album = SavedArtist.Album(card: MediaCard(id: "1", title: "Costa", route: .album(id: "1", library: true)), tracks: songs)
            mounted = await mount(.libraryArtist(SavedArtist(card: artist, albums: [album])), .artist(id: "1", library: true))
        case .search:
            source.foundInLibrary = LibrarySearchContent(songs: songs, songsRoute: .shelf(id: "library-search", title: "te"))
            let root = RootModel(source: source, initialRoute: .search, search: source, isDebugPanelVisible: false, defaults: .temporary()), scope = root.search.scope
            root.search.setScope(.library)
            root.search.setText("te")
            root.search.submit()
            let results = try #require(root.search.resultsPage)
            restore = { root.search.setScope(scope) }
            mounted = Mounted(SearchResultsView(search: root.search, page: results).environment(root), size: CGSize(width: 1000, height: 900), isAccessible: true)
        }
        defer { mounted.close(); restore() }
        func row() -> Mounted.Element? { mounted.elements.first { $0.role == "AXButton" && $0.label.hasPrefix("Tema 3") } }
        #expect(await mounted.until { row() != nil })
        let found = try #require(row()), frame = mounted.window.convertFromScreen(found.frame)
        #expect(found.opensMenu && !found.actions.isEmpty)
        #expect(mounted.menu(x: frame.midX, y: 900 - frame.midY).contains(L10n.getInfo.text), "the right click still finds it")
    }

    @Test func enSuPropiaPáginaNoOfreceIrAlArtista() {
        #expect(MenuCommand.groups(for: .card(artist), on: .artist(id: "9", library: false), links: MusicLinks(), library: nil).isEmpty)
        #expect(MenuCommand.groups(for: .card(artist), on: .home, links: MusicLinks(), library: nil) == [[.goToArtist([ArtistLink(name: "Ana", route: .artist(id: "9", library: false))])]])
    }

    /// Lo mismo que en una lista: verlo, añadirlo o quitarlo, ir al artista y compartirlo.
    @Test func laTarjetaDeUnVídeo() async {
        source.menu = LibraryMenuState(membership: .canRemove)
        source.known = MusicLinks(artists: [ArtistLink(name: "Ana", route: .artist(id: "9", library: false))], address: URL(string: "https://music.apple.com/es/music-video/77"))
        let mounted = await mount(MediaCardView(card: video, side: 160))
        defer { mounted.close() }
        #expect(mounted.menu(x: 60, y: 40) == [L10n.play, .getInfo, .goToItsArtist, .shareVideo, .removeFromLibrary].map(\.text))
        #expect(source.linked.last == .track(TrackRow(id: "77", title: "Faro", artist: "Ana", isVideo: true), route: .libraryMusicVideos), "se pregunta por el vídeo, no por la tarjeta")
        let actions = Set(mounted.elements.flatMap { $0.actions.map(\.name) })
        #expect(actions == [L10n.play.text], "ni se marca ni va a la cola")
    }

    /// Con VoiceOver encendido, la fila y la tarjeta ofrecen todo lo de su menú, sin submenús.
    @Test func conVoiceOverEstáTodoLoDelMenú() async throws {
        let playlists = [LibraryPlaylistChoice(id: "p.1", name: "Mía")]
        source.menu = LibraryMenuState(membership: .canAdd, isFavorite: false, isSuggestedLess: false, playlists: playlists, canRemoveFromPlaylist: true)
        let artists = [ArtistLink(name: "Ana", route: .artist(id: "9", library: false)), ArtistLink(name: "Eva", route: .artist(id: "8", library: false))]
        source.known = MusicLinks(album: .album(id: "70", library: false), artists: artists, address: URL(string: "https://music.apple.com/es/song/5"), station: .song("5"), playlists: playlists + [LibraryPlaylistChoice(id: "p.2", name: "Verano")])
        let track = TrackRow(id: "5", title: "Faro", artist: "Ana"), route = Route.playlist(id: "p.1", library: true)
        let root = RootModel(source: source, initialRoute: route, isDebugPanelVisible: false, defaults: .temporary())
        var copied: [String] = [], said: [String] = []
        root.info.copy = { copied.append($0) }
        root.info.say = { said.append($0) }
        func mounted(_ view: some View) async -> Mounted {
            let mounted = Mounted(view.environment(root).environment(\.offersEveryMenuAction, true), size: CGSize(width: 300, height: 300), isAccessible: true)
            await mounted.settle()
            return mounted
        }
        let row = await mounted(Text(verbatim: "Faro").modifier(TrackAccessibility(track: track, route: route) {}))
        let card = await mounted(Text(verbatim: "Faro").modifier(MenuAccessibility(target: .track(track, route: route), root: root)))
        defer { for mounted in [row, card] { mounted.close() } }
        let common = [
            L10n.addToLibrary.text, L10n.addToPlaylist.text, L10n.playNext.text, L10n.playLast.text, L10n.createStation.text, L10n.addToFavorites.text, L10n.suggestLess.text,
            L10n.getInfo.text, L10n.goToAlbum.text, L10n.goToArtist.text("Ana"), L10n.goToArtist.text("Eva"), L10n.showInNamedPlaylist.text("Verano"), L10n.copyLink.text, L10n.removeFromPlaylist.text,
        ]
        #expect(Set(row.elements.flatMap { $0.actions.map(\.name) }) == Set(common + [L10n.selectionAdd.text]), "activarla ya la reproduce")
        #expect(Set(card.elements.flatMap { $0.actions.map(\.name) }) == Set(common + [L10n.play.text]))
        #expect(row.elements.flatMap { $0.actions.map(\.name) }.filter(common.contains) == common, "en el orden del menú")

        let element = try #require(row.elements.first { !$0.actions.isEmpty })
        for action in [L10n.addToLibrary, .suggestLess, .removeFromPlaylist, .createStation, .copyLink, .addToPlaylist] { #expect(element.perform(action.text), "\(action)") }
        #expect(source.orders.map(\.command) == [.addToLibrary, .suggestLess(true), .removeFromPlaylist] && source.stations == [.song("5")])
        #expect(copied == ["https://music.apple.com/es/song/5"] && said == [L10n.infoLinkCopied.text])

        // Las playlists, en una hoja: pueden ser cientos.
        let choice = try #require(root.editing.choice)
        #expect(choice.playlists == playlists && choice.target == .track(track, route: route))
        let sheet = await mounted(PlaylistChooserList(choice: choice, root: root))
        defer { sheet.close() }
        sheet.element("Mía")?.press()
        #expect(source.orders.last?.command == .addToPlaylist(id: "p.1") && root.editing.choice == nil)
        sheet.element(L10n.newPlaylist.text)?.press()
        #expect(root.editing.prompt == nil, "primero se va la hoja")
        root.editing.askPending()
        #expect(root.editing.prompt == .newPlaylist(choice.target))

        // Lo que cambia en la biblioteca cambia las acciones.
        source.menu?.membership = .canRemove
        source.libraryRevision?.bump()
        await row.settle(20)
        #expect(row.elements.flatMap { $0.actions.map(\.name) }.contains(L10n.removeFromLibrary.text))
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
        let songMenu = [L10n.addToLibrary, .play, .playNext, .playLast, .addToFavorites, .getInfo].map(\.text)
        // Antes va el del campo de texto, que es del sistema.
        #expect(mounted.menus(x: 200).drop { !$0.contains(L10n.addToLibrary.text) } == [first + [L10n.goToItsArtist.text], songMenu], "un término solo se puede buscar, y de un artista no hay información")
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
        let titles = [L10n.play, .playNext, .playLast, .removeFromFavorites, .getInfo, .removeFromLibrary].map(\.text)
        #expect(mounted.menus(x: 200).drop { !$0.contains(L10n.getInfo.text) } == [titles])
    }

    /// Lo fijado y las playlists de la barra lateral. Con la edición apagada queda lo que no edita.
    @Test(arguments: [true, false]) func laBarraLateral(_ canEdit: Bool) async throws {
        source.canEditLibrary = canEdit
        source.menu = LibraryMenuState(membership: .canRemove, isFavorite: false)
        source.sidebar = SidebarContents(
            playlists: [SidebarPlaylist(id: "p.1", name: "Mía", route: .playlist(id: "p.1", library: true))],
            pins: [SidebarPin(id: "9", title: "Ana", shape: .circle, route: .artist(id: "9", library: false))]
        )
        let name = ScratchPreferences.name()
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "sidebar.pins.expanded")
        let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        let mounted = Mounted(SidebarView(root: root).environment(root).defaultAppStorage(defaults), size: CGSize(width: 240, height: 800), isAccessible: true)
        defer { mounted.close() }
        await mounted.settle(20)
        let artist: [L10n] = canEdit ? [.addToFavorites, .goToItsArtist, .removeFromLibrary] : [.goToItsArtist]
        let playlist: [L10n] = canEdit ? [.moveToFolder, .play, .shuffle, .playNext, .playLast, .addToFavorites, .getInfo, .removeFromLibrary] : [.play, .shuffle, .playNext, .playLast, .getInfo]
        // «Todas las playlists» y su cabecera solo sirven para hacer carpetas.
        #expect(mounted.menus(x: 120) == [artist.map(\.text)] + (canEdit ? [[L10n.newFolder.text]] : []) + [playlist.map(\.text)])
        #expect(Set(source.asked.map(\.id)) == (canEdit ? ["9", "p.1"] : []), "sin edición no se enseña si es favorita: no se pregunta")
    }

    /// Como en Música: reproducirla y compartirla. No se marca ni va en la cola, tampoco con VoiceOver.
    @Test func laTarjetaDeUnaEmisora() async {
        source.menu = nil
        source.known = MusicLinks(address: URL(string: "https://music.apple.com/es/station/ra.1"))
        let mounted = await mount(MediaCardView(card: MediaCard(id: "ra.1", title: "Emisora", route: .station(id: "ra.1"), playable: .station(id: "ra.1", isLive: false)), side: 160))
        defer { mounted.close() }
        #expect(mounted.menu(x: 60, y: 60) == [L10n.play.text, L10n.shareStation.text])
        #expect(Set(mounted.elements.flatMap { $0.actions.map(\.name) }).isDisjoint(with: [L10n.addToFavorites, .playNext, .playLast].map(\.text)))
    }

    /// Lo que no tiene nada que ofrecer sigue sin menú.
    @Test func unaListaNoTiene() {
        #expect(!MediaCard(id: "s", title: "Lista", route: .shelf(id: "s", title: "Lista")).hasMenu)
    }
}
