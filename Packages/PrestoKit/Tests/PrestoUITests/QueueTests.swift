import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

private func entries(_ name: String, _ count: Int) -> [QueueEntry] {
    (0..<count).map { QueueEntry(id: "\(name)\($0)", title: "Canción \(name)\($0)", artist: "Alguien", album: "Disco", durationMs: 187_000) }
}

@Suite("Lo que se dice de la cola")
struct QueueSpeechTests {
    /// «3:07» se lee como una hora, y lo ya oído solo se distinguía por el tono.
    @Test func durationsAreWordsAndTheHistorySaysSo() {
        let speech = QueueEntrySpeech()
        #expect(speech.format(.init(durationMs: 187_000)) == TrackSpeech.spoken(milliseconds: 187_000))
        #expect(!speech.format(.init(durationMs: 187_000)).contains(":"))
        #expect(speech.format(.init(durationMs: 187_000, isPast: true)) == "\(TrackSpeech.spoken(milliseconds: 187_000)), \(L10n.alreadyPlayed.text)")
        #expect(speech.format(.init()) == "" && speech.format(.init(isPast: true)) == L10n.alreadyPlayed.text)
    }

    /// Lo que ya no está en la fila, o sale cortado.
    @Test func theHelpHasEverything() {
        #expect(PlayerSpeech.help(entries("u", 1)[0]) == "Canción u0\nAlguien — Disco\n3:07")
        #expect(PlayerSpeech.help(QueueEntry(id: "1", title: "T", artist: "A")) == "T\nA")
    }
}

/// El tamaño del minirreproductor. Las preferencias de mentira no avisan al cambiar: se cambian unas por otras.
@MainActor @Observable
private final class MiniSettings {
    var hidesArtwork = false

    var defaults: UserDefaults {
        let defaults = UserDefaults.temporary()
        defaults.set(hidesArtwork, forKey: MiniPlayerSettings.hidesArtworkKey)
        return defaults
    }
}

private struct MiniWithSettings: View {
    let model: MiniPlayerModel
    let settings: MiniSettings

    var body: some View { MiniPlayerView(model: model).defaultAppStorage(settings.defaults) }
}

@MainActor @Observable
private final class TextSize { var scale: CGFloat = 1 }

private struct SizedPanel: View {
    let player: PlayerBarModel
    let size: TextSize

    var body: some View { QueuePanel(player: player, isVisible: true).environment(\.textScale, size.scale) }
}

extension MountedTests {
    @MainActor struct QueuePanelTests {
        private func player(history: Int = 0, upcoming: Int = 6) -> PlayerBarModel {
            let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, position: 60, duration: 200))
            player.queue = QueueDisplay(history: entries("h", history), upcoming: entries("u", upcoming), sourceTitle: "Disco")
            return player
        }

        private func panel(_ player: PlayerBarModel, isAccessible: Bool = false) -> Mounted {
            Mounted(QueuePanel(player: player, isVisible: true), size: CGSize(width: 270, height: 500), isAccessible: isAccessible)
        }

        /// La tabla no da sus filas al recorrerla entera: se mira dentro de cada una.
        private func rows(_ mounted: Mounted) -> [Mounted.Element] { mounted.views(NSTableRowView.self).flatMap(mounted.elements) }

        enum LongChange: CaseIterable { case none, another, shuffled, fromNothing, textSize, textSizeWithHistory }

        /// With more than 200 rows at once the system's table calls itself, and it warns that this will close the app one day.
        @Test("A long queue goes into the list little by little, and ends up whole and by what comes next", arguments: LongChange.allCases)
        func longQueue(change: LongChange) async {
            let player = player(history: 0, upcoming: 0), size = TextSize()
            func put(_ name: String, history: Int) {
                player.queue = QueueDisplay(history: entries("\(name)h", history), upcoming: entries("\(name)u", 600), sourceTitle: "Disco")
            }
            if change != .fromNothing { put("a", history: change == .textSize ? 0 : 300) }
            var counts: [Int] = []
            let mounted = Mounted(SizedPanel(player: player, size: size), size: CGSize(width: 270, height: 500))
            defer { mounted.close() }
            func table() -> NSTableView? { mounted.views(NSTableView.self).first }
            let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { _, _ in
                MainActor.assumeIsolated { if let rows = table()?.numberOfRows, rows != counts.last { counts.append(rows) } }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            defer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
            func isWhole() -> Bool {
                guard let table = table(), let clip = table.enclosingScrollView?.contentView else { return false }
                let above = player.queue.history.isEmpty ? 0 : player.queue.history.count + 1
                return table.numberOfRows == above + max(1, player.queue.upcoming.count)
                    && table.row(at: CGPoint(x: 100, y: clip.bounds.minY + clip.contentInsets.top + 25)) == above
            }
            #expect(await mounted.until { isWhole() }, "\(counts)")
            await mounted.settle()
            if change != .none { counts = [] }
            switch change {
            case .none: break
            case .another: put("b", history: 250)
            case .shuffled: player.queue = QueueDisplay(history: player.queue.history, upcoming: player.queue.upcoming.reversed())
            case .fromNothing: put("b", history: 0)
            case .textSize, .textSizeWithHistory: size.scale = 1.25
            }
            await mounted.settle()
            #expect(await mounted.until { isWhole() }, "\(counts)")
            #expect(counts.first { $0 > 1 }.map { $0 <= 200 } == true, "\(counts)")
            // What comes next goes in before what has played: both at once give the warning too. Each step waits for the list to have
            // the one before, so none goes by unseen.
            let history = player.queue.history.count
            if history > 0 { #expect(counts.contains(QueueDisplay.listLimit / 2 + 1 + player.queue.upcoming.count), "\(counts)") }
        }

        @Test func whatHasPlayedSaysSo() async {
            let mounted = panel(player(history: 2, upcoming: 2), isAccessible: true)
            defer { mounted.close() }
            func value(_ id: String) -> String? { rows(mounted).first { $0.label.hasPrefix("Canción \(id),") }?.value }
            #expect(await mounted.until { value("u0") == TrackSpeech.spoken(milliseconds: 187_000) }, "\(value("u0") ?? "no está")")
            // El historial está más arriba.
            let list = mounted.views(NSTableView.self).first?.enclosingScrollView
            list?.contentView.scroll(to: .zero)
            #expect(await mounted.until { value("h1")?.hasSuffix(L10n.alreadyPlayed.text) == true }, "\(value("h1") ?? "no está")")
        }

        @Test func autoplayIsASwitchAtTheTop() async throws {
            let player = player()
            player.actions.toggleAutoplay = { player.isAutoplayOn.toggle() }
            player.actions.clearUpcoming = {}
            let mounted = panel(player, isAccessible: true)
            defer { mounted.close() }
            func button() -> Mounted.Element? { mounted.element(L10n.autoplay.text) }
            #expect(await mounted.until { button() != nil && mounted.element(L10n.clearQueue.text) != nil })
            let frame = try #require(button()?.frame), clear = try #require(mounted.element(L10n.clearQueue.text)?.frame)
            // Coordenadas de la pantalla: hacia arriba.
            #expect(frame.width > 230 && frame.minY > clear.maxY, "\(frame), \(clear)")
            let off = button()?.value
            button()?.press()
            #expect(await mounted.until { player.isAutoplayOn && button()?.value != off })
        }

        /// Con una cola larga solo se crean las filas a la vista, también al llegar lo que se añade solo.
        @Test(arguments: [false, true]) func longQueuesOnlyBuildWhatIsSeen(isGrowing: Bool) async {
            let all = entries("u", 2_000), added = entries("a", 10).map { var entry = $0; entry.isAutoplay = true; return entry }
            let player = player(history: 3, upcoming: isGrowing ? 2_000 : 2)
            let mounted = panel(player)
            defer { mounted.close() }
            func count() -> Int? { mounted.views(NSTableView.self).first?.numberOfRows }
            #expect(await mounted.until { count() == (isGrowing ? 2_004 : 6) })
            await mounted.settle()
            BodyCount.reset()
            player.queue = QueueDisplay(history: entries("h", 3), upcoming: all + added, sourceTitle: "Disco")
            #expect(await mounted.until { count() == 2_015 })
            await mounted.settle()
            #expect(BodyCount.counts["QueueRow", default: 0] < 100, "\(BodyCount.counts)")
        }

        /// Lo que se añade solo lleva su título delante, en la misma lista.
        @Test func autoplayHasItsOwnHeading() async throws {
            let player = player(history: 3, upcoming: 2)
            let mounted = panel(player, isAccessible: true)
            defer { mounted.close() }
            func count() -> Int? { mounted.views(NSTableView.self).first?.numberOfRows }
            func heading() -> Mounted.Element? { rows(mounted).first { $0.label.hasPrefix(L10n.autoplay.text) } }
            #expect(await mounted.until { count() == 6 } && heading() == nil)
            func added(_ count: Int) -> [QueueEntry] { entries("a", count).map { var entry = $0; entry.isAutoplay = true; return entry } }
            player.queue = QueueDisplay(history: entries("h", 3), upcoming: entries("u", 2) + added(10), sourceTitle: "Disco")
            #expect(await mounted.until { count() == 17 && heading() != nil })
            // Sin nada del usuario, el título queda arriba, a la vista.
            player.queue = QueueDisplay(history: entries("h", 5), upcoming: added(30))
            #expect(await mounted.until { count() == 37 && heading() != nil })
            player.queue = QueueDisplay(history: entries("h", 5), upcoming: entries("u", 2))
            #expect(await mounted.until { count() == 8 && heading() == nil })
        }

        /// El «…» es un dibujo hasta que hace falta el menú. Que no se note el cambio.
        @Test func theRowLooksTheSameWithAndWithoutItsMenu() async throws {
            let entry = entries("u", 1)[0], player = player(history: 0, upcoming: 1), hands = CardHands { false }
            func mount(_ hands: CardHands) -> Mounted { Mounted(QueueRow(entry: entry, isPast: false, player: player, hands: hands), size: CGSize(width: 260, height: 50)) }
            let waiting = mount(hands), ready = mount(CardHands { true })
            defer { for mounted in [waiting, ready] { mounted.close() } }
            func picture(_ mounted: Mounted) throws -> Data? {
                let view = try #require(mounted.window.contentView), bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                return bitmap.tiffRepresentation
            }
            #expect(await waiting.until { hands.count == 1 })
            await ready.settle()
            #expect(try picture(waiting) == picture(ready))
            // Con el teclado, el menú ya está.
            let drawn = waiting.views(NSView.self).count
            hands.useKeyboard()
            #expect(await waiting.until { hands.count == 0 && waiting.views(NSView.self).count == ready.views(NSView.self).count })
            #expect(ready.views(NSView.self).count > drawn)
            #expect(try picture(waiting) == picture(ready))
        }

        // MARK: Quitarla

        /// La lista se desmonta sin filas. Se guarda la tabla para mirar cómo estaba al quitarla.
        @Test func theListIsEmptiedBeforeItGoes() async throws {
            let player = player(history: 5, upcoming: 30)
            let root = RootModel(source: RecordingSource(), initialRoute: .home, player: player, isDebugPanelVisible: false, defaults: .temporary(), queueRetention: .milliseconds(20))
            let mounted = Mounted(QueuePanelOverlay(player: player, root: root), size: CGSize(width: 270, height: 500))
            defer { mounted.close() }
            root.toggleQueue()
            #expect(await mounted.until { mounted.views(NSTableView.self).first?.numberOfRows == 36 })
            let table = try #require(mounted.views(NSTableView.self).first)
            root.toggleQueue()
            #expect(await mounted.until { !root.queueMount.isLoaded && table.window == nil })
            #expect(table.numberOfRows == 0)
        }

        @Test func openingItAgainKeepsIt() async {
            let mount = QueueMount()
            mount.unload()
            #expect(mount.phase == .none, "no hay nada que quitar")
            mount.load()
            mount.unload()
            #expect(mount.phase == .draining)
            mount.load()
            try? await Task.sleep(for: .milliseconds(50))
            #expect(mount.phase == .loaded)
        }

        @Test func theMiniPlayerEmptiesItToo() async throws {
            let player = player(history: 5, upcoming: 30)
            let model = MiniPlayerModel(player: player)
            let mounted = Mounted(MiniPlayerView(model: model), size: CGSize(width: 300, height: 620))
            defer { mounted.close() }
            model.toggle(.queue)
            #expect(await mounted.until { mounted.views(NSTableView.self).first?.numberOfRows == 36 })
            let table = try #require(mounted.views(NSTableView.self).first)
            model.toggle(.queue)
            #expect(model.panel == nil && model.shownPanel == .queue)
            #expect(await mounted.until { model.shownPanel == nil && table.window == nil })
            #expect(table.numberOfRows == 0)
        }

        /// Cambiar de tamaño con la cola abierta no la rehace: la tabla vieja se iba con todas sus filas, y con ella la
        /// posición y lo elegido.
        @Test func hidingTheArtworkKeepsTheList() async throws {
            let settings = MiniSettings()
            let model = MiniPlayerModel(player: player(history: 5, upcoming: 30))
            let mounted = Mounted(MiniWithSettings(model: model, settings: settings), size: CGSize(width: 300, height: 620))
            defer { mounted.close() }
            model.toggle(.queue)
            #expect(await mounted.until { mounted.views(NSTableView.self).first?.numberOfRows == 36 })
            let table = try #require(mounted.views(NSTableView.self).first)
            table.selectRowIndexes([8], byExtendingSelection: false)
            await mounted.settle()
            for hides in [true, false] {
                let height = table.enclosingScrollView?.frame.height
                settings.hidesArtwork = hides
                #expect(await mounted.until { table.enclosingScrollView?.frame.height != height }, "no ha cambiado de tamaño")
                await mounted.settle()
                #expect(mounted.views(NSTableView.self).first === table && table.window != nil && table.numberOfRows == 36 && table.selectedRow == 8)
            }
        }

        // MARK: Teclado

        private func press(_ code: UInt16, _ character: Int, _ modifiers: NSEvent.ModifierFlags, in mounted: Mounted) {
            let text = String(UnicodeScalar(UInt32(character))!)
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers.union([.numericPad, .function]), timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: mounted.window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code
            ) else { return }
            mounted.window.sendEvent(event)
        }

        @Test func optionAndTheArrowsMoveTheChosenOne() async throws {
            let player = player()
            var log: [String] = []
            player.actions.moveEntry = { log.append("\($0) \($1 ?? "-")") }
            let mounted = panel(player)
            defer { mounted.close() }
            #expect(await mounted.until { mounted.views(NSTableView.self).first?.numberOfRows == 6 })
            let table = try #require(mounted.views(NSTableView.self).first)
            mounted.window.makeFirstResponder(table)
            table.selectRowIndexes([1], byExtendingSelection: false)
            await mounted.settle()
            func order() -> [String] { player.queue.upcoming.map(\.id) }
            press(125, NSDownArrowFunctionKey, .option, in: mounted)
            #expect(await mounted.until { order() == ["u0", "u2", "u1", "u3", "u4", "u5"] }, "\(order())")
            await mounted.settle()
            for _ in 0..<3 {
                press(126, NSUpArrowFunctionKey, .option, in: mounted)
                await mounted.settle()
            }
            #expect(await mounted.until { order() == ["u1", "u0", "u2", "u3", "u4", "u5"] }, "\(order())")
            #expect(log == ["u1 u3", "u1 u2", "u1 u0"], "arriba del todo ya no hay adónde")
            #expect(await mounted.until { table.selectedRow == 0 }, "sigue elegida: \(table.selectedRow)")
            // Sin ⌥ se elige otra.
            press(125, NSDownArrowFunctionKey, [], in: mounted)
            #expect(await mounted.until { table.selectedRow == 1 } && log.count == 3)
        }
    }
}
