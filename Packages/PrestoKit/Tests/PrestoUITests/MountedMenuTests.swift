import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

private let songs = ["1", "2", "500"].map { TrackRow(id: $0, title: "Canción \($0)", artist: "Ana") }

/// Las órdenes de la barra tal como las recibe AppKit: con qué atajo salen, cuándo se encienden y qué hacen.
/// El autotest no lo puede ver: en segundo plano el sistema apaga todo lo que actúa sobre la ventana activa.
@MainActor
@Suite("Las órdenes de los menús, montadas", .alone)
struct MountedMenuTests {
    private struct Order {
        let title: L10n, key: String, modifiers: NSEvent.ModifierFlags
        init(_ title: L10n, _ key: KeyEquivalent, _ modifiers: NSEvent.ModifierFlags) { (self.title, self.key, self.modifiers) = (title, String(key.character), modifiers) }
    }

    private let source = RecordingSource()
    private let player = PlayerBarModel()

    init() {
        // Sin aplicación, el sistema no envía las órdenes.
        _ = NSApplication.shared
        source.page = .tracks(title: "Canciones", songs)
        source.menu = LibraryMenuState(membership: .canAdd, isFavorite: false, playlists: [])
        player.volume = 0.5
        player.actions = PlayerBarActions(
            togglePlayPause: {}, next: {}, previous: {}, toggleShuffle: { [unowned player] in player.nowPlaying?.isShuffled.toggle() },
            // Como el motor: solo sabe pasar al modo siguiente.
            cycleRepeat: { [unowned player] in player.nowPlaying?.repeatMode = switch player.nowPlaying?.repeatMode { case .off: .all; case .all: .one; default: .off } },
            seek: { _ in }, setVolume: { _ in }, stop: { [unowned player] in player.nowPlaying = nil }
        )
    }

    private func song(isLive: Bool = false, repeatMode: NowPlaying.RepeatDisplay = .off) -> NowPlaying {
        NowPlaying(id: "entry", trackIDs: ["500"], title: "Faro", artist: "Ana", isPlaying: true, duration: 200, isLive: isLive, repeatMode: repeatMode)
    }

    private func root(_ route: Route = .librarySongs) -> RootModel {
        RootModel(source: source, initialRoute: route, player: player, isDebugPanelVisible: false, defaults: .temporary())
    }

    /// Las órdenes como quedan al abrir el menú, también las de los submenús.
    private func items(_ menu: NSMenu) -> [NSMenuItem] {
        menu.delegate?.menuNeedsUpdate?(menu)
        return menu.items.filter { !$0.isSeparatorItem }.flatMap { [$0] + ($0.submenu.map(items) ?? []) }
    }

    private func item(_ title: L10n, in menu: NSMenu) -> NSMenuItem? { items(menu).first { $0.title == title.text } }
    private func enabled(_ menu: NSMenu) -> [String] { items(menu).filter(\.isEnabled).map(\.title) }

    private func choose(_ title: L10n, in menu: NSMenu) throws {
        let item = try #require(item(title, in: menu)), owner = try #require(item.menu)
        owner.performActionForItem(at: owner.index(of: item))
    }

    private func expect(_ orders: [Order], in menu: NSMenu) {
        for order in orders {
            let item = item(order.title, in: menu)
            #expect(item?.keyEquivalent == order.key, "\(order.title.text)")
            #expect(item?.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control]) == order.modifiers, "\(order.title.text)")
        }
    }
    // MARK: Qué hay en la barra

    /// La barra entera solo se monta con la app en marcha. Su tipo ya dice qué menús la forman.
    @Test(arguments: ["NewPlaylistMenu", "SidebarItemMenu", "ViewMenu", "ViewExtrasMenu", "SongMenu", "NowPlayingSongMenu", "VideoMenu", "ControlsMenu", "AccountMenu", "HistoryMenu", "SectionMenu", "WindowMenu", "MiniPlayerOnTopToggle", "HelpMenu"])
    func laBarraLlevaCadaMenú(_ menu: String) {
        #expect(String(reflecting: PrestoCommands.Body.self).contains("PrestoUI.\(menu)"))
    }
    // MARK: Controles

    @Test func controlesConUnaCanción() throws {
        player.nowPlaying = song()
        let root = root()
        let menu = NSHostingMenu(rootView: PlayerMenu(player: player, root: root))
        expect([
            Order(.pause, .space, []), Order(.stop, ".", .command), Order(.nextTrack, .rightArrow, .command), Order(.previousTrack, .leftArrow, .command), Order(.goToCurrentSong, "l", .command),
        ], in: menu)
        #expect(enabled(menu) == [L10n.pause, .stop, .nextTrack, .previousTrack, .goToCurrentSong].map(\.text))
        try choose(.goToCurrentSong, in: menu)
        #expect(root.selectedTrack?.track.id == "500")
        try choose(.stop, in: menu)
        #expect(player.nowPlaying == nil)
    }

    @Test func controlesApagaLoQueNoSePuede() {
        func enabledOrders(_ now: NowPlaying?, _ root: RootModel?) -> [String] {
            player.nowPlaying = now
            return enabled(NSHostingMenu(rootView: PlayerMenu(player: player, root: root)))
        }
        #expect(enabledOrders(nil, root()).isEmpty, "sin nada que suene")
        #expect(enabledOrders(song(isLive: true), root()) == [L10n.pause, .stop].map(\.text), "en directo")
        let withoutWindow = enabledOrders(song(), nil)
        #expect(withoutWindow == [L10n.pause, .stop, .nextTrack, .previousTrack].map(\.text), "sin la ventana principal no hay adónde ir")
    }

    @Test func moverseYElOrden() {
        player.nowPlaying = song()
        let menu = NSHostingMenu(rootView: SeekMenu(player: player)), order = NSHostingMenu(rootView: PlaybackOrderMenu(player: player))
        expect([Order(.seekForward, .rightArrow, [.command, .option]), Order(.seekBackward, .leftArrow, [.command, .option])], in: menu)
        #expect(enabled(menu) == [L10n.seekForward, .seekBackward].map(\.text))
        #expect(enabled(order) == [L10n.shuffle, .repeatMode, .repeatChoiceOff, .repeatChoiceAll, .repeatChoiceOne].map(\.text))
        player.nowPlaying = song(isLive: true)
        #expect(enabled(NSHostingMenu(rootView: SeekMenu(player: player))).isEmpty, "en directo")
        let live = NSHostingMenu(rootView: PlaybackOrderMenu(player: player))
        // El submenú se puede abrir, como todos los del sistema; dentro no se puede elegir nada.
        #expect(enabled(live) == [L10n.repeatMode.text], "en directo")
        var station = song()
        station.isStation = true
        player.nowPlaying = station
        #expect(enabled(NSHostingMenu(rootView: SeekMenu(player: player))) == [L10n.seekForward, .seekBackward].map(\.text), "emisora de canciones")
        #expect(enabled(NSHostingMenu(rootView: PlaybackOrderMenu(player: player))) == [L10n.repeatMode.text], "emisora de canciones")
    }

    @Test(arguments: RepeatChoice.allCases, RepeatChoice.allCases)
    func repetirDejaElModoElegido(_ from: RepeatChoice, _ to: RepeatChoice) throws {
        player.nowPlaying = song(repeatMode: from.mode)
        let menu = NSHostingMenu(rootView: PlaybackOrderMenu(player: player))
        #expect(RepeatChoice.allCases.filter { item($0.title, in: menu)?.state == .on } == [from], "la marca está en el que hay")
        try choose(to.title, in: menu)
        #expect(player.nowPlaying?.repeatMode == to.mode)
    }

    /// El «…» del minirreproductor pequeño, montado como un submenú. En el grande, repetir es un botón.
    private struct MiniPlayerMenu: View {
        let model: MiniPlayerModel
        @FocusState private var focus: MiniPlayerControl?
        var body: some View { MiniPlayerMore(model: model, layout: .compact, focus: $focus) }
    }

    @Test(arguments: RepeatChoice.allCases)
    func elMinirreproductorTambiénDejaElegirElModo(_ choice: RepeatChoice) throws {
        player.nowPlaying = song(repeatMode: .all)
        let menu = NSHostingMenu(rootView: MiniPlayerMenu(model: MiniPlayerModel(player: player, isLyricsShownElsewhere: { false })))
        #expect(RepeatChoice.allCases.filter { item($0.title, in: menu)?.state == .on } == [.all])
        try choose(choice.title, in: menu)
        #expect(player.nowPlaying?.repeatMode == choice.mode)
    }

    /// Lo que se puede hacer con la canción sin salir de él: ni preguntas ni otras páginas, que son de la ventana principal.
    @Test func elMinirreproductorTieneÓrdenesParaLaCanción() throws {
        player.nowPlaying = song()
        source.known = MusicLinks(album: .album(id: "7", library: false), address: URL(string: "https://music.apple.com/es/song/500"), station: .song("500"))
        source.menu = LibraryMenuState(membership: .canRemove, isFavorite: false, isSuggestedLess: false, playlists: [])
        let root = root(.home)
        func menu(_ root: RootModel?) -> NSHostingMenu<MiniPlayerMenu> {
            NSHostingMenu(rootView: MiniPlayerMenu(model: MiniPlayerModel(player: player, isLyricsShownElsewhere: { false }, songs: { root })))
        }
        let titles = items(menu(root)).map(\.title)
        #expect(Set([L10n.createStation, .addToFavorites, .suggestLess].map(\.text)).isSubset(of: titles))
        #expect(Set(titles).isDisjoint(with: [L10n.removeFromLibrary, .goToAlbum, .getInfo, .shareSong, .addToPlaylist].map(\.text)))
        try choose(.createStation, in: menu(root))
        try choose(.suggestLess, in: menu(root))
        #expect(source.stations == [.song("500")] && source.orders.map(\.command) == [.suggestLess(true)])
        for (pin, order, command) in [(.canPin, .pinSong, .pin), (.pinned(moves: [.up, .down]), .unpinSong, .unpin)] as [(LibraryPinState, L10n, LibraryCommand)] {
            source.menu?.pin = pin
            try choose(order, in: menu(root))
            #expect(source.orders.last?.command == command)
            #expect(Set(items(menu(root)).map(\.title)).isDisjoint(with: [L10n.moveUp, .moveDown].map(\.text)), "los demás fijados no se ven")
        }
        #expect(!items(menu(nil)).map(\.title).contains(L10n.addToFavorites.text), "sin ventana principal")
    }

    /// El menú del tamaño del texto en Ajustes: elegir un paso lo guarda, y la marca está en el que hay. 137 no es
    /// un paso: lo pudo guardar otra versión.
    @Test(arguments: [100, 137, 200], TextSize.steps)
    func elegirUnTamañoDelTextoLoGuarda(_ saved: Int, _ chosen: Int) throws {
        let defaults = UserDefaults.temporary()
        defaults.set(saved, forKey: TextSize.key)
        func opened() -> NSMenu { NSHostingMenu(rootView: TextSizePicker().defaultAppStorage(defaults)) }
        func marked(_ menu: NSMenu) -> [String] { items(menu).filter { $0.state == .on }.map(\.title) }
        let menu = opened()
        #expect(marked(menu) == [TextSize.name(saved)])
        let item = try #require(items(menu).first { $0.title == TextSize.name(chosen) }), owner = try #require(item.menu)
        owner.performActionForItem(at: owner.index(of: item))
        // Elegir el que ya está marcado puede no escribir nada; el tamaño es el mismo.
        #expect(TextSize.percent(in: defaults) == chosen)
        #expect(marked(opened()) == [TextSize.name(chosen)])
    }

    /// Abrirlo pararía la prueba. El tipo ya dice que la lista de Ajustes es esa.
    @Test func elMenúDeAjustesLlevaLaListaDeTamaños() {
        #expect(String(reflecting: TextSizeSection.Body.self).contains("PrestoUI.TextSizePicker"))
    }

    @Test func elVolumen() {
        let menu = NSHostingMenu(rootView: VolumeMenu(player: player))
        expect([Order(.volumeUp, .upArrow, .command), Order(.volumeDown, .downArrow, .command), Order(.volumeMaximum, .upArrow, [.command, .shift]), Order(.volumeMinimum, .downArrow, [.command, .shift])], in: menu)
        #expect(enabled(menu) == [L10n.volumeUp, .volumeDown, .volumeMaximum, .volumeMinimum].map(\.text))
    }
    // MARK: Canción y Archivo

    @Test func laCanciónQueSuenaTieneSusÓrdenes() throws {
        player.nowPlaying = song()
        let menu = NSHostingMenu(rootView: NowPlayingSongMenu(root: root(.home)))
        #expect(item(.nowPlayingMenu, in: menu)?.isEnabled == true)
        try choose(.addToLibrary, in: menu)
        #expect(source.orders.map(\.command) == [.addToLibrary] && source.orders.first?.target.track?.id == "500")
        player.nowPlaying = nil
        #expect(enabled(NSHostingMenu(rootView: NowPlayingSongMenu(root: root(.home)))).isEmpty, "sin nada que suene")
    }

    /// Los dos menús siguen montados: se tienen que enterar de lo que cambie en la biblioteca.
    @Test(arguments: [true, false])
    func alCambiarLaBibliotecaCambianLasÓrdenes(isPlaying: Bool) async {
        player.nowPlaying = song()
        let root = root()
        root.page(for: root.navigation.current).click(2)
        let menu = isPlaying ? NSHostingMenu(rootView: AnyView(NowPlayingSongMenu(root: root))) : NSHostingMenu(rootView: AnyView(SongMenu(root: root)))
        // En «Canción», «Eliminar» está siempre, apagada si no se puede.
        #expect(item(.addToLibrary, in: menu) != nil && item(.removeFromLibrary, in: menu)?.isEnabled != true)
        source.menu = LibraryMenuState(membership: .canRemove, isFavorite: false, playlists: [LibraryPlaylistChoice(id: "p", name: "Recién creada")])
        source.libraryRevision?.bump()
        // SwiftUI pone al día el menú en la vuelta siguiente.
        #expect(await eventually { item(.removeFromLibrary, in: menu)?.isEnabled == true && item(.addToLibrary, in: menu) == nil })
        #expect(items(menu).contains { $0.title == "Recién creada" })
    }

    @Test func nuevaPlaylistConLaElegida() throws {
        let root = root()
        #expect(item(.playlistFromSelection, in: NSHostingMenu(rootView: NewPlaylistMenu(root: root)))?.isEnabled == false, "sin selección")
        root.page(for: root.navigation.current).click(1)
        let menu = NSHostingMenu(rootView: NewPlaylistMenu(root: root))
        expect([Order(.playlistFromSelection, "n", [.command, .shift])], in: menu)
        #expect(item(.playlistFromSelection, in: menu)?.isEnabled == true)
        try choose(.playlistFromSelection, in: menu)
        #expect(root.editing.prompt == root.selectedTarget.map { .newPlaylist($0) } && root.editing.prompt != nil)
    }

    /// ⌘N, sin nada elegido: se pide el nombre y se crea vacía.
    @Test func nuevaPlaylistVacía() throws {
        let root = root(.home), menu = NSHostingMenu(rootView: NewPlaylistMenu(root: root))
        expect([Order(.newPlaylistItem, "n", .command)], in: menu)
        try choose(.newPlaylistItem, in: menu)
        let prompt = try #require(root.editing.prompt)
        #expect(prompt == .newEmptyPlaylist)
        root.editing.draft = "  "
        root.editing.confirm(prompt, in: root)
        #expect(source.organized.isEmpty)
        root.editing.ask(prompt)
        root.editing.draft = " Verano "
        root.editing.confirm(prompt, in: root)
        #expect(source.organized == [.createPlaylist(name: "Verano")])
        source.canEditLibrary = false
        #expect(item(.newPlaylistItem, in: NSHostingMenu(rootView: NewPlaylistMenu(root: root)))?.isEnabled == false)
    }
}
