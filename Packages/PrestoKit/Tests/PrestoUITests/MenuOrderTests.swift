import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

private let address = URL(string: "https://music.apple.com/es/x/1")!
private let ana = ArtistLink(name: "Ana", route: .artist(id: "1", library: false))
private let catalogAlbum = Route.album(id: "70", library: false), libraryAlbum = Route.album(id: "l.70", library: true)
private let mix = Route.playlist(id: "pl.x", library: false), own = Route.playlist(id: "p.1", library: true)

/// La lista exacta de cada menú: cada fila es un grupo, y entre dos grupos hay un separador.
@MainActor
@Suite("El orden de los menús, el de Música", .alone)
struct MenuOrderTests {
    private func menu(_ target: LibraryTarget, on page: Route = .home, _ links: MusicLinks, _ library: LibraryMenuState?, folder: FolderMove? = nil, isPinRow: Bool = false) -> [[L10n]] {
        MenuCommand.groups(for: target, on: page, links: links, library: library, folder: folder, isPinRow: isPinRow).map { $0.map(\.title) }
    }

    private func card(_ route: Route) -> LibraryTarget { .card(MediaCard(id: "x", title: "Algo", route: route)) }

    @Test func cadaClaseTieneUnSitioYSoloUno() {
        let all = MenuKind.order.flatMap(\.self)
        #expect(all.count == Set(all).count && Set(all) == Set(MenuKind.allCases))
    }

    @Test func ordenaLoQueLeDenSinGruposVacíos() {
        let given: [MenuKind] = [.deleteFolder, .share, .play, .pin]
        #expect(MenuKind.arranged(given) { $0 } == [[.pin], [.play], [.share], [.deleteFolder]])
        #expect(MenuKind.arranged([MenuKind]()) { $0 }.isEmpty)
        #expect(MenuCommand.arranged([.moveTrack(.up), .moveTrack(.down)]) == [[.moveTrack(.up), .moveTrack(.down)]], "las de la misma clase, como venían")
    }

    /// Como la captura de Música, menos descargar y la tienda; y con lo de Presto.
    @Test func unÁlbumDeLaBiblioteca() {
        let links = MusicLinks(artists: [ana], address: address, libraryAlbum: libraryAlbum, catalogPage: catalogAlbum)
        let state = LibraryMenuState(membership: .canRemove, isFavorite: false, isSuggestedLess: false, playlists: [], pin: .canPin)
        #expect(menu(card(catalogAlbum), links, state) == [
            [.pinAlbum], [.addToPlaylist], [.play, .shuffle, .playNext, .playLast], [.addToFavorites, .suggestLess],
            [.getInfo], [.goToItsArtist, .showAlbumInLibrary, .showInAppleMusic], [.shareAlbum], [.removeFromLibrary],
        ])
        // En una de sus dos páginas, solo se ofrece ir a la otra.
        #expect(menu(card(libraryAlbum), on: libraryAlbum, links, nil)[2] == [.goToItsArtist, .showInAppleMusic])
        #expect(menu(card(catalogAlbum), on: catalogAlbum, links, nil)[2] == [.goToItsArtist, .showAlbumInLibrary])
    }

    @Test func unÁlbumQueNoEstá() {
        #expect(menu(card(catalogAlbum), MusicLinks(artists: [ana], address: address), LibraryMenuState(membership: .canAdd, isFavorite: false, playlists: [])) == [
            [.addToLibrary, .addToPlaylist], [.play, .shuffle, .playNext, .playLast], [.addToFavorites], [.getInfo], [.goToItsArtist], [.shareAlbum],
        ])
    }

    /// Como la captura de Música. Ya puesto, lo contrario.
    @Test func unaPlaylistDeApple() {
        #expect(menu(card(mix), MusicLinks(address: address), LibraryMenuState(membership: .canAdd, isFavorite: false, isSuggestedLess: true, playlists: [])) == [
            [.addToLibrary, .addToPlaylist], [.play, .shuffle, .playNext, .playLast], [.addToFavorites, .undoSuggestLess], [.getInfo], [.sharePlaylist],
        ])
    }

    @Test func unaPlaylistPropia() {
        let state = LibraryMenuState(membership: .canRemove, isFavorite: true, playlists: [], canRename: true, isOwnPlaylist: true, pin: .pinned(moves: [.up, .down]))
        #expect(menu(card(own), MusicLinks(address: address), state, folder: FolderMove(id: "p.1", current: nil, folders: []), isPinRow: true) == [
            [.unpinPlaylist, .moveUp, .moveDown], [.addToPlaylist, .renamePlaylist, .moveToFolder], [.play, .shuffle, .playNext, .playLast], [.removeFromFavorites],
            [.getInfo], [.sharePlaylist], [.deletePlaylist],
        ])
    }

    /// Exactamente la captura de Música.
    @Test func unaEmisora() {
        for route in [Route.station(id: "ra.1"), nil] {
            let station = LibraryTarget.card(MediaCard(id: "ra.1", title: "Emisora", route: route, playable: .station(id: "ra.1", isLive: false)))
            #expect(menu(station, MusicLinks(address: address), nil) == [[.play], [.shareStation]])
        }
    }

    /// Deducido: no hay captura.
    @Test func unaCanción() {
        let row = LibraryTarget.track(TrackRow(id: "5", title: "Faro", artist: "Ana"), route: own)
        let lists = [LibraryPlaylistChoice(id: "p.1", name: "Esta"), LibraryPlaylistChoice(id: "p.2", name: "Otra")]
        let links = MusicLinks(album: catalogAlbum, artists: [ana], address: address, station: .song("5"), libraryAlbum: libraryAlbum, catalogPage: catalogAlbum, libraryArtist: .artist(id: "r.1", library: true), playlists: lists)
        let state = LibraryMenuState(membership: .canRemove, isFavorite: false, isSuggestedLess: false, playlists: [], canRemoveFromPlaylist: true, pin: .canPin, moves: [.up, .down])
        #expect(menu(row, on: own, links, state) == [
            [.pinSong], [.addToPlaylist, .moveUp, .moveDown], [.play, .playNext, .playLast, .createStation], [.addToFavorites, .suggestLess],
            [.getInfo], [.goToAlbum, .goToItsArtist, .showArtistInLibrary, .showAlbumInLibrary, .showInPlaylist], [.shareSong], [.removeFromPlaylist, .removeFromLibrary],
        ], "«Ir al álbum» ya lleva al del catálogo")
        #expect(MenuCommand.groups(for: row, on: own, links: links, library: nil).joined().contains(.showInPlaylist([lists[1]])), "en la que se está, no se ofrece")
        var saved = links
        (saved.album, saved.libraryArtist, saved.playlists) = (libraryAlbum, ana.route, [lists[0]])
        #expect(menu(row, on: own, saved, nil)[2] == [.goToAlbum, .goToItsArtist, .showInAppleMusic], "y aquí, al de la biblioteca")
    }

    /// Deducido: no hay captura.
    @Test func unArtista() {
        let links = MusicLinks(address: address, station: .artist("1"), catalogPage: ana.route)
        #expect(menu(card(.artist(id: "r.1", library: true)), links, LibraryMenuState(isFavorite: false, pin: .canPin)) == [
            [.pinArtist], [.createStation], [.addToFavorites], [.goToItsArtist, .showInAppleMusic], [.shareArtist],
        ])
    }

    /// Deducido: no hay captura.
    @Test func unVideoclip() {
        let video = LibraryTarget.card(MediaCard(id: "v", title: "Faro", playable: .video(VideoItem(id: "v", title: "Faro", artist: "Ana"))))
        #expect(menu(video, MusicLinks(artists: [ana], address: address), LibraryMenuState(membership: .canRemove, playlists: [])) == [
            [.addToPlaylist], [.play], [.getInfo], [.goToItsArtist], [.shareVideo], [.removeFromLibrary],
        ])
    }

    /// Deducido: no hay captura.
    @Test func variasElegidas() {
        var state = SelectionMenuState()
        (state.canPlay, state.canQueue, state.canAdd, state.canRemove, state.canFavorite, state.canUnfavorite, state.canSuggestLess, state.canRemoveFromPlaylist) = (true, true, true, true, true, true, true, true)
        (state.playlists, state.moves) = ([], [.up, .down])
        let menu = [[L10n.addToLibrary, .addToPlaylist, .moveUp, .moveDown], [.play, .playNext, .playLast], [.addToFavorites, .removeFromFavorites, .suggestLess], [.removeFromPlaylist, .removeFromLibrary]]
        #expect(MenuCommand.groups(forSeveral: state).map { $0.map(\.title) } == menu)
        #expect(MenuCommand.groups(forSeveral: SelectionMenuState()).isEmpty)
    }

    /// Lo que se ve de verdad en el menú del sistema: los separadores y en qué órdenes hay icono.
    @Test func elMenúMontado() {
        let source = RecordingSource()
        source.menu = LibraryMenuState(membership: .canRemove, isFavorite: false, playlists: [], pin: .canPin)
        source.known = MusicLinks(artists: [ana], address: address, libraryAlbum: libraryAlbum, catalogPage: catalogAlbum)
        let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        let menu = NSHostingMenu(rootView: LibraryMenuItems(target: card(catalogAlbum), root: root))
        menu.update()
        let lines = menu.items.map { $0.isSeparatorItem ? "—" : ($0.image == nil ? "" : "(i) ") + $0.title }
        let wanted: [(L10n?, Bool)] = [
            (.pinAlbum, false), (nil, false), (.addToPlaylist, false), (nil, false), (.play, true), (.shuffle, true), (.playNext, true), (.playLast, true), (nil, false),
            (.addToFavorites, false), (nil, false), (.getInfo, false), (nil, false), (.goToItsArtist, false), (.showAlbumInLibrary, false), (.showInAppleMusic, false), (nil, false),
            (.shareAlbum, true), (nil, false), (.removeFromLibrary, false),
        ]
        #expect(lines == wanted.map { title, hasIcon in title.map { (hasIcon ? "(i) " : "") + $0.text } ?? "—" })
        #expect(menu.items.filter { $0.submenu != nil }.map(\.title) == [L10n.addToPlaylist.text, L10n.shareAlbum.text])
    }

    @Test func lasNuevasHacenLoSuyo() {
        let source = RecordingSource(), root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary()), album = card(catalogAlbum)
        root.perform(.shuffle, on: album)
        #expect(source.shuffled.map(\.route) == [catalogAlbum] && source.played.isEmpty)
        root.perform(.showInLibrary(libraryAlbum), on: album)
        #expect(root.navigation.current.route == libraryAlbum)
        root.perform(.showArtistInLibrary(ana.route), on: album)
        #expect(root.navigation.current.route == ana.route)
        root.perform(.showInCatalog(catalogAlbum), on: album)
        #expect(root.navigation.current.route == catalogAlbum)
        root.perform(.getInfo, on: album)
        #expect(root.info.isPresented)
    }

    /// Las que VoiceOver tiene apagado van escritas a mano en su vista: que no se separen de `MenuKind.order`.
    @Test func lasAccionesDeSiempreVanEnElMismoOrden() async {
        let source = RecordingSource(), track = TrackRow(id: "5", title: "Faro", artist: "Ana", artists: [ana])
        source.menu = LibraryMenuState(membership: .canAdd, isFavorite: false)
        let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary()), text = Text(verbatim: "Faro")
        let row = Mounted(text.modifier(TrackAccessibility(track: track, route: .home)).environment(root), size: CGSize(width: 300, height: 300), isAccessible: true)
        let found = Mounted(text.modifier(MenuAccessibility(target: card(catalogAlbum), root: root)).environment(root), size: CGSize(width: 300, height: 300), isAccessible: true)
        defer { for mounted in [row, found] { mounted.close() } }
        for mounted in [row, found] {
            await mounted.settle()
            let wanted = [L10n.playNext, .playLast, .addToFavorites].map(\.text)
            #expect(mounted.elements.flatMap { $0.actions.map(\.name) }.filter(wanted.contains) == wanted)
        }
    }

    /// Con separadores entre medias, SwiftUI no ofrecía ninguna.
    @Test func laCola() async throws {
        let player = PlayerBarModel(), entries = (1...3).map { QueueEntry(id: "\($0)", title: "Canción \($0)", artist: "Ana") }
        player.actions = PlayerBarActions(playEntry: { _ in }, removeEntry: { _ in }, moveEntry: { _, _ in }, clearUpcoming: {})
        player.queue = QueueDisplay(upcoming: entries)
        #expect(QueueEntryMenu.groups("2", in: player) == [[.move(-1), .move(1)], [.play], [.remove]])
        #expect(QueueEntryMenu.groups("1", in: player) == [[.move(1)], [.play], [.remove]])
        let row = Mounted(QueueRow(entry: entries[1], isPast: false, player: player), size: CGSize(width: 300, height: 60), isAccessible: true)
        defer { row.close() }
        await row.settle()
        let wanted = [L10n.moveUp, .moveDown, .play, .removeFromQueue].map(\.text)
        #expect(row.elements.flatMap { $0.actions.map(\.name) }.filter(wanted.contains) == wanted)
    }

    /// Soltar una playlist sobre otra sigue sin meterle sus canciones, aunque el menú ya lo ofrezca.
    @Test func arrastrarUnaPlaylistSobreOtraNoLaMete() {
        let source = RecordingSource()
        source.menu = LibraryMenuState(playlists: [LibraryPlaylistChoice(id: "p.2", name: "Otra")])
        source.sidebar = SidebarContents(playlists: [SidebarPlaylist(id: "p.2", name: "Otra", route: .playlist(id: "p.2", library: true), canEdit: true)], pins: [])
        let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary())
        #expect(root.dropAction(.card(MediaCard(id: "70", title: "Disco", route: catalogAlbum)), on: .playlist(id: "p.2")) == .addToPlaylist(id: "p.2"))
        #expect(root.dropAction(.card(MediaCard(id: "p.1", title: "Mía", route: own)), on: .playlist(id: "p.2")) == nil)
    }
}
