import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Apunta lo que se le pide. La playlist `p.mía` es del usuario; `p.ajena`, no.
@MainActor
private final class Source: PageSource {
    let editing = SwitchSetting(key: SwitchSetting.libraryEditingKey, defaults: .temporary())
    var canEditLibrary: Bool { editing.isOn }
    var sidebar = SidebarContents()
    var pin: LibraryPinState? = .canPin
    var moves: LibraryMoves = []
    var page: PageContent?
    var canReorder = true
    private(set) var log: [String] = []

    func cachedState(for route: Route) -> PageState? { page.map { PageState(content: $0) } }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func cachedSidebar() -> SidebarContents { sidebar }
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) { log.append("reproducir \(track.id)") }
    func play(_ card: MediaCard) { log.append("reproducir \(card.id)") }
    func libraryMenu(for target: LibraryTarget) -> LibraryMenuState? {
        // Una playlist no se mete en otra.
        LibraryMenuState(isFavorite: false, playlists: target.isPlaylist ? nil : [LibraryPlaylistChoice(id: "p.mía", name: "Mía")], pin: pin, moves: target.track == nil ? [] : moves)
    }
    func editLibrary(_ command: LibraryCommand, on target: LibraryTarget) { log.append("\(command) \(target.name)") }
    func editLibrary(_ command: LibraryCommand, on tracks: [TrackRow], in route: Route) { log.append("\(command) \(tracks.map(\.title).joined(separator: "+"))") }
    func organizeSidebar(_ command: SidebarCommand) { log.append("\(command)") }
    func canReorderTracks(in route: Route) -> Bool { canReorder }
    /// La lista que se veía al mover.
    private(set) var movedIn: [TrackRow] = []
    func moveTracks(at places: IndexSet, to destination: Int, of shown: [TrackRow], in route: Route) -> Bool {
        movedIn = shown
        log.append("mover \(Array(places)) a \(destination)")
        return true
    }
}

private func playlist(_ id: String, canEdit: Bool = true) -> SidebarPlaylist { SidebarPlaylist(id: "p.\(id)", name: id, route: .playlist(id: "p.\(id)", library: true), canEdit: canEdit) }
private func folder(_ id: String, _ children: [SidebarPlaylist] = []) -> SidebarPlaylist { SidebarPlaylist(id: "p.\(id)", name: id, children: children) }
private func pin(_ id: String) -> SidebarPin { SidebarPin(id: "l.\(id)", title: id, route: .album(id: "l.\(id)", library: true)) }

private let own = Route.playlist(id: "p.mía", library: true)
private let tracks = (0..<6).map { TrackRow(id: "i.\($0)", title: "Canción \($0)", artist: "Ana") }
private let album = MediaCard(id: "l.9", title: "Álbum", route: .album(id: "l.9", library: true))

@MainActor
@Suite("Organizar la barra lateral", .serialized)
struct SidebarOrganizingTests {
    private let source = Source()

    private func root(_ route: Route = .home) -> RootModel {
        if source.sidebar == SidebarContents() {
            source.sidebar = SidebarContents(
                playlists: [
                    SidebarPlaylist(id: "p.fav", name: "Canciones favoritas", route: .playlist(id: "p.fav", library: true), isFavorites: true),
                    playlist("mía"), playlist("ajena", canEdit: false), folder("Viajes", [folder("Verano", [playlist("playa")])]), folder("Vacía"),
                ],
                pins: [pin("uno"), pin("dos"), pin("tres")]
            )
        }
        return RootModel(source: source, initialRoute: route, isDebugPanelVisible: false, defaults: .temporary())
    }

    // MARK: Qué se puede hacer

    @Test func adóndeSePuedeLlevarCadaCosa() {
        let playlists = root().sidebar.playlists
        func folders(_ id: String) -> [String]? { playlists.folderMove(of: id)?.folders.map(\.name) }
        #expect(folders("p.mía") == ["Viajes", "Viajes › Verano", "Vacía"])
        #expect(folders("p.playa") == ["Viajes", "Vacía"] && playlists.folderMove(of: "p.playa")?.current == "p.Verano", "en la suya ya está")
        #expect(folders("p.Viajes") == ["Vacía"], "ni en sí misma ni en las que tiene dentro")
        #expect(folders("p.Vacía") == ["Viajes", "Viajes › Verano"])
        #expect(folders("p.fav") == nil && folders("p.no") == nil)
    }

    @Test func loQuePasaAlSoltarEnCadaSitio() {
        let root = root()
        func action(_ content: DragContent, _ spot: DropSpot) -> DropAction? { root.dropAction(content, on: spot) }
        let song = DragContent.tracks([tracks[0]], route: .librarySongs), several = DragContent.tracks(Array(tracks[0...2]), route: .librarySongs)
        // Canciones y álbumes, a una playlist propia.
        for content in [song, several, .card(album), .pin(pin("uno"))] {
            #expect(action(content, .playlist(id: "p.mía")) == .addToPlaylist(id: "p.mía"))
            for spot in [DropSpot.playlist(id: "p.ajena"), .playlist(id: "p.Viajes"), .playlist(id: "p.fav"), .playlists] { #expect(action(content, spot) == nil, "\(spot)") }
        }
        // Playlists y carpetas, a una carpeta o fuera de todas.
        #expect(action(.playlist(playlist("mía")), .playlist(id: "p.Vacía")) == .move(id: "p.mía", folder: "p.Vacía"))
        #expect(action(.playlist(folder("Vacía")), .playlist(id: "p.Verano")) == .move(id: "p.Vacía", folder: "p.Verano"))
        #expect(action(.playlist(folder("Viajes")), .playlist(id: "p.Verano")) == nil && action(.playlist(folder("Viajes")), .playlist(id: "p.Viajes")) == nil)
        #expect(action(.playlist(playlist("playa")), .playlist(id: "p.Verano")) == nil, "ya está ahí")
        #expect(action(.playlist(playlist("playa")), .playlists) == .move(id: "p.playa", folder: nil))
        #expect(action(.playlist(playlist("mía")), .playlists) == nil, "ya está suelta")
        #expect(action(.playlist(playlist("mía")), .playlist(id: "p.ajena")) == nil)
        // La misma playlist, desde su tarjeta.
        #expect(action(.card(MediaCard(id: "p.mía", title: "mía", route: own)), .playlist(id: "p.Vacía")) == .move(id: "p.mía", folder: "p.Vacía"))
        // A «Fijados», lo que se pueda fijar.
        #expect(action(.card(album), .pins) == .pin && action(song, .pin(id: "l.uno")) == .pin && action(.playlist(playlist("mía")), .pins) == .pin)
        #expect(action(several, .pins) == nil && action(.playlist(folder("Vacía")), .pins) == nil)
        source.pin = nil
        #expect(action(.card(album), .pins) == nil, "ya hay seis")
        // Los fijados entre sí ocupan el puesto del otro: así se llega a todos.
        #expect(action(.pin(pin("uno")), .pin(id: "l.tres")) == .movePin(id: "l.uno", after: "l.tres"))
        #expect(action(.pin(pin("tres")), .pin(id: "l.dos")) == .movePin(id: "l.tres", after: "l.uno"))
        #expect(action(.pin(pin("dos")), .pin(id: "l.uno")) == .movePin(id: "l.dos", after: nil))
        #expect(action(.pin(pin("dos")), .pin(id: "l.dos")) == nil && action(.pin(pin("dos")), .pins) == nil)
        #expect(action(.pin(pin("dos")), .page) == .unpin && action(.card(album), .page) == nil && action(song, .page) == nil)
        source.editing.isOn = false
        #expect(action(song, .playlist(id: "p.mía")) == nil && action(.pin(pin("dos")), .page) == nil)
    }

    @Test func entreLasCancionesDeSuPlaylist() {
        source.page = .detail(DetailHeader(title: "Mía"), tracks: tracks, more: [])
        let root = root(own)
        func action(_ places: IndexSet, _ row: Int, below: Bool, from route: Route = own) -> DropAction? {
            root.dropAction(.tracks(places.map { tracks[$0] }, route: route), on: .track(row, TrackPlace(tracks[row]), isBelow: below, route: own))
        }
        #expect(action([0], 2, below: true) == .moveTracks([0], to: 3, route: own) && action([0], 2, below: false) == .moveTracks([0], to: 2, route: own))
        #expect(action([1, 2], 0, below: false) == .moveTracks([1, 2], to: 0, route: own))
        for (row, below) in [(0, true), (1, false), (1, true), (2, false), (2, true), (3, false)] { #expect(action([1, 2], row, below: below) == nil, "ya están ahí") }
        #expect(action([1, 3], 1, below: true) == .moveTracks([1, 3], to: 2, route: own), "separadas, se juntan")
        #expect(action([0], 2, below: true, from: .librarySongs) == nil, "de otra lista")
        source.canReorder = false
        #expect(action([0], 2, below: true) == nil)
    }

    /// Mientras se arrastra, una sincronización quita la primera de la lista: los puestos ya no son los de antes.
    @Test func siLaListaCambiaDuranteElArrastreSeMuevenLasMismas() {
        source.page = .detail(DetailHeader(title: "Mía"), tracks: tracks, more: [])
        let root = root(own), page = root.page(for: root.navigation.current)
        let token = root.drags.begin(root.dragged(tracks[2], at: 2, in: page))
        page.apply(PageState(content: .detail(DetailHeader(title: "Mía"), tracks: Array(tracks[1...]), more: [])))
        #expect(page.state.content?.tracks.count == 5)
        // La fila sobre la que se suelta aún es la de antes: en su puesto ya hay otra.
        root.drop([token], on: .track(4, TrackPlace(tracks[4]), isBelow: true, route: own))
        #expect(source.log.isEmpty)
        root.drop([token], on: .track(4, TrackPlace(tracks[5]), isBelow: true, route: own))
        #expect(source.log == ["mover [1] a 5"], "la 2 está ahora en el puesto 1")
        #expect(source.movedIn == Array(tracks[1...]), "los puestos son de la lista que se ve")
        // La que se arrastra ya no está.
        let gone = root.drags.begin(root.dragged(tracks[2], at: 1, in: page))
        page.apply(PageState(content: .detail(DetailHeader(title: "Mía"), tracks: Array(tracks[3...]), more: [])))
        root.drop([gone], on: .track(0, TrackPlace(tracks[3]), isBelow: false, route: own))
        #expect(source.log.count == 1)
    }

    @Test func seArrastranTodasLasElegidas() {
        source.page = .tracks(title: "Mía", tracks)
        let root = root(own), page = root.page(for: root.navigation.current)
        page.say = { _ in }
        page.click(3)
        page.click(1, .toggle)
        #expect(root.dragged(tracks[1], at: 1, in: page) == .tracks([tracks[1], tracks[3]], route: own))
        #expect(root.dragged(tracks[0], at: 0, in: page) == .tracks([tracks[0]], route: own), "la que no está elegida va sola")
    }

    /// SwiftUI reutiliza el testigo si se arrastra dos veces lo mismo, aunque lo elegido ya sea otra cosa.
    @Test func elTestigoDeUnaVistaValeEnSuSiguienteArrastre() {
        let root = root(), view = UUID()
        let token = root.drags.begin(.card(album), from: view)
        root.drop([token], on: .pins)
        #expect(root.drags.current == nil, "al soltar se acaba, aunque la lista no avise")
        root.drags.begin(.playlist(playlist("suelta")))
        root.drags.end()
        root.drags.begin(.playlist(playlist("mía")), from: view)
        root.drop([token], on: .playlist(id: "p.Vacía"))
        #expect(source.log.count == 2 && source.log.last == #"move(id: "p.mía", folder: Optional("p.Vacía"))"#)
    }

    /// Lo que viene de otra app, o de un arrastre anterior, no hace nada.
    @Test func soloValeElArrastreEnMarcha() {
        let root = root()
        let old = root.drags.begin(.card(album)), new = root.drags.begin(.playlist(playlist("mía")))
        root.drop([old], on: .playlist(id: "p.mía"))
        root.drop([], on: .playlist(id: "p.Vacía"))
        #expect(source.log.isEmpty)
        root.drags.end()
        #expect(root.drags.current == nil && root.dropAction(on: .playlist(id: "p.Vacía")) == nil)
        root.drop([new], on: .playlist(id: "p.Vacía"))
        #expect(source.log == [#"move(id: "p.mía", folder: Optional("p.Vacía"))"#], "lo soltado llega después de acabar")
    }

    // MARK: En la barra lateral de verdad

    private func mountSidebar(_ root: RootModel, offersEveryMenuAction: Bool = false) async -> Mounted {
        let defaults = UserDefaults.temporary()
        defaults.set(true, forKey: "sidebar.pins.expanded")
        let mounted = Mounted(SidebarView(root: root).environment(root).environment(\.offersEveryMenuAction, offersEveryMenuAction).defaultAppStorage(defaults), size: CGSize(width: 240, height: 800), isAccessible: true)
        await mounted.settle(20)
        return mounted
    }

    /// El centro de la fila con ese nombre, contado desde arriba.
    private func row(_ name: String, in mounted: Mounted) throws -> CGFloat {
        let (table, index) = try place(name, in: mounted)
        return mounted.window.frame.height - table.convert(table.rect(ofRow: index), to: nil).midY
    }

    /// Lo que VoiceOver lee de esa fila. La tabla de una ventana que no se enseña no da las suyas: se le piden.
    private func element(_ name: String, in mounted: Mounted) throws -> Mounted.Element {
        let (table, index) = try place(name, in: mounted)
        let view = try #require(table.view(atColumn: 0, row: index, makeIfNecessary: true))
        return try #require(mounted.elements(in: view).first { !$0.actions.isEmpty })
    }

    /// Con los fijados desplegados y las carpetas no.
    private func place(_ name: String, in mounted: Mounted) throws -> (table: NSTableView, index: Int) {
        let table = try #require(mounted.views(NSTableView.self).first)
        let names = [L10n.search, .home, .browse, .radio, .library, .pins].map(\.text) + source.sidebar.pins.map(\.title)
            + [L10n.recentlyAdded, .artists, .albums, .songs, .musicVideos, .madeForYou, .playlists, .allPlaylists].map(\.text) + source.sidebar.playlists.map(\.name)
        try #require(table.numberOfRows == names.count)
        return (table, try #require(names.firstIndex(of: name), "no está \(name)"))
    }

    @Test func soltarEnLaBarraLateral() async throws {
        let root = root(), mounted = await mountSidebar(root)
        defer { mounted.close() }
        #expect(root.drags.current == nil, "montar las filas no empieza ningún arrastre")
        func drag(_ content: DragContent, to name: String) async throws -> NSDragOperation {
            let drag = try FakeDrag(root.drags.begin(content), in: mounted)
            let operation = await drag.move(x: 100, y: try row(name, in: mounted))
            await drag.drop()
            root.drags.end()
            return operation
        }
        #expect(try await drag(.card(album), to: "mía") == .copy)
        #expect(try await drag(.tracks(Array(tracks[0...1]), route: .librarySongs), to: "mía") == .copy)
        #expect(try await drag(.playlist(playlist("mía")), to: "Vacía") == .move)
        #expect(try await drag(.playlist(folder("Vacía")), to: "Viajes") == .move)
        #expect(try await drag(.playlist(playlist("playa")), to: L10n.allPlaylists.text) == .move)
        #expect(try await drag(.pin(pin("uno")), to: "tres") == .move)
        #expect(try await drag(.card(album), to: L10n.pins.text) == .copy)
        let wanted = [
            #"addToPlaylist(id: "p.mía") Álbum"#, #"addToPlaylist(id: "p.mía") Canción 0+Canción 1"#, #"move(id: "p.mía", folder: Optional("p.Vacía"))"#,
            #"move(id: "p.Vacía", folder: Optional("p.Viajes"))"#, #"move(id: "p.playa", folder: nil)"#, #"movePin(id: "l.uno", after: Optional("l.tres"))"#, "pin Álbum",
        ]
        #expect(source.log.map { $0.replacing("PrestoUI.SidebarCommand.", with: "") } == wanted)
        // Donde no se admite, ni se ofrece ni pasa nada.
        #expect(try await drag(.card(album), to: "ajena") == [])
        #expect(try await drag(.card(album), to: "Viajes") == [])
        #expect(try await drag(.playlist(playlist("mía")), to: "ajena") == [])
        source.editing.isOn = false
        await mounted.settle()
        #expect(try await drag(.card(album), to: "mía") == [])
        #expect(source.log.count == wanted.count)
    }

    /// El recuadro de la fila que va a recibir algo no toca la flecha de desplegar que tiene delante.
    @Test(arguments: ["Viajes", "Fijados"]) func elResaltadoNoTocaLaFlecha(_ name: String) async throws {
        let root = root(), mounted = await mountSidebar(root)
        defer { mounted.close() }
        let y = try row(name == "Fijados" ? L10n.pins.text : name, in: mounted), view = try #require(mounted.window.contentView)
        func picture() throws -> NSBitmapImageRep {
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            return bitmap
        }
        let before = try picture()
        let drag = try FakeDrag(root.drags.begin(name == "Fijados" ? .card(album) : .playlist(playlist("mía"))), in: mounted)
        #expect(await drag.move(x: 100, y: y) != [])
        await mounted.settle()
        let after = try picture(), scale = CGFloat(after.pixelsWide) / view.bounds.width
        let start = try #require((0..<after.pixelsWide).first { x in after.colorAt(x: x, y: Int(y * scale)) != before.colorAt(x: x, y: Int(y * scale)) })
        // Las flechas son botones de AppKit, con algo de aire alrededor del dibujo.
        let arrow = try #require(mounted.views(NSButton.self).map { $0.convert($0.bounds, to: nil) }.first { $0.minY < view.bounds.height - y && $0.maxY > view.bounds.height - y })
        await drag.drop()
        #expect(CGFloat(start) / scale >= arrow.maxX, "empieza en \(CGFloat(start) / scale) y la flecha acaba en \(arrow.maxX)")
    }

    /// El sistema ofrece también lo que viene de fuera: un archivo del Finder.
    @Test func loDeOtraAppNoSeAdmite() async throws {
        let root = root(), mounted = await mountSidebar(root)
        defer { mounted.close() }
        let drag = try FakeDrag(DragToken(id: UUID()), in: mounted)
        #expect(await drag.move(x: 100, y: try row("mía", in: mounted)) == [])
        await drag.drop()
        #expect(source.log.isEmpty)
    }

    @Test func soltarEntreLasCanciones() async throws {
        source.page = .detail(DetailHeader(title: "Mía"), tracks: tracks, more: [])
        let root = root(own), page = root.page(for: root.navigation.current)
        #expect(page.canReorderTracks)
        let mounted = Mounted(PageView(page: page).environment(root).modifier(DropTarget(spot: .page, root: root)), size: CGSize(width: 900, height: 900), isAccessible: true)
        defer { mounted.close() }
        await mounted.settle(20)
        func y(_ track: Int) throws -> CGFloat {
            let frame = try #require(mounted.elements.first { $0.label.contains("Canción \(track)") }).frame
            return mounted.window.frame.maxY - frame.midY
        }
        func drag(_ content: DragContent, _ track: Int, _ offset: CGFloat) async throws -> NSDragOperation {
            let drag = try FakeDrag(root.drags.begin(content), in: mounted)
            let operation = await drag.move(x: 300, y: try y(track) + offset)
            await drag.drop()
            root.drags.end()
            return operation
        }
        let first = root.dragged(tracks[0], at: 0, in: page)
        #expect(try await drag(first, 3, 12) == .move && source.log.last == "mover [0] a 4")
        #expect(try await drag(first, 3, -12) == .move && source.log.last == "mover [0] a 3")
        #expect(try await drag(first, 0, 12) == [] && source.log.count == 2)
        // Un fijado se quita de «Fijados» en cualquier sitio de la página.
        #expect(try await drag(.pin(pin("uno")), 3, 0) == .delete && source.log.last == "unpin uno")
        // Con VoiceOver, como acciones de la fila. La primera no sube y la última no baja.
        func actions(_ track: Int) -> [String] { mounted.elements.filter { $0.label.contains("Canción \(track)") }.flatMap { $0.actions.map(\.name) } }
        #expect(!actions(0).contains(L10n.moveUp.text) && actions(0).contains(L10n.moveDown.text))
        #expect(actions(5).contains(L10n.moveUp.text) && !actions(5).contains(L10n.moveDown.text))
        let moves = [L10n.moveUp.text, L10n.moveDown.text]
        #expect(actions(2).filter(moves.contains) == moves, "en el orden del menú")
        #expect(mounted.elements.first { $0.label.contains("Canción 2") }?.perform(L10n.moveUp.text) == true)
        #expect(source.log.last == "\(LibraryCommand.moveInPlaylist(.up)) Canción 2")
    }

    /// Lo que se hace arrastrando un fijado, también sin VoiceOver y en el orden del menú.
    @Test func lasAccionesDeUnFijadoVanEnSuOrden() async throws {
        source.pin = .pinned(moves: [.up, .down])
        let sidebar = await mountSidebar(root())
        defer { sidebar.close() }
        let wanted = [L10n.unpinAlbum, .moveUp, .moveDown].map(\.text)
        #expect(try element("dos", in: sidebar).actions.map(\.name).filter(wanted.contains) == wanted)
    }

    /// Con VoiceOver las filas ofrecen todo su menú, y lo que se puede arrastrar ya tenía sus acciones: una vez cada una.
    @Test func conVoiceOverNadaSaleDosVeces() async throws {
        source.page = .detail(DetailHeader(title: "Mía"), tracks: tracks, more: [])
        (source.pin, source.moves) = (.pinned(moves: [.up, .down]), [.up, .down])
        let root = root(own), page = root.page(for: root.navigation.current)
        let list = Mounted(PageView(page: page).environment(root).environment(\.offersEveryMenuAction, true), size: CGSize(width: 900, height: 900), isAccessible: true)
        let sidebar = await mountSidebar(root, offersEveryMenuAction: true)
        defer { for mounted in [list, sidebar] { mounted.close() } }
        await list.settle(20)
        let track = try #require(list.elements.first { $0.label.contains("Canción 2") && !$0.actions.isEmpty })
        for (element, wanted) in [(track, [L10n.moveUp, .moveDown, .unpinSong]), (try element("dos", in: sidebar), [.moveUp, .moveDown, .unpinAlbum])] {
            let names = element.actions.map(\.name)
            for action in wanted { #expect(names.count { $0 == action.text } == 1, "\(action) en \(names)") }
        }
        // Lo que en el menú es un submenú, aquí es una acción por carpeta.
        let mine = try element("mía", in: sidebar)
        #expect(mine.perform(L10n.moveToNamedFolder.text("Viajes › Verano")))
        #expect(source.log.last?.hasSuffix(#"move(id: "p.mía", folder: Optional("p.Verano"))"#) == true)
        #expect(!mine.actions.map(\.name).contains(L10n.moveToFolder.text) && !mine.actions.map(\.name).contains(L10n.outOfFolder.text), "está suelta")
        #expect(mine.perform(L10n.newFolder.text) && root.editing.prompt == .newFolder(parent: nil, containing: "p.mía"))
    }

    /// Las listas que no se pueden ordenar no preparan nada en sus filas.
    @Test func enLasDemásPáginasNoSeOrdena() {
        source.page = .detail(DetailHeader(title: "Álbum"), tracks: tracks, more: [])
        #expect(!PageModel(route: .album(id: "l.9", library: true), source: source).canReorderTracks)
        source.canReorder = false
        #expect(!PageModel(route: own, source: source).canReorderTracks)
        source.canReorder = true
        source.editing.isOn = false
        let page = PageModel(route: own, source: source)
        #expect(!page.canReorderTracks)
        source.editing.isOn = true
        page.checkReordering()
        #expect(page.canReorderTracks)
    }

    /// Lo que se ve ordenado o a medias no está en sus puestos: ni se arrastra dentro ni se ofrece subir o bajar.
    @Test func enUnaListaOrdenadaOFiltradaNoSeMueveNada() async throws {
        source.page = .detail(DetailHeader(title: "Mía"), tracks: tracks, more: [])
        source.moves = [.up, .down]
        let root = root(own), page = root.page(for: root.navigation.current), track = LibraryTarget.track(tracks[2], route: own)
        func offersMoving() -> Bool { root.menuCommands(for: track).joined().contains { if case .moveTrack = $0 { true } else { false } } }
        #expect(page.canReorderTracks && root.showsOwnOrder(of: own) && offersMoving())
        page.sort(by: ListSort(.title, reversed: true))
        #expect(page.shown?.tracks.first?.id == "i.5")
        #expect(!page.canReorderTracks && !root.showsOwnOrder(of: own) && !offersMoving())
        page.sort(by: nil)
        #expect(page.canReorderTracks && offersMoving())
        page.filter("Canción 2")
        #expect(!page.canReorderTracks && !root.showsOwnOrder(of: own) && !offersMoving())
        // En las demás páginas no cambia nada.
        #expect(root.showsOwnOrder(of: .librarySongs))
    }

    // MARK: Los menús

    @Test func elMenúDeUnaCarpeta() async throws {
        let root = root(), mounted = await mountSidebar(root)
        defer { mounted.close() }
        let titles = [L10n.renamePlaylist, .newFolderInside, .moveToFolder, .deleteFolder].map(\.text)
        #expect(mounted.menu(x: 100, y: try row("Vacía", in: mounted)) == titles)
        let empty = try #require(mounted.menuItems(x: 100, y: try row("Vacía", in: mounted)).last), full = try #require(mounted.menuItems(x: 100, y: try row("Viajes", in: mounted)).last)
        #expect(empty.isEnabled && (empty.subtitle ?? "").isEmpty)
        #expect(!full.isEnabled && full.title == L10n.deleteFolder.text && full.subtitle == L10n.folderNotEmpty.text, "se ve por qué no se puede")
        let submenu = try #require(mounted.menuItems(x: 100, y: try row("Vacía", in: mounted))[2].submenu)
        submenu.update()
        #expect(submenu.items.filter { !$0.isSeparatorItem }.map(\.title) == [L10n.newFolder.text, "Viajes", "Viajes › Verano"])
    }

    @Test func losMenúsDeLosFijados() {
        func groups(_ target: LibraryTarget, _ pin: LibraryPinState?, on page: Route = .home, isPinRow: Bool = false) -> [MenuCommand] {
            MenuCommand.groups(for: target, on: page, links: MusicLinks(), library: LibraryMenuState(pin: pin), isPinRow: isPinRow).joined().filter { [.pin, .unpin, .movePin].contains($0.kind) }
        }
        let song = LibraryTarget.track(tracks[0], route: .librarySongs), video = LibraryTarget.track(TrackRow(id: "i.v", title: "Vídeo", artist: "Ana", isVideo: true), route: .pins)
        #expect(groups(song, .canPin) == [.pin(.song)] && groups(.card(album), .canPin) == [.pin(.album)] && groups(song, nil).isEmpty)
        #expect(groups(.card(MediaCard(id: "p.1", title: "Una", route: own)), .canPin).first?.title == .pinPlaylist)
        #expect(groups(.card(MediaCard(id: "r.1", title: "Ana", shape: .circle, route: .artist(id: "r.1", library: true))), .canPin).first?.title == .pinArtist)
        #expect(groups(video, .pinned(moves: []), isPinRow: true).first?.title == .unpinVideo)
        // El orden solo se ve en «Fijados».
        #expect(groups(.card(album), .pinned(moves: [.up, .down])) == [.unpin(.album)])
        #expect(groups(.card(album), .pinned(moves: [.up, .down]), isPinRow: true) == [.unpin(.album), .movePin(.up), .movePin(.down)])
        #expect(groups(.card(album), .pinned(moves: .down), on: .pins) == [.unpin(.album), .movePin(.down)])
        let root = root()
        for command in [MenuCommand.pin(.album), .unpin(.album), .movePin(.up)] { root.perform(command, on: .card(album)) }
        #expect(source.log == ["pin Álbum", "unpin Álbum", "\(LibraryCommand.movePin(.up)) Álbum"])
    }

    @Test func variasCancionesSeMuevenJuntas() {
        source.page = .tracks(title: "Mía", tracks)
        let root = root(own)
        func moves(_ rows: [Int]) -> LibraryMoves { root.moves(of: rows.map { tracks[$0] }, in: own) }
        #expect(moves([1, 2]) == [.up, .down] && moves([0, 1]) == .down && moves([4, 5]) == .up && moves([0, 1, 2, 3, 4, 5]) == [])
        #expect(moves([0, 5]) == [.up, .down], "separadas, el primer paso las junta")
        #expect(root.moves(of: tracks.dropLast(4), in: .librarySongs) == [])
        for (rows, direction) in [([2, 3], LibraryMoves.up), ([2, 3], .down), ([0, 5], .up), ([0, 5], .down)] { root.perform(.moveTrack(direction), on: rows.map { tracks[$0] }, in: own) }
        #expect(source.log == ["mover [2, 3] a 1", "mover [2, 3] a 5", "mover [0, 5] a 0", "mover [0, 5] a 6"])
        source.canReorder = false
        #expect(moves([1, 2]) == [])
    }

    @Test func lasPreguntasDeLasCarpetas() {
        let root = root()
        func answer(_ prompt: LibraryPrompt, _ name: String? = nil) {
            root.editing.ask(prompt)
            if let name { root.editing.draft = name }
            root.editing.confirm(prompt, in: root)
        }
        root.editing.ask(.renameFolder(id: "p.Viajes", current: "Viajes"))
        #expect(root.editing.draft == "Viajes")
        answer(.newFolder(parent: "p.Viajes", containing: "p.mía"), " Otoño ")
        answer(.renameFolder(id: "p.Viajes", current: "Viajes"), "Escapadas")
        answer(.removeFolder(id: "p.Vacía", name: "Vacía"))
        answer(.newFolder(parent: nil, containing: nil), "  ")
        #expect(source.log == [
            #"createFolder(name: "Otoño", parent: Optional("p.Viajes"), containing: Optional("p.mía"))"#, #"renameFolder(id: "p.Viajes", name: "Escapadas")"#, #"removeFolder(id: "p.Vacía")"#,
        ])
    }

    /// «Archivo › Elemento de la barra lateral»: se llega con las flechas y la barra de menús.
    @Test func laFilaMarcadaTieneSuMenúArriba() {
        let root = root()
        #expect(root.markedRow == nil)
        root.select(.pin(id: "l.dos"))
        #expect(root.markedRow == .pin(pin("dos")))
        root.select(.section(own))
        #expect(root.markedRow == .playlist(playlist("mía")))
        root.select(.folder(id: "p.Vacía"))
        #expect(root.markedRow == .playlist(folder("Vacía")))
        source.editing.isOn = false
        #expect(root.markedRow == nil, "de una carpeta no queda nada que hacer")
    }
}
