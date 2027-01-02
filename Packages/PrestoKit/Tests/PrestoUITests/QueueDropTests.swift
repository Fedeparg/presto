import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Apunta lo que se pone en la cola y dónde.
private final class QueueSource: PageSource {
    var log: [String] = []
    /// Además, lo pone en la cola de este.
    var player: PlayerBarModel?
    func enqueue(_ tracks: [TrackRow], in route: Route, at place: QueuePlace) {
        log.append("\(tracks.map(\.id).joined()) \(place) \(route.name)")
        player?.queue.insert(tracks.map { QueueEntry(id: "nueva-\($0.id)", title: $0.title, artist: $0.artist) }, at: place)
    }
    func enqueue(_ card: MediaCard, at place: QueuePlace) { log.append("tarjeta \(card.id) \(place)") }

    var page: PageContent?
    func cachedState(for route: Route) -> PageState? { page.map { PageState(content: $0) } }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) {}
}

extension MountedTests {
    /// Arrastrar a la cola. Los arrastres son de mentira (`FakeDrag`): se prueba lo que pasa al soltar.
    @MainActor struct QueueDropTests {
        private let source = QueueSource()
        private let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, position: 60, duration: 200))
        private let root: RootModel
        private let album = Route.album(id: "5", library: false)

        init() { root = RootModel(source: source, initialRoute: .home, player: player, isDebugPanelVisible: false, defaults: .temporary()) }

        private func entries(_ name: String, _ count: Int) -> [QueueEntry] { (0..<count).map { QueueEntry(id: "\(name)\($0)", title: "Canción \($0)", artist: "Alguien") } }
        private func row(_ id: String, isPlayable: Bool = true) -> TrackRow { TrackRow(id: id, title: id, artist: "Alguien", isPlayable: isPlayable) }

        /// Suelta canciones de un álbum en un punto de una fila: 0 es su borde de arriba y 1, el de abajo.
        private func drop(history: Int = 0, upcoming: Int, onRow index: Int?, at fraction: CGFloat = 0.5) async throws -> String? {
            player.queue = QueueDisplay(history: entries("h", history), upcoming: entries("u", upcoming))
            let mounted = Mounted(QueuePanel(player: player, isVisible: true, root: root), size: CGSize(width: 270, height: 900))
            defer { mounted.close() }
            #expect(await mounted.until { mounted.views(NSTableView.self).first.map { $0.numberOfRows >= max(1, upcoming) } == true })
            await mounted.settle()
            let table = try #require(mounted.views(NSTableView.self).first), scroll = try #require(table.enclosingScrollView)
            table.scrollRowToVisible(0)
            await mounted.settle()
            let frame = index.map { table.convert(table.rect(ofRow: $0), to: nil) } ?? scroll.convert(scroll.bounds, to: nil)
            let drag = try FakeDrag(root.drags.begin(.tracks([row("a"), row("x", isPlayable: false), row("b")], route: album)), in: mounted)
            #expect(await drag.move(x: 120, y: mounted.window.frame.height - frame.maxY + frame.height * fraction) != [], "ahí no se deja soltar")
            await drag.drop()
            #expect(await mounted.until { !source.log.isEmpty })
            #expect(root.drags.current == nil)
            return source.log.last
        }

        @Test("Entra delante de la fila que marca la línea, y sin lo que no se puede reproducir", arguments: [(0, 0.1, "before(\"u0\")"), (1, 0.1, "before(\"u1\")"), (1, 0.9, "before(\"u2\")"), (2, 0.9, "bottom")])
        func betweenTwo(row: Int, fraction: Double, place: String) async throws {
            #expect(try await drop(upcoming: 3, onRow: row, at: fraction) == "ab \(place) album:5")
        }

        @Test("Debajo de la última, al final")
        func below() async throws {
            #expect(try await drop(upcoming: 2, onRow: nil, at: 0.8) == "ab bottom album:5")
        }

        @Test("En el historial, a continuación: lo ya oído no se cambia")
        func onTheHistory() async throws {
            #expect(try await drop(history: 3, upcoming: 3, onRow: 1) == "ab next album:5")
        }

        /// Una lista del sistema sin filas no deja soltar nada.
        @Test("Con la cola vacía se puede soltar en cualquier sitio", arguments: [0, 2])
        func empty(history: Int) async throws {
            #expect(try await drop(history: history, upcoming: 0, onRow: nil, at: 0.6)?.hasPrefix("ab ") == true)
        }

        /// Con pocas pendientes, lo siguiente está arriba gracias al hueco de debajo de la última, y al animar las filas
        /// nuevas el sistema lo quita un momento: la lista saltaba al historial.
        @Test("Soltar algo no mueve la lista: arriba sigue lo siguiente", arguments: [(3, 8), (20, 8), (3, 2), (3, 13), (5, 40)], [0, 1])
        func staysAtWhatComesNext(sizes: (history: Int, upcoming: Int), index: Int) async throws {
            source.player = player
            player.queue = QueueDisplay(history: entries("h", sizes.history), upcoming: entries("u", sizes.upcoming))
            let mounted = Mounted(QueuePanel(player: player, isVisible: true, root: root), size: CGSize(width: 270, height: 800))
            defer { mounted.close() }
            let next = sizes.history + 1
            func top() -> Int? {
                guard let table = mounted.views(NSTableView.self).first, let clip = table.enclosingScrollView?.contentView else { return nil }
                return table.row(at: CGPoint(x: 100, y: clip.bounds.minY + clip.contentInsets.top + 25))
            }
            #expect(await mounted.until { top() == next })
            await mounted.settle(20)
            let table = try #require(mounted.views(NSTableView.self).first)
            let start = try #require(table.enclosingScrollView?.contentView.bounds.minY)
            let frame = table.convert(table.rect(ofRow: next + index), to: nil)
            let drag = try FakeDrag(root.drags.begin(.tracks([row("a")], route: album)), in: mounted)
            #expect(await drag.move(x: 120, y: mounted.window.frame.height - frame.maxY + frame.height * 0.1) != [])
            // Con lo arrastrado quieto encima vuelve la barra de desplazamiento, y la fila lo tiene que seguir admitiendo.
            #expect(await mounted.until { table.enclosingScrollView?.hasVerticalScroller == true })
            await drag.drop()
            #expect(await mounted.until { table.numberOfRows == next + sizes.upcoming + 1 })
            #expect(player.queue.upcoming[index].id == "nueva-a")
            // Lo que dura la animación, y algo más.
            var places: Set<Int> = []
            for _ in 0..<100 {
                await mounted.settle(1)
                places.insert(top() ?? -1)
            }
            let end = try #require(table.enclosingScrollView?.contentView.bounds.minY)
            #expect(places == [next] && abs(end - start) < 1, "\(places.sorted()), de \(start) a \(end)")
        }

        enum QueueChange { case added, removed, advanced, shuffled, playing }

        /// The table looks for the place only when the mouse moves, and forgets it when its rows change.
        @Test("A song held still over the queue drops where the line is, even if the queue changes meanwhile", arguments: [QueueChange.added, .removed, .advanced, .shuffled, .playing])
        func heldStill(change: QueueChange) async throws {
            source.player = player
            let upcoming = entries("u", 30)
            player.queue = QueueDisplay(history: entries("h", 3), upcoming: upcoming)
            root.drags.hold.isButtonDown = { true }
            let mounted = Mounted(QueuePanel(player: player, isVisible: true, root: root), size: CGSize(width: 270, height: 800))
            defer { mounted.close() }
            #expect(await mounted.until { top(of: mounted) == 4 })
            await mounted.settle(20)
            let table = try #require(mounted.views(NSTableView.self).first)
            let frame = table.convert(table.rect(ofRow: 6), to: nil)
            let drag = try FakeDrag(root.drags.begin(.tracks([row("a")], route: album)), in: mounted)
            #expect(await drag.move(x: 120, y: mounted.window.frame.height - frame.maxY + frame.height * 0.1) != [])
            switch change {
            case .added: player.queue = QueueDisplay(history: entries("h", 3), upcoming: entries("u", 31))
            case .removed: player.queue = QueueDisplay(history: entries("h", 3), upcoming: entries("u", 29))
            case .advanced: player.queue = QueueDisplay(history: entries("h", 3) + upcoming.prefix(1), upcoming: Array(upcoming.dropFirst()))
            case .shuffled: player.queue = QueueDisplay(history: entries("h", 3), upcoming: upcoming.reversed())
            case .playing: player.nowPlaying = NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: true, position: 61, duration: 200)
            }
            await mounted.settle(20)
            #expect(table.numberOfRows == 34, "the rows stay as they were")
            await drag.drop()
            #expect(source.log == ["a before(\"u2\") album:5"])
            let index = try #require(player.queue.upcoming.firstIndex { $0.id == "nueva-a" })
            #expect(player.queue.upcoming[index + 1].id == "u2")
            let count = player.queue.history.count + 1 + player.queue.upcoming.count
            #expect(await mounted.until { table.numberOfRows == count && top(of: mounted) == player.queue.history.count + 1 }, "and then it catches up")
        }

        /// The rows of a system list do not say that their drag has ended.
        @Test("Once the button is up, the queue catches up even if nobody says that the drag is over")
        func letGoElsewhere() async throws {
            player.queue = QueueDisplay(upcoming: entries("u", 5))
            var isDown = true
            root.drags.hold.isButtonDown = { isDown }
            let mounted = Mounted(QueuePanel(player: player, isVisible: true, root: root), size: CGSize(width: 270, height: 800))
            defer { mounted.close() }
            #expect(await mounted.until { mounted.views(NSTableView.self).first?.numberOfRows == 5 })
            root.drags.begin(.tracks([row("a")], route: album))
            await mounted.settle()
            player.queue = QueueDisplay(upcoming: entries("u", 7))
            try await Task.sleep(for: .seconds(1))
            await mounted.settle()
            #expect(mounted.views(NSTableView.self).first?.numberOfRows == 5)
            isDown = false
            #expect(await mounted.until { mounted.views(NSTableView.self).first?.numberOfRows == 7 })
            #expect(!root.drags.hold.isOn)
        }

        private func top(of mounted: Mounted) -> Int? {
            guard let table = mounted.views(NSTableView.self).first, let clip = table.enclosingScrollView?.contentView else { return nil }
            return table.row(at: CGPoint(x: 100, y: clip.bounds.minY + clip.contentInsets.top + 25))
        }

        // MARK: Qué se arrastra

        @Test("Un álbum se pone entero; la tarjeta de una canción, como canción; y lo que no va en una cola, nada")
        func cards() {
            func drop(_ card: MediaCard) -> String? {
                source.log = []
                root.enqueue([root.drags.begin(.card(card))], at: .before("u1"))
                return source.log.first
            }
            #expect(drop(MediaCard(id: "5", title: "Disco", route: album)) == "tarjeta 5 before(\"u1\")")
            #expect(drop(MediaCard(id: "7", title: "Suelta", playable: .track(row("s")))) == "s before(\"u1\") home")
            #expect(drop(MediaCard(id: "9", title: "Alguien", shape: .circle, route: .artist(id: "9", library: false))) == nil)
        }

        @Test("De la barra lateral: una playlist y un álbum fijado, enteros; una canción fijada, como tal; y una carpeta, nada")
        func fromTheSidebar() {
            func drop(_ content: DragContent) -> String? {
                source.log = []
                root.enqueue([root.drags.begin(content)], at: .next)
                return source.log.first
            }
            #expect(drop(.playlist(SidebarPlaylist(id: "p.1", name: "Mía", route: .playlist(id: "p.1", library: true)))) == "tarjeta p.1 next")
            #expect(drop(.playlist(SidebarPlaylist(id: "p.2", name: "Carpeta", children: []))) == nil)
            #expect(drop(.pin(SidebarPin(id: "l.1", title: "Disco", route: .album(id: "l.1", library: true)))) == "tarjeta l.1 next")
            #expect(drop(.pin(SidebarPin(id: "i.1", title: "Suelta", route: .album(id: "l.1", library: true), track: row("i.1")))) == "i.1 next \(Route.pins.name)")
        }

        @Test("De una lista ordenada o filtrada entran las que se ven elegidas, en ese orden")
        func fromAnArrangedList() throws {
            source.page = .tracks(title: "Canciones", ["a", "b", "c", "d"].map { row($0) })
            root.open(.librarySongs)
            let page = root.page(for: root.navigation.current)
            func drag(_ row: Int) throws -> DragContent { root.dragged(try #require(page.shown?.tracks[row]), at: row, in: page) }
            page.sort(by: ListSort(.title, reversed: true))
            page.click(0)
            page.click(2, .extend)
            root.enqueue([root.drags.begin(try drag(1))], at: .next)
            #expect(source.log.last == "dcb next \(Route.librarySongs.name)")
            root.enqueue([root.drags.begin(try drag(3))], at: .last)
            #expect(source.log.last == "a last \(Route.librarySongs.name)", "la que no está elegida va sola")
            page.filter("d")
            root.enqueue([root.drags.begin(try drag(0))], at: .next)
            #expect(source.log.last == "d next \(Route.librarySongs.name)")
            page.sort(by: nil)
        }

        @Test("De un arrastre anterior no entra nada")
        func anOldDrag() {
            let old = root.drags.begin(.tracks([row("a")], route: album))
            root.drags.begin(.tracks([row("b")], route: album))
            root.enqueue([old], at: .last)
            #expect(source.log.isEmpty)
        }
    }
}
