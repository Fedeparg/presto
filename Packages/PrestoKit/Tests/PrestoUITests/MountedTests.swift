import Lyrics
import SwiftUI
import Testing
@testable import PrestoUI

/// De una en una: montar vistas ocupa el hilo principal, y otras pruebas miden tiempos en él.
@Suite(.serialized) enum MountedTests {
    @MainActor struct MiniPlayerPanelTests {
        private func player() -> PlayerBarModel {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, position: 60, duration: 200))
            player.actions.showLyrics = {}
            player.queue = QueueDisplay(upcoming: (1...30).map { QueueEntry(id: "e\($0)", title: "Canción \($0)", artist: "Alguien") })
            return player
        }

        @Test func escapeClosesThePanelAndNothingElse() async throws {
            let player = player()
            player.volume = 0.5
            let model = MiniPlayerModel(player: player, isLyricsShownElsewhere: { false })
            let mounted = Mounted(MiniPlayerView(model: model).defaultAppStorage(.temporary()), size: CGSize(width: 300, height: 700))
            defer { mounted.close() }
            let escape = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: mounted.window.windowNumber, context: nil,
                characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
            ))
            for panel in [MiniPlayerPanel.queue, .lyrics] {
                model.toggle(panel)
                #expect(model.panel == panel)
                #expect(await mounted.until { mounted.window.performKeyEquivalent(with: escape) })
                #expect(await mounted.until { model.panel == nil })
            }
            // Con el volumen desplegado, primero él: es lo último que se ha abierto y lo más pequeño.
            model.toggle(.queue)
            model.isVolumeExpanded = true
            #expect(mounted.window.performKeyEquivalent(with: escape))
            #expect(await mounted.until { !model.isVolumeExpanded } && model.panel == .queue)
            #expect(mounted.window.performKeyEquivalent(with: escape))
            #expect(await mounted.until { model.panel == nil })
            #expect(mounted.window.performKeyEquivalent(with: escape), "sin nada abierto también se la queda: si no, el sistema pita")
            #expect(model.panel == nil)
        }

        /// Lo que se deja bajo la última fila para que la barra flotante no la tape. En el minirreproductor no hay barra.
        @Test(arguments: [true, false]) func theQueueOnlyLeavesRoomForABarThatExists(isMini: Bool) async throws {
            let player = player()
            let view = isMini ? AnyView(mini(player, showing: .queue)) : AnyView(QueuePanel(player: player, isVisible: true))
            let mounted = Mounted(view, size: CGSize(width: 300, height: 700))
            defer { mounted.close() }
            #expect(await mounted.until { mounted.views(NSTableView.self).first?.numberOfRows == 30 })
            let list = try #require(mounted.views(NSTableView.self).first?.enclosingScrollView)
            #expect(await mounted.until { list.contentInsets.bottom == (isMini ? 0 : PageLayout.playerClearance) }, "\(list.contentInsets.bottom)")
        }

        /// La barra de título se descontaba dos veces y el panel acababa por debajo de la ventana: la última no se veía.
        @Test(arguments: MiniPlayerPanel.allCases, [CGFloat(600), 700, 800]) func thePanelEndsWhereTheWindowDoes(panel: MiniPlayerPanel, height: CGFloat) async throws {
            let mounted = Mounted(mini(player(), showing: panel), size: CGSize(width: 320, height: height), styleMask: [.titled, .fullSizeContentView])
            defer { mounted.close() }
            #expect(mounted.window.contentLayoutRect.height < height, "tiene barra de título")
            func end() -> CGFloat? { mounted.views(NSScrollView.self).first.map { $0.convert($0.bounds, to: nil).minY } }
            #expect(await mounted.until { end().map { abs($0) < 1 } == true }, "acaba a \(end() ?? .nan) del borde de abajo")
        }

        enum LyricsPlace: CaseIterable { case window, mini, fullScreen }

        @Test(arguments: LyricsPlace.allCases) func neitherDoTheLyrics(place: LyricsPlace) async throws {
            let player = player()
            let root = RootModel(source: EmptySource(), initialRoute: .home, player: player, isDebugPanelVisible: false)
            let view = switch place {
            case .window: AnyView(LyricsContent(player: player, root: root, style: .mini))
            case .mini: AnyView(mini(player, showing: .lyrics))
            case .fullScreen: AnyView(LyricsFullScreen(player: player, root: root))
            }
            player.setLyricsPresented(true)
            let lyrics = try LyricsParser.parse(ttml: Data("<tt xmlns=\"http://www.w3.org/ns/ttml\"><body><div><p>una</p></div></body></tt>".utf8))
            #expect(lyrics.timing == .unsynced)
            player.lyrics.show(.ready(lyrics), for: "1")
            let mounted = Mounted(view, size: CGSize(width: place == .fullScreen ? 1000 : 300, height: 700))
            defer { mounted.close() }
            /// La línea y sus márgenes.
            func height() -> CGFloat? { mounted.views(NSScrollView.self).first?.documentView?.frame.height }
            #expect(await mounted.until { (height() ?? 0) > 0 })
            #expect(place == .window ? height()! > PageLayout.playerClearance + 24 : height()! < 100, "\(height()!)")
        }

        private func mini(_ player: PlayerBarModel, showing panel: MiniPlayerPanel) -> some View {
            let model = MiniPlayerModel(player: player, isLyricsShownElsewhere: { false })
            model.toggle(panel)
            return MiniPlayerView(model: model).defaultAppStorage(.temporary())
        }
    }

    /// Con pocas canciones y una ventana alta, todo cabe a la vez: aun así, el historial tiene que quedar por
    /// encima, fuera de la vista.
    @MainActor struct ShortQueueTests {
        private func entries(_ name: String, _ count: Int) -> [QueueEntry] {
            (0..<count).map { QueueEntry(id: "\(name)\($0)", title: "Canción \($0)", artist: "Alguien") }
        }

        /// Primera entrada pendiente a la vista: 0 es la siguiente. Negativo si es el historial o su título.
        private func top(_ mounted: Mounted, _ player: PlayerBarModel) -> Int? {
            guard let table = mounted.views(NSTableView.self).first, let clip = table.enclosingScrollView?.contentView else { return nil }
            return table.row(at: CGPoint(x: 100, y: clip.bounds.minY + clip.contentInsets.top + 25)) - player.queue.history.count - 1
        }

        @Test(arguments: [(3, 5, 1.0), (12, 1, 1), (3, 5, 2), (40, 60, 1)], [true, false])
        func opensAtWhatComesNext(sizes: (history: Int, upcoming: Int, scale: CGFloat), hasBar: Bool) async throws {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, position: 60, duration: 200))
            player.queue = QueueDisplay(history: entries("h", sizes.history), upcoming: entries("u", sizes.upcoming))
            let mounted = Mounted(
                QueuePanel(player: player, isVisible: true).environment(\.textScale, sizes.scale).environment(\.hasPlayerBar, hasBar),
                size: CGSize(width: 270, height: 826)
            )
            defer { mounted.close() }
            #expect(await mounted.until { top(mounted, player) == 0 }, "\(top(mounted, player) ?? -99)")
            // Y no hay más recorrido del que hace falta, salvo el margen propio de la lista: no se puede dejar en blanco.
            let list = try #require(mounted.views(NSTableView.self).first?.enclosingScrollView)
            if sizes.upcoming < 10 {
                let end = list.documentView!.frame.height + list.contentInsets.bottom - list.contentView.bounds.height
                #expect(abs(end - list.contentView.bounds.minY) <= 10, "\(end), \(list.contentView.bounds.minY)")
            }
            // El historial sigue ahí, subiendo.
            list.contentView.scroll(to: CGPoint(x: 0, y: -list.contentInsets.top))
            #expect(top(mounted, player) == -sizes.history - 1)
        }

        /// La ventana toma de la columna su alto mínimo. El hueco bajo la última fila sale del alto de la lista: si
        /// contara, cada pasada pediría un poco más que la anterior, y AppKit cierra la app.
        @Test(arguments: [1, 2, 5]) func theRoomBelowDoesNotMakeThePanelTaller(upcoming: Int) async throws {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, position: 60, duration: 200))
            player.queue = QueueDisplay(history: entries("h", 12), upcoming: entries("u", upcoming))
            // Como en la ventana, pero preguntando al controlador por el mínimo, que es lo que mira la columna.
            let controller = NSHostingController(rootView: QueuePanel(player: player, isVisible: true))
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 270, height: 826), styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = controller.view
            defer { window.contentView = nil }
            // El hueco se conoce después de colocar la lista por primera vez.
            for _ in 0..<20 {
                controller.view.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(10))
            }
            #expect(controller.view.frame.height == 826)
            let least = controller.sizeThatFits(in: .zero)
            #expect(least.height < 300, "\(least)")
        }

        /// La cola se acorta y, casi a la vez, avanza la canción: la tabla recoloca las filas después del salto y se
        /// quedaba en el título.
        @Test func neverStopsAtTheTitle() async throws {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, position: 60, duration: 200))
            let history = entries("h", 20), long = entries("e", 380)
            let whole = QueueDisplay(history: history, current: long[0], upcoming: Array(long[1...]))
            player.queue = whole
            let mounted = Mounted(QueuePanel(player: player, isVisible: true), size: CGSize(width: 270, height: 826))
            defer { mounted.close() }
            #expect(await mounted.until { top(mounted, player) == 0 })
            var places: [Int?] = []
            /// Dónde se queda: se le da tiempo a llegar y se vuelve a mirar por si luego se mueve.
            func settled() async {
                try? await Task.sleep(for: .milliseconds(300))
                _ = await mounted.until { top(mounted, player) == 0 }
                try? await Task.sleep(for: .milliseconds(100))
                places.append(top(mounted, player))
            }
            for delay in stride(from: 0, to: 60, by: 6) {
                player.queue = QueueDisplay(history: history, current: long[0], upcoming: Array(long[1...5]))
                try? await Task.sleep(for: .milliseconds(delay))
                player.queue = QueueDisplay(history: history + [long[0]], current: long[1], upcoming: Array(long[2...5]))
                // El Mac ocupado: la tabla recoloca las filas tarde.
                if delay % 12 == 0 { usleep(100_000) }
                await settled()
                player.queue = whole
                await settled()
            }
            #expect(places.allSatisfy { $0 == 0 }, "\(places)")
        }

        @Test func staysThereWhenTheSongOrTheWindowChange() async throws {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, position: 60, duration: 200))
            let all = entries("e", 12)
            func advance(to index: Int) { player.queue = QueueDisplay(history: Array(all[..<index]), current: all[index], upcoming: Array(all[(index + 1)...])) }
            advance(to: 3)
            let mounted = Mounted(QueuePanel(player: player, isVisible: true), size: CGSize(width: 270, height: 500))
            defer { mounted.close() }
            #expect(await mounted.until { top(mounted, player) == 0 })
            for index in 4...6 {
                advance(to: index)
                #expect(await mounted.until { mounted.views(NSTableView.self).first?.numberOfRows == 12 && top(mounted, player) == 0 }, "al avanzar a \(index): \(top(mounted, player) ?? -99)")
                // Que no sea un momento de la animación.
                try? await Task.sleep(for: .milliseconds(400))
                #expect(top(mounted, player) == 0)
            }
            mounted.window.setContentSize(CGSize(width: 270, height: 900))
            #expect(await mounted.until { mounted.window.contentView?.frame.height == 900 && top(mounted, player) == 0 }, "al crecer: \(top(mounted, player) ?? -99)")
            advance(to: 7)
            try? await Task.sleep(for: .milliseconds(400))
            #expect(await mounted.until { mounted.views(NSTableView.self).first?.numberOfRows == 12 && top(mounted, player) == 0 }, "al avanzar: \(top(mounted, player) ?? -99)")
            // Quien está mirando el historial no se mueve de ahí.
            let list = try #require(mounted.views(NSTableView.self).first?.enclosingScrollView)
            list.contentView.scroll(to: .zero)
            list.reflectScrolledClipView(list.contentView)
            try? await Task.sleep(for: .milliseconds(200))
            mounted.window.setContentSize(CGSize(width: 270, height: 800))
            #expect(await mounted.until { mounted.window.contentView?.frame.height == 800 })
            try? await Task.sleep(for: .milliseconds(200))
            #expect(list.contentView.bounds.minY == 0, "\(list.contentView.bounds.minY)")
        }
    }

    /// Ha sonado todo: la lista solo tiene historial, y no debe parecer que es lo que viene ahora.
    @MainActor struct FinishedQueueTests {
        private func entries(_ name: String, _ count: Int) -> [QueueEntry] {
            (0..<count).map { QueueEntry(id: "\(name)\($0)", title: "Canción \($0)", artist: "Alguien") }
        }

        private func panel(_ player: PlayerBarModel) -> Mounted {
            Mounted(QueuePanel(player: player, isVisible: true), size: CGSize(width: 270, height: 500), isAccessible: true)
        }

        private func isVisible(row: Int, _ mounted: Mounted) -> Bool {
            guard let table = mounted.views(NSTableView.self).first, let list = table.enclosingScrollView, (0..<table.numberOfRows).contains(row) else { return false }
            var visible = list.contentView.bounds
            visible.origin.y += list.contentInsets.top
            visible.size.height -= list.contentInsets.top + list.contentInsets.bottom
            return visible.insetBy(dx: 0, dy: -1).contains(table.rect(ofRow: row).insetBy(dx: 0, dy: 4))
        }

        private func says(_ text: String, _ mounted: Mounted) -> Bool {
            // La tabla no da sus filas al recorrerla entera: se mira dentro de cada una.
            ([nil] + mounted.views(NSTableRowView.self)).contains { (($0 ?? mounted.window.contentView).map(mounted.elements) ?? []).contains { $0.value == text || $0.label == text } }
        }

        /// Las filas son el historial, el título y el aviso.
        @Test(arguments: [3, 40]) func opensAtTheEndSayingThereIsNothingNext(count: Int) async {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, position: 60, duration: 200))
            player.queue = QueueDisplay(history: entries("h", count), sourceTitle: "Disco")
            let mounted = panel(player)
            defer { mounted.close() }
            #expect(await mounted.until { mounted.views(NSTableView.self).first?.numberOfRows == count + 2 && isVisible(row: count + 1, mounted) })
            #expect(isVisible(row: count - 1, mounted), "también se ve lo último que ha sonado")
            #expect(await mounted.until { says(L10n.queueEmpty.text, mounted) })
            #expect(says(L10n.history.text, mounted), "el título de arriba dice que es el historial")
        }

        @Test func followsWhenTheQueueRunsOutAndWhenItIsFilledAgain() async throws {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, position: 60, duration: 200))
            let all = entries("e", 32)
            player.queue = QueueDisplay(history: Array(all[..<30]), current: all[30], upcoming: [all[31]])
            let mounted = panel(player)
            defer { mounted.close() }
            #expect(await mounted.until { isVisible(row: 31, mounted) && !isVisible(row: 29, mounted) })
            #expect(!says(L10n.queueEmpty.text, mounted))
            // Empieza la última.
            player.queue = QueueDisplay(history: Array(all[..<31]), current: all[31])
            #expect(await mounted.until { mounted.views(NSTableView.self).first?.numberOfRows == 33 && isVisible(row: 32, mounted) })
            // Se añaden muchas: vuelve a empezar por lo siguiente.
            player.queue = QueueDisplay(history: Array(all[..<31]), current: all[31], upcoming: entries("n", 60))
            let table = try #require(mounted.views(NSTableView.self).first)
            func top() -> Int { table.row(at: CGPoint(x: 100, y: table.enclosingScrollView!.contentView.bounds.minY + table.enclosingScrollView!.contentInsets.top + 25)) }
            #expect(await mounted.until { table.numberOfRows == 92 && top() == 32 }, "\(table.numberOfRows), \(top())")
            #expect(!says(L10n.queueEmpty.text, mounted))
            // Se vacía desde más abajo: también se ve que ya no queda nada.
            player.queue = QueueDisplay(history: Array(all[..<31]), current: all[31])
            #expect(await mounted.until { table.numberOfRows == 33 && isVisible(row: 32, mounted) && says(L10n.queueEmpty.text, mounted) })
            player.queue = QueueDisplay(history: Array(all[..<31]), current: all[31], upcoming: entries("n", 60))
            #expect(await mounted.until { table.numberOfRows == 92 && top() == 32 }, "\(table.numberOfRows), \(top())")
            // Quien está mirando el historial no se mueve de ahí.
            table.enclosingScrollView!.contentView.scroll(to: .zero)
            table.enclosingScrollView!.reflectScrolledClipView(table.enclosingScrollView!.contentView)
            try? await Task.sleep(for: .milliseconds(200))
            player.queue = QueueDisplay(history: Array(all[..<31]), current: all[31])
            #expect(await mounted.until { table.numberOfRows == 33 })
            try? await Task.sleep(for: .milliseconds(200))
            #expect(top() == 0, "\(top())")
        }
    }

    /// Con la ventana en su tamaño mínimo y el texto al doble.
    @MainActor struct TightLayoutTests {
        private func player() -> PlayerBarModel {
            let player = PlayerBarModel(nowPlaying: NowPlaying(
                id: "1", title: "Un título que no cabe de ninguna manera en una sola línea", artist: "Alguien con un nombre muy largo", album: "Otro nombre muy largo",
                isPlaying: false, position: 60, duration: 200
            ))
            player.actions.next = {}
            player.actions.clearUpcoming = {}
            player.queue = QueueDisplay(upcoming: [QueueEntry(id: "u", title: "Una", artist: "Alguien")], sourceTitle: "Un disco con un nombre que tampoco cabe")
            return player
        }

        @Test(arguments: [1, 2], [CGSize(width: 760, height: 480), CGSize(width: 1326, height: 826)])
        func fullScreenControlsStayWithinTheArtwork(scale: CGFloat, size: CGSize) async throws {
            let player = player()
            let root = RootModel(source: EmptySource(), initialRoute: .home, player: player, isDebugPanelVisible: false)
            let mounted = Mounted(LyricsFullScreen(player: player, root: root).environment(\.textScale, scale).environment(root), size: size, isAccessible: true)
            defer { mounted.close() }
            let labels = [L10n.shuffle, .previous, .play, .next, .repeatMode].map(\.text)
            func frames(_ labels: [String]) -> [CGRect] { labels.compactMap { label in mounted.element(label)?.frame } }
            #expect(await mounted.until { frames(labels).count == 5 && frames([L10n.playbackPosition.text]).first?.width ?? 0 > 0 })
            // La línea de progreso mide lo que la carátula.
            let column = try #require(frames([L10n.playbackPosition.text]).first).insetBy(dx: -1, dy: 0), buttons = frames(labels)
            #expect(buttons.allSatisfy { $0.minX >= column.minX && $0.maxX <= column.maxX }, "\(buttons) en \(column)")
            #expect(zip(buttons, buttons.dropFirst()).allSatisfy { $0.maxX <= $1.minX + 1 }, "sin pisarse")
            // El título y el artista se leen de una vez, y cada uno ocupa una sola línea.
            let texts = mounted.elements.filter { ($0.label + $0.value).contains("no cabe de ninguna manera") }
            #expect(texts.count == 1 && (texts[0].label + texts[0].value).contains("nombre muy largo") && texts[0].frame.height < 48 * scale, "\(texts.map(\.frame.height))")
        }

        @Test(arguments: [(1, 270), (1.5, 270), (2, 270), (2, 210)]) func theQueueTitleIsNotCut(scale: CGFloat, width: CGFloat) async throws {
            let player = player()
            let mounted = Mounted(QueuePanel(player: player, isVisible: true).environment(\.textScale, scale), size: CGSize(width: width, height: 480), isAccessible: true)
            defer { mounted.close() }
            func title() -> CGRect? { mounted.elements.first { $0.role == "AXHeading" && $0.label == L10n.queue.text }?.frame }
            func button() -> CGRect? { mounted.element(L10n.clearQueue.text)?.frame }
            guard await mounted.until({ title() != nil && button() != nil }), let title = title(), let button = button() else {
                Issue.record("no se encuentran: \(mounted.elements.map { [$0.role, $0.label, $0.value] })")
                return
            }
            let whole = NSAttributedString(string: L10n.queue.text, attributes: [.font: NSFont.systemFont(ofSize: 15 * scale, weight: .semibold)]).size().width
            #expect(title.width >= whole - 2, "\(title), \(whole)")
            #expect(title.maxX <= button.minX || title.minY >= button.maxY, "sin pisarse")
            #expect((button.minX > title.maxX) == (width == 270), "al lado mientras quepa: \(title), \(button)")
        }
    }

    @MainActor struct SongMenuButtonTests {
        /// Al pulsar una tarjeta se ve su título antes de saber qué canciones trae: aún no hay nada que ofrecer.
        @Test func isOffWhileACardLoads() async {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "card:1", title: "Disco", artist: "Alguien", isPlaying: true, isLoading: true))
            let root = RootModel(source: EmptySource(), initialRoute: .home, player: player, isDebugPanelVisible: false)
            let mounted = Mounted(PlayerBarView(player: player, root: root).environment(root), size: CGSize(width: 700, height: 60), isAccessible: true)
            defer { mounted.close() }
            func isEnabled() -> Bool? { mounted.elements.first { $0.role == "AXMenuButton" }?.isEnabled }
            #expect(await mounted.until { isEnabled() != nil })
            #expect(isEnabled() == false)
            player.nowPlaying = NowPlaying(id: "e1", trackIDs: ["500"], title: "Uno", artist: "Alguien", isPlaying: true, duration: 200)
            #expect(await mounted.until { isEnabled() == true }, "ya se sabe qué canción es")
            player.nowPlaying = nil
            #expect(await mounted.until { isEnabled() == nil }, "sin canción no está")
        }
    }

    /// Las tres posiciones que hay se tienen que oír y ajustar igual.
    @MainActor struct PlaybackPositionAccessibilityTests {
        enum Place: CaseIterable { case bar, mini, fullScreen, video }

        @Test(arguments: Place.allCases) func isSpokenAndAdjustedTheSameEverywhere(place: Place) async throws {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, position: 60, duration: 200))
            player.actions.seek = { _ in }
            let root = RootModel(source: EmptySource(), initialRoute: .home, player: player, isDebugPanelVisible: false)
            let defaults = UserDefaults.temporary()
            defaults.set(true, forKey: MiniPlayerSettings.hidesArtworkKey)
            let video = VideoPlayerModel()
            video.present(VideoItem(id: "v", title: "Uno", artist: "Alguien"), volume: 1)
            video.update(phase: .paused, position: 60, duration: 200)
            var position: Double? { place == .video ? video.position : player.nowPlaying?.position }
            let view = switch place {
            case .bar: AnyView(PlayerBarView(player: player, root: root))
            case .mini: AnyView(MiniPlayerView(model: MiniPlayerModel(player: player, isLyricsShownElsewhere: { false })))
            case .fullScreen: AnyView(LyricsFullScreen(player: player, root: root))
            case .video: AnyView(VideoControls(video: video, isScrubbing: .constant(false)))
            }
            let mounted = Mounted(view.environment(root).defaultAppStorage(defaults), size: CGSize(width: 1000, height: 700), isAccessible: true)
            defer { mounted.close() }
            func slider() -> Mounted.Element? { mounted.element(L10n.playbackPosition.text) }
            #expect(await mounted.until { slider() != nil })
            #expect(slider()?.value == PlayerSpeech.position(elapsed: 60, duration: 200))
            try #require(slider()).increment()
            #expect(position == 65, "de cinco en cinco segundos")
            try #require(slider()).decrement()
            #expect(position == 60)
        }
    }
}
