import AppKit
import Testing
@testable import PrestoUI

@MainActor
private final class Source: PageSource {
    var known = MusicLinks()
    var answer: MusicLinks?
    var canEditLibrary = true
    var state = LibraryMenuState(membership: .canAdd, isFavorite: false, playlists: [])
    private(set) var log: [String] = []

    func cachedState(for route: Route) -> PageState? { nil }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) { log.append("reproducir \(track.id)") }
    func play(_ card: MediaCard) { log.append("reproducir tarjeta \(card.id)") }
    func playNext(_ track: TrackRow, in route: Route) { log.append("a continuación \(track.id)") }
    func playLast(_ track: TrackRow, in route: Route) { log.append("al final \(track.id)") }
    func enqueue(_ card: MediaCard, next: Bool) { log.append("\(next ? "a continuación" : "al final") tarjeta \(card.id)") }
    func links(of target: LibraryTarget) -> MusicLinks { known }
    func createStation(from seed: MusicLinks.StationSeed, of target: LibraryTarget) { log.append("emisora \(seed)") }
    func findLinks(of target: LibraryTarget) async -> MusicLinks? { answer }
    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? { state }
    func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) { log.append("\(command)") }
}

private let ana = ArtistLink(name: "Ana", route: .artist(id: "1", library: false)), eva = ArtistLink(name: "Eva", route: .artist(id: "2", library: false))
private let album = Route.album(id: "70", library: false), playlist = Route.playlist(id: "p.1", library: true)
private let address = URL(string: "https://music.apple.com/es/song/500")!
private let row = TrackRow(id: "500", title: "Faro", artist: "Ana y Eva")
private let share = MenuCommand.share(address, .shareSong)
private let whole = MusicLinks(album: album, artists: [ana], address: address)

@MainActor
@Suite("El menú de una canción, un álbum o una playlist")
struct LibraryMenuCommandTests {
    private let source = Source()

    private func groups(_ target: LibraryTarget, on page: Route, _ links: MusicLinks = whole, _ library: LibraryMenuState? = nil) -> [[MenuCommand]] {
        MenuCommand.groups(for: target, on: page, links: links, library: library)
    }

    @Test func enUnaPlaylistPropiaEstánTodasYEnSuOrden() {
        let state = LibraryMenuState(membership: .canRemove, isFavorite: true, playlists: [], canRemoveFromPlaylist: true)
        #expect(groups(.track(row, route: playlist), on: playlist, whole, state) == [
            [.addToPlaylist([])], [.play, .playNext, .addToQueue], [.favorite(false)], [.getInfo], [.goToAlbum(album), .goToArtist([ana])], [share],
            [.removeFromPlaylist, .removeFromLibrary(isOwnPlaylist: false)],
        ])
    }

    @Test func noOfreceIrADondeYaSeEstá() {
        func go(_ page: Route, _ links: MusicLinks) -> [MenuCommand] {
            groups(.track(row, route: page), on: page, links).joined().filter { [L10n.goToAlbum, .goToItsArtist].contains($0.title) }
        }
        #expect(go(.librarySongs, whole) == [.goToAlbum(album), .goToArtist([ana])])
        #expect(go(album, whole) == [.goToArtist([ana])])
        #expect(go(ana.route, whole) == [.goToAlbum(album)])
        #expect(go(.librarySongs, MusicLinks(album: album, artists: [ana, eva])) == [.goToAlbum(album), .goToArtist([ana, eva])])
        #expect(go(ana.route, MusicLinks(album: album, artists: [ana, eva])) == [.goToAlbum(album), .goToArtist([eva])], "del que firma con ella, sí")
        // Lo que aún no se sabe se ofrece igual, menos donde podría ser esa misma página.
        #expect(go(playlist, MusicLinks(canFindMore: true)) == [.goToAlbum(nil), .goToArtist([])])
        #expect(go(album, MusicLinks(canFindMore: true)) == [.goToArtist([])])
        #expect(go(ana.route, MusicLinks(canFindMore: true)) == [.goToAlbum(nil)])
        #expect(go(playlist, MusicLinks()).isEmpty, "ni en la biblioteca ni en el catálogo")
    }

    /// El «…» de la barra: la canción que suena no ha salido de la página que se ve.
    @Test func laQueSuenaNoOfreceIrADondeYaSeEstá() {
        func commands(_ page: Route, _ links: MusicLinks = whole) -> [MenuCommand] {
            source.known = links
            let root = RootModel(source: source, initialRoute: page, isDebugPanelVisible: false)
            return root.menuCommands(for: SongMenuItems.target(row, in: root)).flatMap(\.self)
        }
        #expect(!commands(album).contains(.goToAlbum(album)) && commands(album).contains(.goToArtist([ana])))
        #expect(commands(ana.route).contains(.goToAlbum(album)) && !commands(ana.route).contains(.goToArtist([ana])))
        #expect(commands(.librarySongs).contains(.goToAlbum(album)))
        // En el álbum de otra, aunque aún no se sepa cuál es el suyo, se ofrece.
        let other = Route.album(id: "71", library: true)
        #expect(commands(other).contains(.goToAlbum(album)) && commands(other, MusicLinks(canFindMore: true)).contains(.goToAlbum(nil)))
        // Y a la biblioteca no se le dice que ha salido de la playlist que se ve.
        let root = RootModel(source: source, initialRoute: playlist, isDebugPanelVisible: false)
        #expect(SongMenuItems.target(row, in: root) == .track(row, route: .home))
    }

    @Test func noDisponibleYSinEdición() {
        let missing = TrackRow(id: "5", title: "Faro", artist: "Ana", isPlayable: false)
        #expect(groups(.track(missing, route: playlist), on: playlist) == [[.getInfo], [.goToAlbum(album), .goToArtist([ana])], [share]])
        source.canEditLibrary = false
        source.known = whole
        let root = RootModel(source: source, initialRoute: playlist, isDebugPanelVisible: false)
        #expect(root.menuCommands(for: .track(row, route: playlist)) == [[.play, .playNext, .addToQueue], [.getInfo], [.goToAlbum(album), .goToArtist([ana])], [share]])
    }

    @Test func lasTarjetas() {
        let state = LibraryMenuState(membership: .canAdd, isFavorite: false, playlists: [])
        let links = MusicLinks(artists: [ana], address: address)
        #expect(groups(.card(MediaCard(id: "70", title: "Disco", route: album)), on: .home, links, state) == [
            [.addToLibrary, .addToPlaylist([])], [.play, .shuffle, .playNext, .addToQueue], [.favorite(true)], [.getInfo], [.goToArtist([ana])], [.share(address, .shareAlbum)],
        ])
        let own = LibraryMenuState(membership: .canRemove, canRename: true, isOwnPlaylist: true)
        #expect(groups(.card(MediaCard(id: "p.1", title: "Mía", route: playlist)), on: .home, MusicLinks(), own) == [
            [.rename], [.play, .shuffle, .playNext, .addToQueue], [.getInfo], [.removeFromLibrary(isOwnPlaylist: true)],
        ])
        // Una canción suelta, como en los mejores resultados, tiene el menú de una canción.
        #expect(groups(.card(MediaCard(id: "500", title: "Faro", playable: .track(row))), on: .search).joined().contains(.goToAlbum(album)))
    }

    /// Los vídeos van en su ventana: la cola aún no los mezcla con las canciones.
    @Test func unVideoSeVePeroNoSePoneEnLaCola() {
        var video = row
        video.isVideo = true
        let card = MediaCard(id: "v", title: "Faro", playable: .video(VideoItem(id: "v", title: "Faro", artist: "Ana")))
        for target in [LibraryTarget.track(video, route: playlist), .card(card)] {
            let commands = groups(target, on: playlist).joined()
            #expect(commands.contains(.play) && !commands.contains(.playNext) && !commands.contains(.addToQueue))
        }
    }

    @Test func cadaOrdenLlamaALoSuyo() {
        let root = RootModel(source: source, initialRoute: playlist, isDebugPanelVisible: false)
        let song = LibraryTarget.track(row, route: playlist), disc = LibraryTarget.card(MediaCard(id: "70", title: "Disco", route: album))
        let single = LibraryTarget.card(MediaCard(id: "s", title: "Faro", playable: .track(row)))
        for target in [song, disc, single] {
            for command in [MenuCommand.play, .playNext, .addToQueue] { root.perform(command, on: target) }
        }
        #expect(source.log == [
            "reproducir 500", "a continuación 500", "al final 500", "reproducir tarjeta 70", "a continuación tarjeta 70", "al final tarjeta 70",
            "reproducir tarjeta s", "a continuación 500", "al final 500",
        ])
        root.perform(.removeFromLibrary(isOwnPlaylist: false), on: song)
        #expect(root.editing.prompt == .remove(song, name: "Faro", isOwnPlaylist: false), "borrar siempre pregunta")
        #expect(source.log.count == 9)
        root.perform(.favorite(true), on: song)
        #expect(source.log.last == "\(LibraryCommand.setFavorite(true))")
    }

    @Test func irAAbreLaPágina() async throws {
        let root = RootModel(source: source, initialRoute: playlist, isDebugPanelVisible: false), song = LibraryTarget.track(row, route: playlist)
        // Las pruebas de VoiceOver, que van a la vez, escuchan en un sitio común.
        root.editing.say = { _ in }
        root.perform(.goToAlbum(album), on: song)
        #expect(root.navigation.current.route == album)
        root.perform(.goToArtist([eva]), on: song)
        #expect(root.navigation.current.route == eva.route)
        // Preguntándole a Apple.
        source.answer = whole
        root.perform(.goToAlbum(nil), on: song)
        #expect(root.navigation.current.route == eva.route)
        for _ in 0..<200 where root.navigation.current.route != album { try await Task.sleep(for: .milliseconds(5)) }
        #expect(root.navigation.current.route == album)
        // Si Apple tampoco lo sabe, se dice y no se va a ningún sitio.
        source.answer = MusicLinks()
        root.perform(.goToArtist([]), on: song)
        for _ in 0..<200 where root.editing.notice == nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(root.editing.notice?.message == L10n.songArtistNotFound.text && root.navigation.current.route == album)
        source.answer = whole
        // Si contesta cuando ya se está en otra página, no se mueve de ella.
        root.perform(.goToArtist([]), on: song)
        root.open(.home)
        try await Task.sleep(for: .milliseconds(100))
        #expect(root.navigation.current.route == .home)
    }

    /// El menú enseña lo que hay, y ofrece lo contrario.
    @Test func sugerirMenosYDeshacerlo() {
        func edit(_ isLess: Bool?) -> [MenuCommand] {
            groups(.track(row, route: .home), on: .home, whole, LibraryMenuState(isFavorite: false, isSuggestedLess: isLess)).joined().filter { [.favorite, .suggestLess].contains($0.kind) }
        }
        #expect(edit(false) == [.favorite(true), .suggestLess(true)] && edit(true) == [.favorite(true), .suggestLess(false)])
        #expect(edit(nil) == [.favorite(true)], "donde no está comprobado no se ofrece")
        let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false)
        root.perform(.suggestLess(true), on: .track(row, route: .home))
        #expect(source.log == ["\(LibraryCommand.suggestLess(true))"])
    }

    @Test func crearEmisora() {
        let links = MusicLinks(station: .song("500")), artist = LibraryTarget.card(MediaCard(id: "1", title: "Ana", route: ana.route))
        #expect(groups(.track(row, route: .home), on: .home, links) == [[.play, .playNext, .addToQueue, .createStation(.song("500"))], [.getInfo]])
        #expect(groups(artist, on: ana.route, MusicLinks(station: .artist("1")), LibraryMenuState(isFavorite: false)) == [[.createStation(.artist("1"))], [.favorite(true)]])
        #expect(groups(.track(TrackRow(id: "5", title: "Faro", artist: "Ana", isPlayable: false), route: .home), on: .home, links) == [[.getInfo]], "retirada")
        let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false)
        root.perform(.createStation(.artist("1")), on: artist)
        #expect(source.log == ["emisora artist(\"1\")"])
    }

    @Test func losSímbolosExisten() {
        let all: [MenuCommand] = [
            .play, .shuffle, .playNext, .addToQueue, .addToLibrary, .addToPlaylist([]), .favorite(true), .favorite(false), .suggestLess(true), .suggestLess(false), .createStation(.song("1")), .rename, .goToAlbum(nil), .goToArtist([]),
            .showInLibrary(album), .showInCatalog(album), .showArtistInLibrary(album), .showInPlaylist([]), .getInfo, share, .removeFromPlaylist, .removeFromLibrary(isOwnPlaylist: false),
        ]
        for symbol in all.compactMap(\.kind.symbol) + ["link", "music.note.list", "ellipsis"] {
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)")
        }
        #expect(Set(all.map(\.title.text)).count == all.count, "ningún nombre repetido")
    }

    @Test func laFirmaDeUnaFilaSeParteComoLaDeUnÁlbum() {
        let parts = DetailHeader.SubtitlePart.split("Ana y Eva", artists: [ana, eva])
        #expect(parts.map(\.text) == ["Ana", " y ", "Eva"] && parts.map(\.artist) == [ana, nil, eva])
    }
}
