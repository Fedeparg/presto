import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Apunta lo que se le pide, de una en una o de varias en varias.
@MainActor
private final class Source: PageSource, SearchSource {
    var canEditLibrary = true
    let marks = FavoriteMarks()
    let songs: [TrackRow]
    /// Lo que admite cada canción. Por defecto, está en la biblioteca.
    var state: (TrackRow) -> LibraryMenuState? = { _ in LibraryMenuState(membership: .canRemove, isFavorite: false, playlists: [LibraryPlaylistChoice(id: "p.1", name: "Una")]) }
    private(set) var asked: [String] = []
    /// Lo que sabe de varias a la vez. `nil`: lo que admita cada una.
    var known: LibrarySelection?
    /// Canciones por cuyos enlaces se ha preguntado: solo lo hace la fila que los lleva.
    var linked: [String] = []
    private(set) var log: [String] = []

    init(_ songs: [TrackRow]) { self.songs = songs }

    var favorites: FavoriteMarks? { marks }
    func cachedState(for route: Route) -> PageState? { PageState(content: .tracks(title: "Canciones", songs)) }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) { log.append("una \(track.id)") }
    func playNext(_ track: TrackRow, in route: Route) { log.append("una a continuación \(track.id)") }
    func play(_ tracks: [TrackRow], in route: Route) { log.append("varias \(ids(tracks))") }
    func enqueue(_ tracks: [TrackRow], in route: Route, next: Bool) { log.append("\(next ? "a continuación" : "al final") \(ids(tracks))") }
    func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) { log.append("una \(command)") }
    func editLibrary(_ command: LibraryCommand, on tracks: [TrackRow], in route: Route) { log.append("\(command) \(ids(tracks))") }
    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? {
        guard let track = target.track else { return nil }
        asked.append(track.id)
        return state(track)
    }

    func links(of target: LibraryTarget) -> MusicLinks {
        guard let track = target.track else { return MusicLinks() }
        linked.append(track.id)
        return MusicLinks(album: track.albumRoute, artists: track.artists)
    }

    func librarySelection(of tracks: [TrackRow], in route: Route) -> LibrarySelection {
        if let known { return known }
        let states = tracks.filter { !$0.isVideo }.map { ($0, state($0)) }
        return LibrarySelection(
            removable: states.filter { $0.1?.membership == .canRemove }.map(\.0), canAdd: states.contains { $0.1?.membership == .canAdd },
            hasFavorite: states.contains { $0.1?.isFavorite == true }, canFavorite: states.contains { $0.1?.isFavorite == false }
        )
    }

    func searchLibrary(_ text: String, limitPerKind: Int) -> LibrarySearchContent {
        LibrarySearchContent(songs: ["7", "8", "9"].map { TrackRow(id: $0, title: $0, artist: "Ana") }, songsRoute: .shelf(id: "library-search", title: text))
    }
    func suggestions(for text: String) async throws -> [SearchSuggestion] { [] }
    func results(for text: String) -> Route? { nil }

    private func ids(_ tracks: [TrackRow]) -> String { tracks.map(\.id).joined(separator: ",") }
}

private func song(_ id: Int, isPlayable: Bool = true, isVideo: Bool = false) -> TrackRow {
    TrackRow(id: "\(id)", title: "Canción \(id)", artist: "Ana", isPlayable: isPlayable, isVideo: isVideo)
}
private let playlist = Route.playlist(id: "p.1", library: true), catalogAlbum = Route.album(id: "70", library: false)

@MainActor
@Suite("Órdenes para varias canciones elegidas")
struct SelectionMenuTests {
    private let source = Source((1...6).map { song($0) })

    private func root(_ route: Route = .librarySongs, source other: Source? = nil) -> (root: RootModel, page: PageModel) {
        let root = RootModel(source: other ?? source, initialRoute: route, search: source, isDebugPanelVisible: false, defaults: .temporary())
        let page = root.page(for: root.navigation.current)
        // Las pruebas de VoiceOver, que van a la vez, escuchan en un sitio común.
        page.say = { _ in }
        return (root, page)
    }

    // MARK: Sobre qué actúan

    @Test func elMenúDeUnaFilaElegidaEsParaTodasYElDeOtraSoloParaElla() {
        let (root, page) = root()
        page.click(1)
        #expect(root.selectedTracks(around: 1, in: page) == nil, "con una sola, el menú de siempre")
        page.click(4, .toggle)
        page.click(0, .toggle)
        #expect(root.selectedTracks(around: 1, in: page)?.map(\.id) == ["1", "2", "5"], "en el orden de la lista, no en el que se eligieron")
        #expect(root.selectedTracks(around: 2, in: page) == nil)
        #expect(page.selection.rows == [0, 1, 4], "abrir el menú de otra no cambia lo elegido")
    }

    @Test func laBarraDeMenúsActúaSobreTodas() {
        let (root, page) = root()
        #expect(root.selectedTracks == nil && root.selectedTarget == nil)
        page.click(2)
        #expect(root.selectedTracks?.tracks.map(\.id) == ["3"] && root.selectedTarget?.track?.id == "3")
        page.click(3, .extend)
        #expect(root.selectedTracks?.tracks.map(\.id) == ["3", "4"] && root.selectedTracks?.route == .librarySongs)
        #expect(root.selectedTarget == nil, "no es una sola")
        page.selectAll(count: 6)
        #expect(root.selectedTracks?.tracks.count == 6)
    }

    @Test func enElBuscadorSonLasDeLosResultados() throws {
        let (root, _) = root(.search)
        root.search.setScope(.library)
        root.search.setText("ana")
        #expect(!root.search.selectAllSongs(), "mientras se escribe, ⌘A es del campo")
        root.search.submit()
        let page = try #require(root.search.resultsPage)
        page.say = { _ in }
        root.search.move(1)
        root.search.moveInResults(1, extending: true)
        #expect(root.selectedTracks?.tracks.map(\.id) == ["7", "8"] && root.selectedTracks?.route == page.route)
        #expect(root.selectedTracks(around: 0, in: page)?.map(\.id) == ["7", "8"])
        #expect(root.search.selectAllSongs() && root.selectedTracks?.tracks.count == 3)
        root.search.submit()
        #expect(source.log == ["una 7"], "Intro: la primera, dentro de su lista")
        #expect(root.search.escape() && root.selectedTracks == nil && root.search.text == "ana")
    }

    // MARK: Qué se ofrece

    private func groups(_ tracks: [TrackRow], in route: Route = .librarySongs) -> [[MenuCommand]] {
        MenuCommand.groups(forSeveral: SelectionMenuState(tracks: tracks, route: route, source: source))
    }
    private let choices = [LibraryPlaylistChoice(id: "p.1", name: "Una")]

    @Test func lasDeSiempreMenosLasDeUnaSola() {
        source.state = { _ in LibraryMenuState(membership: .canRemove, isFavorite: false, playlists: [LibraryPlaylistChoice(id: "p.1", name: "Una")], canRemoveFromPlaylist: true) }
        #expect(groups(source.songs, in: playlist) == [
            [.addToPlaylist(choices)], [.play, .playNext, .addToQueue], [.favorite(true)], [.removeFromPlaylist, .removeFromLibrary(isOwnPlaylist: false)],
        ])
        // En la biblioteca no hay nada que añadir ni de dónde quitar.
        source.state = { _ in LibraryMenuState(membership: .canRemove, isFavorite: false, playlists: [LibraryPlaylistChoice(id: "p.1", name: "Una")]) }
        #expect(groups(source.songs) == [[.addToPlaylist(choices)], [.play, .playNext, .addToQueue], [.favorite(true)], [.removeFromLibrary(isOwnPlaylist: false)]])
    }

    /// Unas están en la biblioteca y otras no; unas son favoritas y otras no: se ofrece lo que valga para alguna.
    @Test func siNoTodasEstánIgualSeOfrecenLasDos() {
        source.state = { LibraryMenuState(membership: $0.id == "3" ? .canAdd : .canRemove, isFavorite: false, playlists: []) }
        source.marks.set(track: "2", true)
        #expect(groups(source.songs, in: catalogAlbum) == [
            [.addToLibrary, .addToPlaylist([])], [.play, .playNext, .addToQueue], [.favorite(true), .favorite(false)], [.removeFromLibrary(isOwnPlaylist: false)],
        ])
        #expect(groups([source.songs[0], source.songs[3]], in: catalogAlbum).joined().contains(.addToLibrary) == false)
        #expect(groups([source.songs[1]], in: catalogAlbum).joined().contains(.favorite(true)) == false, "la única ya lo es")
    }

    @Test func sinEdiciónSoloQuedaReproducirYNoSePreguntaNada() {
        source.canEditLibrary = false
        #expect(groups(source.songs) == [[.play, .playNext, .addToQueue]])
        #expect(source.asked.isEmpty)
    }

    @Test func losVídeosNiALaColaNiFavoritos() {
        source.state = { _ in LibraryMenuState(playlists: []) }
        #expect(groups([song(1, isVideo: true), song(2, isVideo: true)], in: playlist) == [[.addToPlaylist([])], [.play]])
        // A la biblioteca, sí: con lo que ella sepa de cada uno.
        source.known = LibrarySelection(removable: [song(1, isVideo: true)], canAdd: true)
        #expect(groups([song(1, isVideo: true), song(2, isVideo: true)], in: playlist) == [[.addToLibrary, .addToPlaylist([])], [.play], [.removeFromLibrary(isOwnPlaylist: false)]])
        #expect(groups([song(1, isPlayable: false), song(2, isPlayable: false)]).joined().contains(.play) == false)
    }

    /// Preguntar por cada una costaría medio segundo por cada mil.
    @Test func conMilesNoSePreguntaPorCadaUna() {
        let many = (1...3000).map { song($0) }
        _ = groups(many)
        #expect(source.asked == ["1"], "todas están en la biblioteca: basta una para saber las playlists")
        _ = groups(many, in: catalogAlbum)
        #expect(source.asked.count == 2, "lo demás se pregunta de una vez")
    }

    /// Antes, con más de diez de fuera de la biblioteca se ofrecía quitarlas aunque no hubiera ninguna.
    @Test func quitarSoloSeOfreceSiHayAlgunaQueQuitar() {
        let many = (1...12).map { song($0) }
        source.state = { _ in LibraryMenuState(membership: .canAdd, isFavorite: false, playlists: []) }
        #expect(groups(many, in: catalogAlbum) == [[.addToLibrary, .addToPlaylist([])], [.play, .playNext, .addToQueue], [.favorite(true)]])
        source.state = { LibraryMenuState(membership: $0.id == "12" ? .canRemove : .canAdd, isFavorite: false, playlists: []) }
        #expect(groups(many, in: catalogAlbum).last == [.removeFromLibrary(isOwnPlaylist: false)])
    }

    /// La página de un álbum que se acaba de quitar sigue siendo la de la biblioteca, pero sus canciones ya no están.
    @Test func enUnÁlbumReciénQuitadoSeOfreceAñadir() {
        source.state = { _ in LibraryMenuState(membership: .canAdd, isFavorite: false, playlists: []) }
        #expect(groups(source.songs, in: .album(id: "l.1", library: true)) == [[.addToLibrary, .addToPlaylist([])], [.play, .playNext, .addToQueue], [.favorite(true)]])
    }

    /// Solo tienen marca las que se han visto: de las de más abajo lo sabe la biblioteca.
    @Test func seSabeQueHayFavoritasAunqueNoSeHayanVisto() {
        source.known = LibrarySelection(hasFavorite: true, canFavorite: true)
        #expect(groups(source.songs)[2] == [.favorite(true), .favorite(false)])
        source.known = LibrarySelection(hasFavorite: true, canFavorite: false)
        #expect(groups(source.songs)[2] == [.favorite(false)], "todas lo son ya")
        source.known = LibrarySelection(hasFavorite: false, canFavorite: true, hasSuggestedLess: true, canSuggestLess: true)
        #expect(groups(source.songs)[2] == [.favorite(true), .suggestLess(true), .suggestLess(false)])
        root().root.perform(.suggestLess(true), on: [song(1), song(2)], in: playlist)
        #expect(source.log == ["suggestLess(true) 1,2"])
    }

    // MARK: Qué hace cada una

    @Test func cadaOrdenVaConTodasALaVezYEnSuOrden() {
        let (root, _) = root(playlist), chosen = [song(1), song(4), song(5)]
        for command in [MenuCommand.play, .playNext, .addToQueue, .addToLibrary, .favorite(true), .favorite(false), .removeFromPlaylist] { root.perform(command, on: chosen, in: playlist) }
        #expect(source.log == [
            "varias 1,4,5", "a continuación 1,4,5", "al final 1,4,5", "addToLibrary 1,4,5", "setFavorite(true) 1,4,5", "setFavorite(false) 1,4,5", "removeFromPlaylist 1,4,5",
        ])
    }

    @Test func losQueNoPuedenIrALaColaNoVan() {
        let (root, _) = root()
        root.perform(.play, on: [song(1, isPlayable: false), song(2, isVideo: true), song(3)], in: .librarySongs)
        root.perform(.play, on: [song(4, isPlayable: false), song(5, isVideo: true)], in: .librarySongs)
        root.perform(.playNext, on: [song(5, isVideo: true)], in: .librarySongs)
        #expect(source.log == ["varias 3", "una 5"], "si solo hay vídeos, se abre el primero")
    }

    @Test func quitarVariasDeLaBibliotecaPregunta() throws {
        let (root, _) = root(), chosen = [song(1), song(2)]
        root.perform(.removeFromLibrary(isOwnPlaylist: false), on: chosen, in: .librarySongs)
        #expect(source.log.isEmpty)
        let prompt = try #require(root.editing.prompt)
        #expect(prompt == .removeTracks(chosen, route: .librarySongs))
        root.editing.confirm(prompt, in: root)
        #expect(source.log == ["removeFromLibrary 1,2"])
        root.editing.confirm(prompt, in: root)
        #expect(source.log.count == 1, "el botón de un diálogo que se está yendo ya no hace nada")
    }

    /// La pregunta dice cuántas se van a quitar, que no son siempre las elegidas.
    @Test func laPreguntaCuentaSoloLasQueEstánEnLaBiblioteca() {
        let (root, _) = root(catalogAlbum), chosen = (1...12).map { song($0) } + [song(13, isVideo: true)]
        source.state = { LibraryMenuState(membership: $0.id == "5" ? .canRemove : .canAdd) }
        root.perform(.removeFromLibrary(isOwnPlaylist: false), on: chosen, in: catalogAlbum)
        #expect(root.editing.prompt == .removeTracks([song(5)], route: catalogAlbum))
        #expect(LibraryDialogs.title(root.editing.prompt) == L10n.confirmRemove.text("Canción 5"), "de una sola, su nombre")
        #expect(LibraryDialogs.title(.removeTracks([song(5), song(6)], route: catalogAlbum)) == L10n.confirmRemoveSeveral.text("2"))
        root.editing.reset()
        source.state = { _ in LibraryMenuState(membership: .canAdd) }
        root.perform(.removeFromLibrary(isOwnPlaylist: false), on: chosen, in: catalogAlbum)
        #expect(root.editing.prompt == nil, "no hay ninguna: no hay nada que preguntar")
    }

    @Test func unaPlaylistNuevaConTodas() throws {
        let (root, _) = root(), prompt = LibraryPrompt.newPlaylistWith([song(1), song(2)], route: .librarySongs)
        root.editing.ask(prompt)
        root.editing.draft = "  Domingo "
        root.editing.confirm(prompt, in: root)
        #expect(source.log == ["\(LibraryCommand.createPlaylist(name: "Domingo")) 1,2"])
        root.editing.ask(prompt)
        root.editing.confirm(prompt, in: root)
        #expect(source.log.count == 1, "sin nombre no se crea")
    }

    // MARK: Escape

    @Test func escapeDeseleccionaCuandoNoQuedaNadaQueCerrar() {
        let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Ana", isPlaying: false, position: 0, duration: 200))
        let root = RootModel(source: source, initialRoute: .librarySongs, player: player, isDebugPanelVisible: false, defaults: .temporary())
        let page = root.page(for: root.navigation.current)
        page.say = { _ in }
        page.click(1)
        page.click(3, .extend)
        root.toggleQueue()
        #expect(root.escapeTarget == .queue)
        root.escape()
        #expect(page.selection.count == 3 && root.escapeTarget == .selection && root.takesEscape)
        root.escape()
        #expect(page.selection.isEmpty && root.escapeTarget == .nothing)
    }
}

/// En la lista de verdad, montada en una ventana que no se enseña. De una en una: miden y cuentan repintados.
@MainActor
@Suite("Selección en una lista montada", .alone)
struct SelectionMountedTests {
    /// Las filas de las listas. Las de Canciones, que son otras, en `SongsPageTests`.
    private static let list = Route.shelf(id: "library-search", title: "a")

    private func mount(_ source: Source, route: Route = Self.list, isAccessible: Bool = false) async -> (mounted: Mounted, page: PageModel) {
        let root = RootModel(source: source, initialRoute: route, isDebugPanelVisible: false, defaults: .temporary())
        let page = root.page(for: root.navigation.current)
        page.say = { _ in }
        let mounted = Mounted(PageView(page: page).environment(root), size: CGSize(width: 1000, height: 800), isAccessible: isAccessible)
        await mounted.settle(10)
        return (mounted, page)
    }

    /// Lo que se rehace al elegir con `act`, tras un clic en la fila 1.
    ///
    /// El contador es común a todas las pruebas que van a la vez. Aquí no se pone a cero, que estropearía las
    /// de los demás: se resta lo que había. Y como otra puede sumar en medio, se repite hasta que sale `isRight`:
    /// si de verdad se rehiciera de más, saldría mal todas las veces.
    private func counts(_ mounted: Mounted, _ page: PageModel, until isRight: ([String: Int]) -> Bool, _ act: () -> Void) async -> [String: Int] {
        var counts: [String: Int] = [:]
        for _ in 0..<10 {
            page.clearSelection()
            page.click(1)
            await mounted.settle(3)
            let before = BodyCount.counts
            act()
            await mounted.settle(5)
            counts = BodyCount.counts.map { ($0, $1 - (before[$0] ?? 0)) }.reduce(into: [:]) { if $1.1 != 0 { $0[$1.0] = $1.1 } }
            if isRight(counts) { break }
        }
        return counts
    }

    /// Elegirlas todas en una lista de miles solo repinta las que se ven, y no hace en cada una los botones de la
    /// fila señalada (la estrella, los enlaces y «…»), que eran la mitad de lo que tardaba. Ni rehace la
    /// estrella, la carátula ni lo demás de la fila, que no dependen de lo elegido.
    @Test func seleccionarTodoSoloRepintaLasQueSeVen() async {
        let source = Source((0..<5000).map { TrackRow(id: "\($0)", title: "Canción \($0)", artist: "Ana", album: "Disco", artists: [ArtistLink(name: "Ana", route: .artist(id: "9", library: false))]) })
        let (mounted, page) = await mount(source)
        defer { mounted.close() }
        func isRight(_ counts: [String: Int]) -> Bool {
            func count(_ view: String) -> Int { counts[view] ?? 0 }
            return (6..<60).contains(count("TrackRowView")) && count("TracksPage") == 0 && count("TrackMoreButton") == 0 && count("TrackRowContent") == 0
                && count("FavoriteStar") == 0 && count("TrackFavoriteStar") == 0 && count("TrackLeadingCell") == 0
        }
        let counts = await counts(mounted, page, until: isRight) {
            source.linked = []
            page.selectAll(count: 5000)
        }
        #expect(isRight(counts), "\(counts)")
        #expect(Set(source.linked).count <= 1, "\(source.linked)")
    }

    /// Un clic repinta la fila que se elige y la que se suelta, no todas las que se ven.
    @Test func unClicSoloRehaceLasFilasQueCambian() async {
        let (mounted, page) = await mount(Source((0..<5000).map { song($0) }))
        defer { mounted.close() }
        func isRight(_ counts: [String: Int]) -> Bool { counts["TrackRowView"] == 2 && counts["TrackRowContent"] == 2 && counts["TrackFavoriteStar"] == 2 }
        let counts = await counts(mounted, page, until: isRight) { page.click(4) }
        #expect(isRight(counts), "\(counts)")
    }

    /// El clic derecho de verdad: el de una fila elegida es el de varias, y el de otra, el de siempre.
    @Test func elClicDerechoSobreLoElegidoEsParaTodas() async throws {
        let artist = ArtistLink(name: "Ana", route: .artist(id: "9", library: false))
        let songs = (1...12).map { TrackRow(id: "\($0)", title: "Canción \($0)", artist: "Ana", artists: [artist]) }
        let (mounted, page) = await mount(Source(songs), isAccessible: true)
        defer { mounted.close() }
        let content = try #require(mounted.window.contentView)
        func y(_ row: Int) throws -> CGFloat {
            let element = try #require(mounted.element("Canción \(row + 1), Ana")), frame = try #require(element.object.value(forKey: "accessibilityFrame") as? NSRect)
            return content.bounds.height - mounted.window.convertFromScreen(frame).midY
        }
        let several = [L10n.addToPlaylist, .play, .playNext, .playLast, .addToFavorites, .removeFromLibrary].map(\.text)
        page.click(2)
        page.click(4, .extend)
        await mounted.settle()
        #expect(mounted.menu(x: 300, y: try y(3)) == several)
        #expect(mounted.menu(x: 300, y: try y(7)).contains(L10n.goToItsArtist.text), "ir al artista es de una sola")
        #expect(page.selection.rows == [2, 3, 4])
    }

    /// VoiceOver: qué filas están elegidas, y cómo elegir varias sin ⌘.
    @Test func voiceOverSabeCuálesEstánElegidasYPuedeElegirVarias() async throws {
        let (mounted, page) = await mount(Source((1...6).map { song($0) }), isAccessible: true)
        defer { mounted.close() }
        func row(_ number: Int) throws -> Mounted.Element { try #require(mounted.element("Canción \(number), Ana")) }
        func isSelected(_ number: Int) throws -> Bool { (try row(number).object.value(forKey: "accessibilitySelected") as? NSNumber)?.boolValue == true }
        #expect(try row(2).perform(L10n.selectionAdd.text))
        #expect(try row(5).perform(L10n.selectionAdd.text))
        await mounted.settle()
        #expect(page.selection.rows == [1, 4])
        #expect(try (1...6).map(isSelected) == [false, true, false, false, true, false])
        #expect(try row(2).perform(L10n.selectionRemove.text))
        await mounted.settle()
        #expect(page.selection.rows == [4])
        #expect(try !isSelected(2))
    }
}
