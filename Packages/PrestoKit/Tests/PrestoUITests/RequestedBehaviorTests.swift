import AppKit
import Lyrics
import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
private final class Source: PageSource {
    let content: PageContent
    private(set) var played: [(id: String, route: Route)] = []

    init(_ content: PageContent) { self.content = content }

    func cachedState(for route: Route) -> PageState? { PageState(content: content) }
    func states(for route: Route) -> AsyncStream<PageState> { AsyncStream { $0.finish() } }
    func prefetch(_ route: Route) {}
    func sidebarPlaylists() -> AsyncStream<[SidebarPlaylist]> { AsyncStream { $0.finish() } }
    func play(_ track: TrackRow, in route: Route) { played.append((track.id, route)) }
}

extension Mounted {
    /// Los gestos solo llegan a una ventana puesta en pantalla. Así lo está sin que se note: transparente, detrás
    /// de todo, sin activar la app y sin quedarse con el ratón de nadie.
    fileprivate func orderUnseen() {
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderBack(nil)
    }

    /// Un clic en el centro de un elemento.
    fileprivate func click(_ element: Element) {
        guard let frame = (element.object.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue else { return }
        let point = window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) else { continue }
            window.sendEvent(event)
        }
    }
}

extension MountedTests {
    /// Lo que pidió el usuario, probado en la vista de verdad y no solo en el modelo. El autotest también lo
    /// comprueba, pero no se pasa con `swift test`.
    @MainActor struct RequestedBehaviorTests {
        private static let songs = (0..<4).map { TrackRow(id: "\($0)", title: "Canción \($0)", artist: "Ana") }

        /// Las tres clases de fila: en una lista, en un álbum y en lo destacado de un artista.
        nonisolated static let places = [Route.librarySongs, .album(id: "9", library: false), .artist(id: "9", library: false)]

        private func content(_ route: Route) -> PageContent {
            switch route {
            case .album: .detail(DetailHeader(title: "Álbum", subtitle: "Ana"), tracks: Self.songs, more: [])
            case .artist: .artist(ArtistHeader(name: "Ana", highlights: ArtistHighlights(title: "Populares", songs: Self.songs, details: Array(repeating: "", count: 4))), [])
            default: .tracks(title: "Canciones", Self.songs)
            }
        }

        @Test(arguments: places) func aDoubleClickPlaysThatSong(_ route: Route) async throws {
            let source = Source(content(route))
            let root = RootModel(source: source, initialRoute: route, isDebugPanelVisible: false, defaults: .temporary())
            let page = root.page(for: root.navigation.current)
            let mounted = Mounted(PageStateView(page: page).environment(root).allowsWindowActivationEvents(true), size: CGSize(width: 900, height: 900), isAccessible: true)
            defer { mounted.close() }
            mounted.orderUnseen()
            // Las filas de la prueba anterior son las mismas: que su último clic no cuente.
            DoubleTapDetector.shared = DoubleTapDetector()
            #expect(await mounted.until { mounted.elements.contains { $0.label.hasPrefix("Canción 2") } })
            func row() -> Mounted.Element? { mounted.elements.first { $0.label.hasPrefix("Canción 2") } }

            mounted.click(try #require(row()))
            #expect(await mounted.until { page.selectedTrack == 2 })
            #expect(source.played.isEmpty, "un clic solo la marca")

            // Con el Mac cargado, entre dos clics puede pasar más de lo que dura un doble clic: se repite.
            for _ in 0..<10 where source.played.isEmpty {
                let target = try #require(row())
                mounted.click(target)
                mounted.click(target)
                await mounted.settle()
            }
            #expect(source.played.first?.id == "2" && source.played.first?.route == route)
        }

        /// Con el control que se ve, no con el modelo.
        @Test func theScopeControlChangesWhereItSearches() async throws {
            let source = RecordingSource()
            source.foundInLibrary = LibrarySearchContent(songs: Self.songs)
            source.suggested = [.term(search: "can", display: "canciones")]
            let root = RootModel(source: source, initialRoute: .search, search: source, isDebugPanelVisible: false, defaults: .temporary())
            let page = SearchPage(landing: root.page(for: root.navigation.current), search: root.search).environment(root)
            let mounted = Mounted(page, isAccessible: true)
            defer { mounted.close() }
            await mounted.settle()
            root.search.setText("can")
            #expect(await mounted.until { mounted.element("canciones") != nil })
            #expect(!mounted.elements.contains { $0.label.hasPrefix("Canción 0") })

            let control = try #require(mounted.views(NSSegmentedControl.self).first)
            func choose(_ scope: SearchScope) throws {
                control.selectedSegment = try #require(SearchScope.allCases.firstIndex(of: scope))
                control.sendAction(control.action, to: control.target)
            }
            try choose(.library)
            #expect(await mounted.until { mounted.elements.contains { $0.label.hasPrefix("Canción 0") } })
            #expect(root.search.scope == .library && root.search.text == "can" && mounted.element("canciones") == nil)
            try choose(.appleMusic)
            #expect(await mounted.until { mounted.element("canciones") != nil })
            #expect(root.search.scope == .appleMusic)
        }

        @Test func escapeClosesTheFullScreenLyrics() async throws {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, position: 60, duration: 200))
            player.actions.showLyrics = {}
            // Una ventana con barra de título: el botón que lleva la tecla está en ella.
            let previous = UIAutomation.root
            let mounted = Mounted(RootView(source: Source(.tracks(title: "Canciones", Self.songs)), player: player), size: CGSize(width: 1000, height: 700), styleMask: [.titled, .closable, .fullSizeContentView])
            defer { mounted.close() }
            #expect(await mounted.until { UIAutomation.root != nil && UIAutomation.root?.player === player && UIAutomation.root !== previous })
            let root = try #require(UIAutomation.root)
            let escape = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: mounted.window.windowNumber, context: nil,
                characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
            ))
            root.toggleLyricsFullScreen()
            #expect(root.isLyricsFullScreen)
            // El botón tarda un momento en llegar a la barra. Antes de cerrarla no la tapa ni la cierra otra cosa.
            #expect(await mounted.until {
                if root.isLyricsFullScreen { _ = mounted.window.performKeyEquivalent(with: escape) }
                return !root.isLyricsFullScreen
            })
            await mounted.settle()
            #expect(!root.isLyricsFullScreen && !root.isLyricsVisible)
        }

        /// En una ventana que no se ve no avanza ninguna animación. Se mira la que se pide, de dónde a dónde y en
        /// cuánto tiempo, y así no depende de lo ocupado que esté el Mac.
        @Test func theFillAdvancesWithTheSong() async throws {
            let lyrics = try timedLyrics([("mmmmmmmmmm ", 0..<2000)]), date = Date(timeIntervalSinceReferenceDate: 0)
            func fill(isRunning: Bool, from position: Double) async throws -> (animations: [Animation], lit: Double) {
                let clock = PlaybackClock(position: position, date: date, duration: 200, isRunning: isRunning)
                let follower = LyricsFollower(lyrics: lyrics, clock: clock, now: { date }), seen = Seen()
                follower.update(clock: clock, isVisible: true)
                defer { follower.stop() }
                let view = SungText(part: try #require(lyrics.lines.first).main, follower: follower, line: 0, isBackground: false, size: 40)
                    .font(.system(size: 40, weight: .bold)).padding(10).background(.black)
                    .environment(\.colorScheme, .dark)
                    // Se apunta la animación y se quita: lo que se pinta es adonde llega.
                    .transaction {
                        if let animation = $0.animation { seen.animations.append(animation) }
                        $0.animation = nil
                    }
                let mounted = Mounted(view, size: CGSize(width: 500, height: 80))
                defer { mounted.close() }
                await mounted.settle(10)
                return (seen.animations, try lit(mounted))
            }
            let paused = try await fill(isRunning: false, from: 0.5)
            #expect(paused.animations.isEmpty && (0.1...0.4).contains(paused.lit), "\(paused)")
            let playing = try await fill(isRunning: true, from: 0.5)
            #expect(playing.animations.first == .linear(duration: 1.5), "\(playing.animations)")
            #expect(playing.lit > 0.85, "\(playing.lit)")
        }

        private final class Seen { var animations: [Animation] = [] }

        /// Qué parte del ancho del texto está encendida.
        private func lit(_ mounted: Mounted) throws -> Double {
            let view = try #require(mounted.window.contentView), bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            func columns(above level: CGFloat) -> Int {
                (0..<bitmap.pixelsWide).count { x in
                    stride(from: 0, to: bitmap.pixelsHigh, by: 4).contains { (bitmap.colorAt(x: x, y: $0)?.usingColorSpace(.deviceGray)?.whiteComponent ?? 0) > level }
                }
            }
            return Double(columns(above: 0.6)) / Double(max(1, columns(above: 0.15)))
        }
    }
}
