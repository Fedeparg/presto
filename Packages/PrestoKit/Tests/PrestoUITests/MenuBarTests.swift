import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

private let songs = ["1", "2", "500"].map { TrackRow(id: $0, title: "Canción \($0)", artist: "Ana") }
private let ana = ArtistLink(name: "Ana", route: .artist(id: "1", library: false))
private let page = Route.album(id: "70", library: false), saved = Route.album(id: "l.70", library: true)

/// La lista exacta de cada menú de la barra, con sus separadores, sus atajos y sus iconos, como los recibe el sistema.
/// Dónde queda cada uno respecto a lo que pone macOS lo mira el autotest, que tiene la barra entera.
@MainActor
@Suite("La barra de menús, la de Música", .alone)
struct MenuBarTests {
    private let source = RecordingSource(), player = PlayerBarModel()

    init() {
        _ = NSApplication.shared
        source.page = .tracks(title: "Canciones", songs)
        source.menu = nil
        player.volume = 0.5
        player.nowPlaying = NowPlaying(id: "entry", trackIDs: ["500"], title: "Faro", artist: "Ana", isPlaying: true, duration: 200)
        player.actions = PlayerBarActions(togglePlayPause: {}, next: {}, previous: {}, toggleShuffle: { [unowned player] in player.nowPlaying?.isShuffled.toggle() }, cycleRepeat: {}, seek: { _ in }, setVolume: { _ in }, playLibraryMix: {}, stop: {})
    }

    private func root(_ route: Route = .librarySongs) -> RootModel {
        RootModel(source: source, initialRoute: route, player: player, isDebugPanelVisible: false, defaults: .temporary())
    }

    // MARK: Cómo se escribe un menú

    /// «—» es un separador, «(i)» que lleva icono, «▸» que es un submenú y «·» que está apagada.
    private func lines(_ view: some View) -> [String] {
        let menu = NSHostingMenu(rootView: view)
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.update()
        return menu.items.filter { !$0.isHidden }.map { item in
            if item.isSeparatorItem { return "—" }
            let isSubmenu = item.submenu != nil
            return (item.image == nil ? "" : "(i) ") + item.title + (isSubmenu ? " ▸" : "") + (item.keyEquivalent.isEmpty ? "" : " " + Self.shortcut(item)) + (item.isEnabled || isSubmenu ? "" : " ·")
        }
    }

    private static func shortcut(_ item: NSMenuItem) -> String {
        let names: [String: String] = [" ": "Espacio", "\u{F700}": "↑", "\u{F701}": "↓", "\u{F702}": "←", "\u{F703}": "→"]
        let signs: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return signs.filter { item.keyEquivalentModifierMask.contains($0.0) }.map(\.1).joined() + (names[item.keyEquivalent] ?? item.keyEquivalent.uppercased())
    }

    private func line(_ title: L10n, _ shortcut: String = "", icon: Bool = false, submenu: Bool = false, off: Bool = false) -> String {
        (icon ? "(i) " : "") + title.text + (submenu ? " ▸" : "") + (shortcut.isEmpty ? "" : " " + shortcut) + (off ? " ·" : "")
    }

    // MARK: Archivo

    @Test func archivo() throws {
        #expect(lines(NewPlaylistMenu(root: root())) == [line(.newMenu, submenu: true)])
        let menu = NSHostingMenu(rootView: NewPlaylistMenu(root: root()))
        menu.update()
        let inside = try #require(menu.items.first?.submenu)
        inside.delegate?.menuNeedsUpdate?(inside)
        #expect(inside.items.map { $0.isSeparatorItem ? "—" : $0.title } == [L10n.newPlaylistItem, .playlistFromSelection, .newPlaylistFolder].map(\.text))
        #expect(inside.items.map(Self.shortcut).prefix(2) == ["⌘N", "⇧⌘N"])
    }

    /// Con otro diálogo delante el suyo no saldría.
    @Test func conUnDiálogoDelanteNoSeCreaNada() throws {
        func enabled(_ root: RootModel) throws -> [Bool] {
            let menu = NSHostingMenu(rootView: NewPlaylistMenu(root: root))
            menu.update()
            let inside = try #require(menu.items.first?.submenu)
            inside.delegate?.menuNeedsUpdate?(inside)
            return inside.items.map(\.isEnabled)
        }
        source.canEditLibrary = true
        source.menu = LibraryMenuState(playlists: [])
        let root = root()
        root.page(for: root.navigation.current).click(0)
        #expect(try enabled(root) == [true, true, true])
        root.info.show(ItemInfo(id: "70", kind: .album, title: "Disco")) { $0 }
        #expect(try enabled(root) == [false, false, false])
        root.info.close()
        root.editing.ask(.newEmptyPlaylist)
        #expect(try enabled(root) == [false, false, false])
        root.editing.reset()
        #expect(try enabled(root) == [true, true, true])
    }

    // MARK: Canción

    /// Sin nada elegido, las de Música y ninguna más, todas apagadas. ⌘I informa de la página, y esta no tiene.
    @Test func canciónSinNadaElegido() {
        let all = [
            line(.addToPlaylist, off: true), "—", line(.share, icon: true, off: true), "—",
            line(.playNext, off: true), line(.playLast, off: true), line(.createStation, off: true), "—", line(.getInfo, "⌘I", off: true), "—",
            line(.showArtistInLibrary, icon: true, off: true), line(.showAlbumInLibrary, icon: true, off: true), line(.showInAppleMusic, icon: true, off: true), line(.showInPlaylist, icon: true, off: true), "—",
            line(.removeFromPlaylist, off: true), line(.removeFromLibrary, off: true),
        ]
        #expect(lines(SongMenu(root: root())) == all)
        #expect(lines(SongMenu(root: nil)) == all, "sin la ventana principal")
    }

    @Test func canciónConUnaElegida() throws {
        source.menu = LibraryMenuState(membership: .canRemove, isFavorite: false, isSuggestedLess: false, playlists: [], canRemoveFromPlaylist: true, pin: .canPin)
        source.known = MusicLinks(
            album: page, artists: [ana], address: URL(string: "https://music.apple.com/es/song/1"), station: .song("1"), libraryAlbum: saved, catalogPage: page,
            libraryArtist: .artist(id: "r.1", library: true), playlists: [LibraryPlaylistChoice(id: "p.1", name: "Verano")]
        )
        let root = root()
        root.page(for: root.navigation.current).click(0)
        #expect(lines(SongMenu(root: root)) == [
            line(.addToPlaylist, submenu: true), "—", line(.share, icon: true, submenu: true), "—",
            line(.play), line(.playNext), line(.playLast), line(.createStation), "—", line(.getInfo, "⌘I"), "—",
            line(.addToFavorites), line(.suggestLess), line(.pinSong), "—",
            // «Ir al álbum» lleva a la misma página que «Mostrar en Apple Music», que está siempre.
            line(.goToItsArtist), line(.showArtistInLibrary, icon: true), line(.showAlbumInLibrary, icon: true), line(.showInAppleMusic, icon: true), line(.showInPlaylist, icon: true, submenu: true), "—",
            line(.removeFromPlaylist), line(.removeFromLibrary),
        ])
        let menu = NSHostingMenu(rootView: SongMenu(root: root))
        menu.update()
        let playlists = try #require(menu.items.first { $0.title == L10n.showInPlaylist.text }?.submenu)
        playlists.delegate?.menuNeedsUpdate?(playlists)
        #expect(playlists.items.map(\.title) == ["Verano"])
        playlists.performActionForItem(at: 0)
        #expect(root.navigation.current.route == .playlist(id: "p.1", library: true))
    }

    /// Lo que es de una sola queda apagado en su sitio.
    @Test func canciónConVariasElegidas() {
        source.menu = LibraryMenuState(membership: .canAdd, isFavorite: false, playlists: [])
        let root = root(), shown = root.page(for: root.navigation.current)
        shown.say = { _ in }
        shown.selectAll(count: songs.count)
        let menu = lines(SongMenu(root: root))
        #expect(menu.contains(line(.addToPlaylist, submenu: true)) && menu.contains(line(.playNext)) && menu.contains(line(.playLast)))
        for title in [L10n.share, .showArtistInLibrary, .showAlbumInLibrary, .showInAppleMusic, .showInPlaylist] { #expect(menu.contains(line(title, icon: true, off: true)), "\(title)") }
        #expect(menu.contains(line(.createStation, off: true)) && menu.contains(line(.getInfo, "⌘I", off: true)))
    }

    /// Cada orden tiene un sitio, y las que están siempre son las de Música.
    @Test func elOrdenDeCanción() {
        let all = SongBar.order.flatMap(\.self), kinds: Set<MenuKind> = [.shuffle, .rename, .newFolderInside, .moveToFolder, .moveInQueue, .removeFromQueue, .deleteFolder]
        #expect(all.count == Set(all).count)
        #expect(Set(MenuKind.allCases).subtracting(all) == kinds, "lo que no es de una canción")
        #expect(Set(SongBar.permanent.map(\.kind)).isSubset(of: all))
        for symbol in all.compactMap(SongBar.symbol) { #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)") }
    }

    // MARK: Visualización

    @Test func visualización() {
        let root = root()
        func wanted(_ queue: L10n, _ lyrics: L10n) -> [String] { [line(.sortBy, submenu: true), "—", line(.findInPage, "⌥⌘F", icon: true), "—", line(queue, "⌥⌘U"), line(lyrics, "⌃⌘U")] }
        #expect(lines(ViewMenu(root: root, mini: nil)) == wanted(.showQueue, .showLyrics))
        root.toggleQueue()
        #expect(lines(ViewMenu(root: root, mini: nil)) == wanted(.hideQueue, .showLyrics))
        root.toggleLyrics()
        #expect(lines(ViewMenu(root: root, mini: nil)).last == line(.hideLyrics, "⌃⌘U"))
    }

    // MARK: Controles

    /// La mezcla va donde Música tiene «Genius aleatorio».
    @Test func controles() throws {
        let root = root()
        #expect(lines(ControlsMenu(player: player, root: root)) == [
            line(.pause, "Espacio"), line(.stop, "⌘."), line(.nextTrack, "⌘→"), line(.previousTrack, "⌘←"), line(.libraryMix, "⌥Espacio"), line(.goToCurrentSong, "⌘L"), "—",
            line(.volumeUp, "⌘↑"), line(.volumeDown, "⌘↓"), line(.volumeMaximum, "⇧⌘↑"), line(.volumeMinimum, "⇧⌘↓"), "—",
            line(.shuffle, icon: true, submenu: true), line(.repeatMode, icon: true, submenu: true), "—", line(.back, "⌘[", off: true), "—",
            line(.seekForward, "⌥⌘→"), line(.seekBackward, "⌥⌘←"),
        ])
        root.open(.libraryAlbums)
        #expect(lines(ControlsMenu(player: player, root: root)).contains(line(.back, "⌘[")))
        // Aleatorio es un submenú: elegir el que ya está no lo cambia.
        for isShuffled in [true, true, false, false] {
            let menu = NSHostingMenu(rootView: PlaybackOrderMenu(player: player, isInBar: true))
            menu.update()
            let choices = try #require(menu.items.first?.submenu)
            choices.delegate?.menuNeedsUpdate?(choices)
            #expect(choices.items.map(\.title) == [L10n.shuffleOn, .repeatChoiceOff].map(\.text))
            choices.performActionForItem(at: isShuffled ? 0 : 1)
            #expect(player.nowPlaying?.isShuffled == isShuffled)
        }
    }

    // MARK: Cuenta

    @Test func cuenta() throws {
        var opened = 0
        UIAutomation.openSettings = { opened += 1 }
        defer { UIAutomation.openSettings = nil }
        let settings = SettingsModel(source: source, libraryEditing: source.editing, session: AccountSession(defaults: .temporary()))
        #expect(lines(AccountMenu(root: root(), settings: settings)) == [line(.accountSettings), line(.signOut, off: true)], "sin sesión")
        source.sidebar = SidebarContents(account: SidebarAccount(name: "Laura Ejemplo"))
        let menu = NSHostingMenu(rootView: AccountMenu(root: root(), settings: settings))
        menu.update()
        #expect(menu.items.map(\.title) == [L10n.accountSettings, .signOut].map(\.text) && menu.items.allSatisfy(\.isEnabled), "ni el nombre ni el correo")
        menu.performActionForItem(at: 0)
        #expect(opened == 1 && !settings.isConfirmingSignOut)
        menu.performActionForItem(at: 1)
        #expect(opened == 2 && settings.isConfirmingSignOut, "pregunta antes")
    }

    // MARK: Ventana y Ayuda

    @Test func ventana() {
        #expect(lines(WindowMenu(root: root())).drop { $0 == "—" } == [
            "(i) Presto ⌘0", line(.miniPlayer, "⌥⌘M", icon: true), "—", line(.switchToMiniPlayer, "⇧⌘M"), line(.nowPlaying, "⇧⌘F"),
        ])
    }

    @Test func ayuda() throws {
        #expect(lines(HelpMenu()) == [line(.prestoHelp, "⌘?", icon: true), "—", line(.keyboardShortcuts)])
        // Los documentos que abre existen, en los dos idiomas.
        let repository = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../..").standardizedFileURL
        for page in HelpPage.allCases {
            for isSpanish in [true, false] { #expect(FileManager.default.fileExists(atPath: repository.appending(path: page.path(isSpanish: isSpanish)).path), "\(page) \(isSpanish)") }
            #expect(page.address.absoluteString.hasPrefix("https://github.com/Fedeparg/presto/blob/main/"))
        }
    }
}
