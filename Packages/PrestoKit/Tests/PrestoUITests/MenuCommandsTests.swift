import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

private let album = Route.album(id: "70", library: false), otherAlbum = Route.album(id: "71", library: false)

@MainActor
private final class Source: PageSource {
    /// Lo que enseña cada página. La que no esté, todavía no ha llegado.
    var pages: [Route: [TrackRow]] = [
        .librarySongs: ["1", "2", "500"].map { TrackRow(id: $0, title: "Canción \($0)", artist: "Ana") },
        album: ["499", "500"].map { TrackRow(id: $0, title: "Canción \($0)", artist: "Ana") },
        otherAlbum: [TrackRow(id: "9", title: "Otra", artist: "Eva")],
    ]
    /// Las que llegan después de abrirlas.
    var late: [Route: [TrackRow]] = [:]
    var known = MusicLinks(album: album)
    var answer: MusicLinks?
    var canEditLibrary = true
    var state = LibraryMenuState(membership: .canAdd, isFavorite: false, playlists: [])

    func cachedState(for route: Route) -> PageState? { pages[route].map { PageState(content: .tracks(title: "", $0)) } }
    func states(for route: Route) -> AsyncStream<PageState> {
        let tracks = late[route]
        return AsyncStream { continuation in
            if let tracks { continuation.yield(PageState(content: .tracks(title: "", tracks))) }
            continuation.finish()
        }
    }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
    func links(of target: LibraryTarget) -> MusicLinks { known }
    func findLinks(of target: LibraryTarget) async -> MusicLinks? { answer }
    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? { state }
}

private func playing(_ id: String = "500", isLive: Bool = false, repeatMode: NowPlaying.RepeatMode = .off, isPlaying: Bool = true) -> NowPlaying {
    NowPlaying(id: "entry", trackIDs: [id], title: "Faro", artist: "Ana", isPlaying: isPlaying, duration: 200, isLive: isLive, repeatMode: repeatMode)
}

@MainActor
private func player(_ now: NowPlaying?, log: @escaping @MainActor (String) -> Void = { _ in }) -> PlayerBarModel {
    let model = PlayerBarModel(nowPlaying: now)
    model.actions = PlayerBarActions(
        togglePlayPause: { log("play") }, next: { log("next") }, previous: { log("previous") },
        // Como el motor: solo sabe pasar al modo siguiente.
        cycleRepeat: { [unowned model] in
            log("repeat")
            model.nowPlaying?.repeatMode = switch model.nowPlaying?.repeatMode { case .off: .all; case .all: .one; default: .off }
        }
    )
    return model
}

@MainActor
@Suite("Órdenes de los menús")
struct MenuCommandsTests {
    private let source = Source()

    private func root(_ route: Route = .home, _ now: NowPlaying? = playing()) -> RootModel {
        RootModel(source: source, initialRoute: route, player: player(now), isDebugPanelVisible: false)
    }

    private func selected(_ root: RootModel) -> String? { root.selectedTrack?.track.id }
    // MARK: Repetir

    @Test(arguments: RepeatChoice.allCases, RepeatChoice.allCases)
    func seEligeElModoPidiendoLosPasosQueFaltan(_ from: RepeatChoice, _ to: RepeatChoice) {
        var log: [String] = []
        let model = player(playing(repeatMode: from.mode)) { log.append($0) }
        model.setRepeatMode(to.mode)
        #expect(model.nowPlaying?.repeatMode == to.mode)
        let all = RepeatChoice.allCases
        #expect(log.count == (all.firstIndex(of: to)! - all.firstIndex(of: from)! + 3) % 3)
    }

    @Test func enDirectoNoSeCambiaElModo() {
        var log: [String] = []
        player(playing(isLive: true)) { log.append($0) }.setRepeatMode(.one)
        #expect(log.isEmpty)
    }
    // MARK: Navegación

    @Test func conLaLetraAPantallaCompletaNoSeNavega() {
        let root = root()
        root.open(album)
        root.open(otherAlbum)
        root.goBack()
        #expect(root.canNavigate && root.canGoBackFromMenu && root.canGoForwardFromMenu)
        root.toggleLyricsFullScreen()
        #expect(!root.canNavigate && !root.canGoBackFromMenu && !root.canGoForwardFromMenu)
    }
    // MARK: Ir a la canción actual

    @Test func siEstáEnLaListaQueSeVeLaSeleccionaSinMoverse() {
        let root = root(.librarySongs)
        let task = root.goToCurrentSong()
        #expect(task == nil && root.navigation.current.route == .librarySongs && selected(root) == "500")
        #expect(root.revealRequest?.index == 2, "y pide que se vea")
    }

    @Test func siNoEstáAbreSuÁlbumYLaSelecciona() async {
        let root = root(.home)
        await root.goToCurrentSong()?.value
        #expect(root.navigation.current.route == album && selected(root) == "500" && root.revealRequest?.index == 1)
        #expect(root.navigation.canGoBack, "se puede volver")
    }

    @Test func esperaAQueSeSepaElÁlbumYAQueLlegueSuContenido() async {
        source.late[album] = source.pages.removeValue(forKey: album)
        source.known = MusicLinks(canFindMore: true)
        source.answer = MusicLinks(album: album)
        let root = root(.home)
        await root.goToCurrentSong()?.value
        #expect(root.navigation.current.route == album && selected(root) == "500")
    }

    @Test func desdeElÁlbumDeOtraTambiénLlega() async {
        source.known = MusicLinks(canFindMore: true)
        source.answer = MusicLinks(album: album)
        let root = root(otherAlbum)
        await root.goToCurrentSong()?.value
        #expect(root.navigation.current.route == album && selected(root) == "500")
    }

    @Test func siSeVaAOtraPáginaMientrasLlegaSeDejaEstar() async {
        source.pages[album] = nil
        let root = root(.home)
        let task = root.goToCurrentSong()
        root.select(section: .librarySongs)
        await task?.value
        #expect(root.navigation.current.route == .librarySongs && selected(root) == nil && root.revealRequest == nil)
    }

    /// Aunque el otro álbum tenga la canción, no se le selecciona nada a quien se ha ido a mirarlo.
    @Test func siSeVaAOtroÁlbumMientrasLlegaTampocoSeLeSelecciona() async {
        source.pages[album] = nil
        let third = Route.album(id: "72", library: false)
        source.pages[third] = [TrackRow(id: "500", title: "Canción 500", artist: "Ana")]
        let root = root(.home)
        let task = root.goToCurrentSong()
        root.open(third)
        await task?.value
        #expect(root.navigation.current.route == third && selected(root) == nil && root.revealRequest == nil)
    }

    @Test func soloConUnaCanciónYConLaPáginaALaVista() {
        #expect(root().canGoToCurrentSong)
        #expect(!root(.home, nil).canGoToCurrentSong, "sin nada que suene")
        #expect(!root(.home, playing(isLive: true)).canGoToCurrentSong, "en directo")
        #expect(!RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false).canGoToCurrentSong, "sin reproductor")
        let card = NowPlaying(id: "card:1", title: "Disco", artist: "Ana", isPlaying: true, isLoading: true)
        let loading = root(.home, card)
        #expect(!loading.canGoToCurrentSong && loading.playingSong == nil, "con una tarjeta cargando")
        loading.player?.nowPlaying = playing()
        #expect(loading.canGoToCurrentSong, "al llegar sus canciones")
        let full = root(.librarySongs)
        full.toggleLyricsFullScreen()
        #expect(!full.canGoToCurrentSong && full.goToCurrentSong() == nil && selected(full) == nil)
    }
    // MARK: La canción que suena

    @Test func elSubmenúDeLaQueSuenaNecesitaUnaCanción() {
        #expect(root().playingSong?.now.trackIDs == ["500"])
        #expect(root(.home, nil).playingSong == nil)
        #expect(root(.home, playing(isLive: true)).playingSong == nil)
    }
    @Test func conLaLetraAPantallaCompletaNingúnMenúDeCanciónSeVaDeLaPágina() throws {
        let root = root(.librarySongs)
        root.page(for: root.navigation.current).click(0)
        source.known = MusicLinks(album: album, artists: [ArtistLink(name: "Ana", route: .artist(id: "5", library: false))])
        let selected = try #require(root.selectedTarget)
        let playing = try #require(root.playingSong)
        let song = SongMenuItems.target(try #require(SongMenuItems.row(playing.now, isExplicit: false)), in: root)
        func goes(_ target: LibraryTarget) -> Int { root.menuCommands(for: target).joined().count(where: \.leavesThePage) }
        #expect(goes(selected) == 2 && goes(song) == 2)
        root.toggleLyricsFullScreen()
        #expect(goes(selected) == 0 && goes(song) == 0)
        #expect(root.menuCommands(for: song).joined().contains(.favorite(true)), "lo demás sigue")
        #expect(!root.menuCommands(for: song).contains([]), "sin separadores de más")
    }
    // MARK: Playlist a partir de la selección

    @Test func pideElNombreDeLaPlaylistParaLaElegida() throws {
        let root = root(.librarySongs)
        #expect(root.newPlaylistPrompt == nil, "sin selección")
        root.page(for: root.navigation.current).click(1)
        let target = try #require(root.selectedTarget)
        root.newPlaylistFromSelection()
        #expect(root.editing.prompt == .newPlaylist(target) && target.track?.id == "2")
    }

    @Test func conVariasElegidasLaPlaylistLasLlevaTodas() throws {
        let root = root(.librarySongs), page = root.page(for: root.navigation.current)
        page.say = { _ in }
        page.click(2)
        page.click(0, .toggle)
        root.newPlaylistFromSelection()
        guard case .newPlaylistWith(let tracks, .librarySongs) = root.editing.prompt else { Issue.record("\(String(describing: root.editing.prompt))"); return }
        #expect(tracks.map(\.id) == ["1", "500"], "en el orden de la lista")
    }

    @Test func irALaCanciónActualDejaElegidaSoloEsa() {
        let root = root(.librarySongs), page = root.page(for: root.navigation.current)
        page.say = { _ in }
        page.selectAll(count: 3)
        #expect(selected(root) == nil && root.selectedTracks?.tracks.count == 3)
        #expect(root.goToCurrentSong() == nil && selected(root) == "500" && page.selection.count == 1)
    }

    @Test func sinPoderEditarOSinPlaylistsNoSeOfrece() {
        let root = root(.librarySongs)
        root.page(for: root.navigation.current).click(0)
        source.canEditLibrary = false
        #expect(root.newPlaylistPrompt == nil)
        source.canEditLibrary = true
        source.state.playlists = nil
        #expect(root.newPlaylistPrompt == nil)
        root.newPlaylistFromSelection()
        #expect(root.editing.prompt == nil)
    }
    // MARK: Menú del Dock

    private func dock(_ now: NowPlaying?, log: @escaping @MainActor (String) -> Void = { _ in }) -> [NSMenuItem] {
        DockMenu.make(for: player(now, log: log)).items.filter { !$0.isSeparatorItem }
    }

    @Test func elDockEnseñaLoQueSuenaYSusBotones() {
        let items = dock(playing())
        #expect(items.map(\.title) == [L10n.nowPlaying.text, "Faro", "Ana", L10n.pause.text, L10n.next.text, L10n.previous.text])
        #expect(items.map(\.isEnabled) == [false, false, false, true, true, true])
        #expect(dock(playing(isPlaying: false)).map(\.title).contains(L10n.play.text))
    }

    @Test func enElDockSeApagaLoQueNoSePuede() {
        #expect(dock(nil).map(\.title) == [L10n.play.text, L10n.next.text, L10n.previous.text])
        #expect(dock(nil).allSatisfy { !$0.isEnabled })
        #expect(dock(playing(isLive: true)).suffix(3).map(\.isEnabled) == [true, false, false])
    }

    @Test func lasÓrdenesDelDockLleganAlReproductor() throws {
        // Sin aplicación, el sistema no envía la orden: a solas no había ninguna.
        _ = NSApplication.shared
        var log: [String] = []
        let menu = DockMenu.make(for: player(playing()) { log.append($0) })
        #expect(!menu.autoenablesItems)
        for title in [L10n.pause, .next, .previous] {
            let index = try #require(menu.items.firstIndex { $0.title == title.text })
            menu.performActionForItem(at: index)
        }
        #expect(log == ["play", "next", "previous"])
    }

    @Test func unTítuloLargoSeAcortaEnElDock() {
        let long = String(repeating: "a", count: 200)
        #expect(DockMenu.shortened(long).count == DockMenu.maximumTitleLength && DockMenu.shortened(long).hasSuffix("…"))
        #expect(DockMenu.shortened("Faro") == "Faro")
    }
}
