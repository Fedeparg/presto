import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Apunta lo que se pone en la cola y dónde.
private final class QueueSource: PageSource {
    var log: [String] = []
    func enqueue(_ tracks: [TrackRow], in route: Route, at place: QueuePlace) { log.append("\(tracks.map(\.id).joined()) \(place) \(route.name)") }
    func enqueue(_ card: MediaCard, at place: QueuePlace) { log.append("tarjeta \(card.id) \(place)") }

    func cachedState(for route: Route) -> PageState? { nil }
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
            player.queue = PlaybackQueue(history: entries("h", history), upcoming: entries("u", upcoming))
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

        @Test("Entra delante de la fila que marca la línea, y sin lo que no se puede reproducir", arguments: [(0, 0.1, "before(\"u0\")"), (1, 0.1, "before(\"u1\")"), (1, 0.9, "before(\"u2\")"), (2, 0.9, "last")])
        func betweenTwo(row: Int, fraction: Double, place: String) async throws {
            #expect(try await drop(upcoming: 3, onRow: row, at: fraction) == "ab \(place) album:5")
        }

        @Test("Debajo de la última, al final")
        func below() async throws {
            #expect(try await drop(upcoming: 2, onRow: nil, at: 0.8) == "ab last album:5")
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

        @Test("De un arrastre anterior no entra nada")
        func anOldDrag() {
            let old = root.drags.begin(.tracks([row("a")], route: album))
            root.drags.begin(.tracks([row("b")], route: album))
            root.enqueue([old], at: .last)
            #expect(source.log.isEmpty)
        }
    }
}
