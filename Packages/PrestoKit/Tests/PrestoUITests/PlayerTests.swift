import AppKit
import Foundation
import SwiftUI
import Testing
@testable import PrestoUI

private func entries(_ range: ClosedRange<Int>) -> [QueueEntry] {
    range.map { QueueEntry(id: "\($0)", title: "Canción \($0)", artist: "A", durationMs: 200_000) }
}

private func ids(_ entries: [QueueEntry]) -> [String] { entries.map(\.id) }

private func playing(_ id: String = "e", tracks: [String] = ["t"], isPlaying: Bool = true, isLoading: Bool = false, isLive: Bool = false) -> NowPlaying {
    NowPlaying(id: id, trackIDs: tracks, title: "T", artist: "A", isPlaying: isPlaying, isLoading: isLoading, position: 10, duration: 200, isLive: isLive)
}

struct QueueDisplayTests {
    private let queue = QueueDisplay(history: entries(1...2), current: entries(3...3)[0], upcoming: entries(4...8))

    /// `#expect` no admite funciones que modifican el valor directamente.
    private func apply(_ queue: inout QueueDisplay, _ change: (inout QueueDisplay) -> Bool) -> Bool { change(&queue) }

    @Test func removes() {
        var queue = queue
        #expect(apply(&queue) { $0.remove("5") })
        #expect(ids(queue.upcoming) == ["4", "6", "7", "8"])
        // Lo que suena y el historial no se quitan.
        let before = queue
        let results = [queue.remove("3"), queue.remove("1"), queue.remove("5")]
        #expect(results == [false, false, false])
        #expect(queue == before)
    }

    @Test(arguments: [
        ("4", "7", ["5", "6", "4", "7", "8"]),
        ("7", "4", ["7", "4", "5", "6", "8"]),
        ("4", nil, ["5", "6", "7", "8", "4"]),
        ("8", "7", ["4", "5", "6", "8", "7"]),
    ] as [(String, String?, [String])])
    func moves(id: String, before target: String?, expected: [String]) {
        var queue = queue
        #expect(apply(&queue) { $0.move(id, before: target) })
        #expect(ids(queue.upcoming) == expected)
    }

    @Test(arguments: [("4", "4"), ("4", "5"), ("8", nil), ("3", "5"), ("nada", nil), ("4", "nada"), ("4", "1")] as [(String, String?)])
    func movesThatChangeNothing(id: String, before target: String?) {
        var changed = queue
        #expect(!apply(&changed) { $0.move(id, before: target) })
        #expect(changed == queue)
    }

    @Test func jumpsForwardAndBack() {
        var queue = queue
        #expect(apply(&queue) { $0.jump(to: "6") })
        #expect(ids(queue.history) == ["1", "2", "3", "4", "5"])
        #expect(queue.current?.id == "6")
        #expect(ids(queue.upcoming) == ["7", "8"])
        #expect(apply(&queue) { $0.jump(to: "2") })
        #expect(ids(queue.history) == ["1"])
        #expect(queue.current?.id == "2")
        #expect(ids(queue.upcoming) == ["3", "4", "5", "6", "7", "8"])
        #expect(!apply(&queue) { $0.jump(to: "2") })
        #expect(!apply(&queue) { $0.jump(to: "nada") })
    }

    @Test func clearsAndInserts() {
        var queue = queue
        #expect(apply(&queue) { $0.clearUpcoming() })
        #expect(!apply(&queue) { $0.clearUpcoming() })
        #expect(queue.current?.id == "3")
        queue.insert(entries(10...10), at: .last)
        queue.insert(entries(11...12), at: .next)
        #expect(ids(queue.upcoming) == ["11", "12", "10"])
        queue.insert(entries(13...14), at: .before("12"))
        #expect(ids(queue.upcoming) == ["11", "13", "14", "12", "10"])
        queue.insert(entries(15...15), at: .before("1"))
        queue.insert(entries(16...16), at: .before("ya no está"))
        #expect(ids(queue.upcoming) == ["15", "11", "13", "14", "12", "10", "16"], "delante de lo ya oído, lo primero; delante de lo que se ha quitado, al final")
    }

    @Test func entriesTakeTheHeaderArtworkOnlyIfTheTrackHasNone() {
        let cover = ArtworkSpec(urlTemplate: "álbum"), own = ArtworkSpec(urlTemplate: "propia")
        #expect(QueueEntry(id: "1", track: TrackRow(id: "t", title: "", artist: ""), artwork: cover).artwork == cover)
        #expect(QueueEntry(id: "1", track: TrackRow(id: "t", title: "", artist: "", artwork: own), artwork: cover).artwork == own)
    }
}

struct PlaybackClockTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1000)
    private func clock(_ position: TimeInterval, duration: TimeInterval? = 200, isRunning: Bool = true) -> PlaybackClock {
        PlaybackClock(position: position, date: start, duration: duration, isRunning: isRunning)
    }

    @Test func staysInsideTheSong() {
        #expect(clock(50).elapsed(at: start.addingTimeInterval(10)) == 60)
        #expect(clock(50).elapsed(at: start.addingTimeInterval(-10)) == 50)
        #expect(clock(190).elapsed(at: start.addingTimeInterval(60)) == 200)
        #expect(clock(-5, isRunning: false).elapsed(at: start) == 0)
        #expect(clock(50, duration: 0).progress(at: start) == 0)
    }

    @Test func doesNotAdvanceWhileLoading() {
        let now = NowPlaying(id: "1", title: "", artist: "", isPlaying: true, isLoading: true, position: 5, positionDate: start, duration: 100)
        #expect(now.elapsed(at: start.addingTimeInterval(30)) == 5)
    }

    @Test func liveStationsHaveNoDuration() {
        #expect(playing(isLive: true).clock.duration == nil)
        #expect(playing(isLive: true).clock.labels(at: start) == nil)
    }

    @Test(arguments: [(0.0, "0:00", "−3:20"), (74.9, "1:14", "−2:06"), (200, "3:20", "−0:00")])
    func labelsAlwaysAddUp(position: TimeInterval, elapsed: String, remaining: String) throws {
        let labels = try #require(clock(position, isRunning: false).labels(at: start))
        #expect(labels.elapsed == elapsed)
        #expect(labels.remaining == remaining)
    }

    @Test func labelsFollowTheDrag() throws {
        let labels = try #require(clock(10).labels(at: start, fraction: 0.5))
        #expect(labels.elapsed == "1:40")
        #expect(labels.remaining == "−1:40")
    }

    @Test func ticksOnTheSecondsOfTheSongAndStopsAtTheEnd() {
        let schedule = PlaybackSchedule(clock: clock(197.4), step: 1, isVisible: true)
        let offsets = Array(schedule.entries(from: start, mode: .normal)).map { ($0.timeIntervalSince(start) * 10).rounded() / 10 }
        #expect(offsets == [0, 0.6, 1.6, 2.6])
    }

    @Test func doesNotTickWhenNothingMoves() {
        func count(_ clock: PlaybackClock, isVisible: Bool = true) -> Int {
            Array(PlaybackSchedule(clock: clock, step: 0.5, isVisible: isVisible).entries(from: start, mode: .normal)).count
        }
        #expect(count(clock(50, isRunning: false)) == 1)
        #expect(count(clock(50), isVisible: false) == 1)
        #expect(count(clock(50, duration: nil)) == 1)
        #expect(count(clock(0)) == 401)
    }
}

@MainActor
struct TrackMarksTests {
    @Test func marksEveryIdentifierOfTheSong() {
        let player = PlayerBarModel(nowPlaying: playing(tracks: ["catálogo", "i.biblioteca"]))
        #expect(player.marks.mark(for: "catálogo") == .playing)
        #expect(player.marks.mark(for: "i.biblioteca") == .playing)
        #expect(player.marks.mark(for: "otra") == nil)
        player.nowPlaying?.isPlaying = false
        #expect(player.marks.mark(for: "catálogo") == .paused)
        player.nowPlaying = nil
        #expect(player.marks.mark(for: "catálogo") == nil)
    }

    @Test func loadingOnlyCountsIfItIsGoingToPlay() {
        #expect(TrackMark(playing(isLoading: true)) == .loading)
        #expect(TrackMark(playing(isPlaying: false, isLoading: true)) == .paused)
    }

    /// Cuántas de las filas observadas se enteran de un cambio.
    private func notified(_ marks: TrackMarks, rows: [String], by change: () -> Void) -> Set<String> {
        let changed = Changed()
        for row in rows {
            withObservationTracking { _ = marks.mark(for: row) } onChange: { MainActor.assumeIsolated { _ = changed.rows.insert(row) } }
        }
        change()
        return changed.rows
    }

    @MainActor private final class Changed { var rows: Set<String> = [] }

    @Test func changingSongOnlyNotifiesTwoRows() {
        let rows = (0..<40).map { "t\($0)" }
        let player = PlayerBarModel(nowPlaying: playing("1", tracks: ["t3"]))
        let changed = notified(player.marks, rows: rows) { player.nowPlaying = playing("2", tracks: ["t4"]) }
        #expect(changed.isSuperset(of: ["t3", "t4"]))
        // Con 512 casillas, que otras compartan una de las dos es raro; que lo hagan muchas, un error.
        #expect(changed.count <= 5)
    }

    @Test func seekingNotifiesNoRow() {
        let player = PlayerBarModel(nowPlaying: playing(), actions: PlayerBarActions(seek: { _ in }))
        #expect(notified(player.marks, rows: ["t"]) { player.seek(to: 0.5) }.isEmpty)
    }
}

@MainActor
@Suite(.alone) struct PlayerBarModelTests {
    private final class Log { var calls: [String] = [] }

    private func player(_ log: Log, isLive: Bool = false) -> PlayerBarModel {
        PlayerBarModel(
            nowPlaying: playing(isLive: isLive), queue: QueueDisplay(upcoming: entries(1...4)), volume: 0.5,
            actions: PlayerBarActions(
                togglePlayPause: { log.calls.append("toggle") }, next: { log.calls.append("next") }, previous: { log.calls.append("previous") },
                seek: { log.calls.append("seek \($0)") }, setVolume: { log.calls.append("volume \($0)") }, playEntry: { log.calls.append("play \($0)") },
                removeEntry: { log.calls.append("remove \($0)") }, moveEntry: { log.calls.append("move \($0) \($1 ?? "end")") }, clearUpcoming: { log.calls.append("clear") }
            )
        )
    }

    @Test func seekingMovesThePositionBeforeTellingTheEngine() {
        let log = Log(), player = player(log)
        player.seek(to: 0.25)
        #expect(player.nowPlaying?.position == 50)
        player.seek(to: 7)
        #expect(player.nowPlaying?.position == 200)
        #expect(log.calls == ["seek 0.25", "seek 1.0"])
    }

    @Test func skippingStaysInsideTheSong() {
        let log = Log(), player = player(log), date = Date.now
        player.nowPlaying?.isPlaying = false
        player.nowPlaying?.position = 100
        player.skip(by: 10, at: date)
        #expect(abs((player.nowPlaying?.position ?? 0) - 110) < 0.001)
        player.skip(by: -500, at: date)
        #expect(player.nowPlaying?.position == 0)
        player.skip(by: 500, at: date)
        #expect(player.nowPlaying?.position == 200)
        let live = self.player(log, isLive: true)
        let calls = log.calls.count
        live.skip(by: 10)
        #expect(!live.canSkip && log.calls.count == calls)
    }

    @Test func withNothingLoadedNoOrderReachesTheEngine() {
        let log = Log(), player = player(log)
        player.actions.toggleShuffle = { log.calls.append("shuffle") }
        player.actions.cycleRepeat = { log.calls.append("repeat") }
        #expect(player.canToggleShuffle && player.canCycleRepeat)
        player.nowPlaying = nil
        #expect(!player.canTogglePlayPause && !player.canGoNext && !player.canGoPrevious && !player.canToggleShuffle && !player.canCycleRepeat)
        player.togglePlayPause()
        player.next()
        player.previous()
        player.toggleShuffle()
        player.cycleRepeat()
        player.seek(to: 0.5)
        #expect(log.calls.isEmpty)
        // El volumen no depende de que haya una canción.
        #expect(player.canChangeVolume)
        player.nowPlaying = playing(isLive: true)
        #expect(player.canTogglePlayPause && !player.canToggleShuffle && !player.canCycleRepeat)
    }

    @Test func theSummaryKnowsIfTheQueueHasAnythingToShow() {
        let player = PlayerBarModel()
        #expect(player.summary == PlayerBarModel.Summary())
        player.queue = QueueDisplay(current: entries(1...1)[0])
        #expect(!player.summary.hasQueue)
        player.queue.insert(entries(2...3), at: .next)
        #expect(player.summary.hasQueue)
        // Cambiar de canción no la olvida.
        player.nowPlaying = playing()
        player.nowPlaying = nil
        #expect(player.summary.hasQueue && !player.summary.hasContent)
        player.queue.clearUpcoming()
        #expect(!player.summary.hasQueue)
        #expect(PlayerBarModel(queue: QueueDisplay(history: entries(1...1))).summary.hasQueue)
    }

    @Test func queueEditsThatLeaveSomethingDoNotNotifyTheBar() {
        let player = player(Log())
        nonisolated(unsafe) var isNotified = false
        withObservationTracking { _ = player.summary } onChange: { isNotified = true }
        player.removeEntry("2")
        player.moveEntry("1", before: nil)
        #expect(!isNotified)
        player.clearUpcoming()
        #expect(isNotified)
    }

    @Test func liveStationsOnlyPlayAndPause() {
        let log = Log(), player = player(log, isLive: true)
        player.seek(to: 0.5)
        player.next()
        player.previous()
        player.togglePlayPause()
        #expect(log.calls == ["toggle"])
    }

    /// La emisora de un artista o de una canción.
    @Test func songStationsSkipAndSeekButDoNotShuffleOrRepeat() {
        let log = Log(), player = player(log)
        player.actions.toggleShuffle = { log.calls.append("shuffle") }
        player.actions.cycleRepeat = { log.calls.append("repeat") }
        player.nowPlaying = NowPlaying(id: "e/1", trackIDs: ["500"], title: "T", artist: "A", isPlaying: true, duration: 200, isStation: true)
        #expect(player.canGoNext && player.canGoPrevious && player.canSkip && player.summary.hasSong && player.summary.mayHaveLyrics)
        #expect(!player.canToggleShuffle && !player.canCycleRepeat)
        // Entre dos canciones, sin saber cuál viene, se puede seguir pasando. No hay canción que marcar.
        player.nowPlaying = NowPlaying(id: "e/", title: "Emisora", artist: "", isPlaying: true, isStation: true, hasSong: false)
        #expect(player.canGoNext && !player.canSkip && !player.summary.mayHaveLyrics && !player.summary.hasSong)
        // Un episodio: se sabe que no es en directo, pero no hay otra a la que pasar.
        player.nowPlaying = NowPlaying(id: "e", trackIDs: ["ra.1"], title: "Emisora", artist: "", isPlaying: true, isStation: true, hasSong: false, hasNeighbors: false)
        #expect(!player.canGoNext && !player.canGoPrevious && !player.canSkip && SongMenuItems.row(player.nowPlaying!, isExplicit: false) == nil)
    }

    @Test func volumeStaysInRangeAndSkipsRepeatedValues() {
        let log = Log(), player = player(log)
        player.changeVolume(steps: 1)
        #expect(player.volume == 0.5625)
        player.setVolume(3)
        player.changeVolume(steps: 1)
        #expect(player.volume == 1)
        #expect(log.calls == ["volume 0.5625", "volume 1.0"])
        player.volume = nil
        player.changeVolume(steps: -1)
        #expect(player.volume == nil)
        #expect(!player.canChangeVolume)
    }

    @Test func queueChangesAreAppliedBeforeTellingTheEngine() {
        let log = Log(), player = player(log)
        player.removeEntry("2")
        player.moveEntry("1", before: nil)
        #expect(ids(player.queue.upcoming) == ["3", "4", "1"])
        // Ni lo que ya no está ni lo que no cambia nada llegan al motor.
        player.removeEntry("2")
        player.moveEntry("1", before: nil)
        player.clearUpcoming()
        player.clearUpcoming()
        #expect(log.calls == ["remove 2", "move 1 end", "clear"])
    }

    @Test func withoutActionsNothingChanges() {
        let player = PlayerBarModel(nowPlaying: playing(), queue: QueueDisplay(upcoming: entries(1...2)), volume: 0.5)
        let before = (player.nowPlaying, player.queue)
        player.togglePlayPause()
        player.seek(to: 0.5)
        player.setVolume(0)
        player.removeEntry("1")
        player.moveEntry("1", before: nil)
        player.clearUpcoming()
        #expect(player.nowPlaying == before.0)
        #expect(player.queue == before.1)
        #expect(player.volume == 0.5)
        #expect(!player.canTogglePlayPause && !player.canGoNext && !player.canGoPrevious)
    }

    @Test func theMenuIsNotToldAboutEverySong() {
        let player = player(Log())
        nonisolated(unsafe) var isNotified = false
        withObservationTracking { _ = player.summary } onChange: { isNotified = true }
        player.nowPlaying = playing("otra", tracks: ["t2"])
        player.nowPlaying?.position = 3
        #expect(!isNotified)
        player.nowPlaying?.isPlaying = false
        #expect(isNotified)
    }

    @Test(arguments: [(0.0, "speaker.slash.fill"), (0.1, "speaker.wave.1.fill"), (0.5, "speaker.wave.2.fill"), (1, "speaker.wave.3.fill")])
    func volumeSymbol(volume: Double, symbol: String) {
        #expect(VolumeControl.symbol(for: volume) == symbol)
        #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil)
    }

    @Test func shortcutsThatATextFieldKeeps() {
        #expect(PlayerKeyGuard.isPlayerShortcut(keyCode: 49, modifiers: []))
        #expect(PlayerKeyGuard.isPlayerShortcut(keyCode: 123, modifiers: [.command, .function, .numericPad]))
        #expect(PlayerKeyGuard.isPlayerShortcut(keyCode: 49, modifiers: .option), "⌥Espacio escribe un espacio de no separación")
        #expect(!PlayerKeyGuard.isPlayerShortcut(keyCode: 49, modifiers: .command))
        #expect(!PlayerKeyGuard.isPlayerShortcut(keyCode: 123, modifiers: []))
        #expect(!PlayerKeyGuard.isPlayerShortcut(keyCode: 123, modifiers: [.command, .shift]))
        #expect(!PlayerKeyGuard.isPlayerShortcut(keyCode: 0, modifiers: []))
    }

    /// ⌘. es cancelar: escribiendo, y con una hoja encima aunque la ventana activa sea la de debajo.
    @Test func commandPeriodCancelsInsteadOfStopping() throws {
        func key(_ text: String, _ modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: 47))
        }
        final class Window: NSWindow {
            var above: NSWindow?
            override var attachedSheet: NSWindow? { above }
        }
        final class Sheet: NSWindow {
            override var isSheet: Bool { true }
        }
        let window = Window(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let period = try key(".", .command)
        #expect(PlayerKeyGuard.cancelling(period, in: window) == nil && PlayerKeyGuard.cancelling(period, in: nil) == nil, "sin nada que cancelar, «Detener»")

        let text = NSTextView(frame: window.contentLayoutRect)
        window.contentView?.addSubview(text)
        window.makeFirstResponder(text)
        #expect(PlayerKeyGuard.cancelling(period, in: window)?.keyCode == 53)
        #expect(try PlayerKeyGuard.cancelling(key(".", []), in: window) == nil && PlayerKeyGuard.cancelling(key("a", .command), in: window) == nil)
        window.makeFirstResponder(nil)

        let sheet = Sheet(contentRect: CGRect(x: 0, y: 0, width: 100, height: 50), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        window.above = sheet
        let cancel = PlayerKeyGuard.cancelling(period, in: window)
        #expect(cancel?.characters == "\u{1b}" && cancel?.windowNumber == sheet.windowNumber && cancel?.modifierFlags.contains(.command) == false)
        #expect(PlayerKeyGuard.cancelling(period, in: sheet) != nil)
        // En un teclado francés el punto se escribe con Mayúsculas, y el menú lo toma igual.
        #expect(try PlayerKeyGuard.cancelling(key(".", [.command, .shift]), in: window) != nil && PlayerKeyGuard.cancelling(key(".", [.command, .option]), in: window) == nil)
    }

    /// Con la ventana principal cerrada siguen los menús y puede haber un diálogo en otra, como el de cerrar sesión en Ajustes.
    @Test func theKeyboardIsWatchedWithTheMainWindowClosed() {
        PlayerKeyGuard.shared.start()
        defer { PlayerKeyGuard.shared.stop() }
        let root = RootModel(source: EmptySource(), initialRoute: .home, player: PlayerBarModel(), isDebugPanelVisible: false, defaults: .temporary())
        root.start()
        root.stop()
        #expect(PlayerKeyGuard.shared.isWatching)
    }

    /// La descripción de un álbum sale en una ventana emergente: también es algo que cancelar.
    @Test func commandPeriodClosesAPopover() async throws {
        let text = Array(repeating: "Un álbum inventado que cuenta una temporada en un pueblo sin mar.", count: 30).joined(separator: " ")
        let page = Mounted(DetailDescription(title: "Disco", text: text).frame(width: 300), size: CGSize(width: 400, height: 300), isAccessible: true)
        let keys = PlayerKeyGuard()
        keys.start()
        defer {
            keys.stop()
            page.close()
            page.window.close()
        }
        page.window.setFrameOrigin(CGPoint(x: -3000, y: -3000))
        page.window.orderBack(nil)
        let period = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: ".", charactersIgnoringModifiers: ".", isARepeat: false, keyCode: 47))
        #expect(!keys.cancel(period, in: page.window), "sin nada abierto, «Detener»")
        await page.settle(20)
        try #require(page.element(L10n.descriptionShowAll.text)).press()
        #expect(await page.until { page.window.childWindows?.isEmpty == false })
        #expect(keys.cancel(period, in: page.window))
        #expect(await page.until { page.window.childWindows?.isEmpty != false })
        #expect(!keys.cancel(period, in: page.window), "cerrada, la tecla vuelve a ser la del menú")
    }

    @Test func onlyAlbumsPlaylistsAndStationsPlayFromTheirCard() {
        func isPlayable(_ route: Route?) -> Bool { MediaCard(id: "1", title: "", route: route).isPlayable }
        #expect(isPlayable(.album(id: "1", library: false)) && isPlayable(.playlist(id: "1", library: true)) && isPlayable(.station(id: "1")))
        #expect(!isPlayable(.artist(id: "1", library: false)) && !isPlayable(nil))
    }
}

struct PlaybackScrubTests {
    @Test func draggingJumpsOnceWhenReleased() {
        var scrub = PlaybackScrub()
        let steps = [scrub.editingChanged(true, in: "a"), scrub.change(to: 0.3, in: "a"), scrub.change(to: 0.6, in: "a")]
        #expect(steps == [nil, nil, nil])
        #expect(scrub.dragged(in: "a") == 0.6)
        let target = scrub.editingChanged(false, in: "a")
        #expect(target == 0.6)
        #expect(scrub == PlaybackScrub())
    }

    @Test func releasingWithoutMovingDoesNotJump() {
        var scrub = PlaybackScrub()
        let steps = [scrub.editingChanged(true, in: "a"), scrub.editingChanged(false, in: "a")]
        #expect(steps == [nil, nil])
    }

    @Test func aChangeWithoutDraggingJumpsAtOnce() {
        var scrub = PlaybackScrub()
        let target = scrub.change(to: 0.4, in: "a")
        #expect(target == 0.4 && scrub.dragged(in: "a") == nil)
    }

    /// La canción se acaba con el botón del ratón pulsado: ni se ve el arrastre ni salta la nueva,
    /// se siga moviendo el ratón o no.
    @Test(arguments: [true, false]) func anotherSongCancelsTheDrag(keepsMoving: Bool) {
        var scrub = PlaybackScrub()
        _ = scrub.editingChanged(true, in: "a")
        _ = scrub.change(to: 0.8, in: "a")
        #expect(scrub.dragged(in: "b") == nil)
        if keepsMoving {
            let move = scrub.change(to: 0.82, in: "b")
            #expect(move == nil && scrub.dragged(in: "b") == nil)
        }
        let target = scrub.editingChanged(false, in: "b")
        #expect(target == nil)
        // El siguiente ya es de la nueva.
        _ = scrub.editingChanged(true, in: "b")
        _ = scrub.change(to: 0.5, in: "b")
        let next = scrub.editingChanged(false, in: "b")
        #expect(next == 0.5)
    }
}

/// El calendario del progreso tiene que acabarse siempre. Si repite una fecha, `TimelineView` no sale
/// nunca de ella y la app se queda parada.
struct PlaybackScheduleEndTests {
    @Test(arguments: [0.5, 1])
    func neverRepeatsADateAtTheEnd(step: TimeInterval) {
        let base = Date(timeIntervalSinceReferenceDate: 820_000_000)
        var stuck = 0
        for index in 0..<4000 {
            // Posiciones, duraciones e instantes cualesquiera, como los que da un reproductor.
            let duration = 120 + Double(index) * 0.0371, position = duration - 1.7 - Double(index % 97) * 0.0113
            let clock = PlaybackClock(position: position, date: base.addingTimeInterval(Double(index) * 0.7313), duration: duration, isRunning: true)
            let dates = Array(PlaybackSchedule(clock: clock, step: step, isVisible: true).entries(from: clock.date, mode: .normal).prefix(20))
            if dates.count == 20 || !zip(dates, dates.dropFirst()).allSatisfy({ $0 < $1 }) { stuck += 1 }
            #expect(dates.last.map { abs(clock.elapsed(at: $0) - duration) < 0.002 } == true)
        }
        #expect(stuck == 0, "se queda parada en \(stuck) de 4000")
    }
}

/// El «…» de la cápsula: qué canción les da a las órdenes de la biblioteca.
@MainActor
struct SongMenuTests {
    @Test func theLibraryCommandsGetTheSongThatIsPlaying() throws {
        let row = try #require(SongMenuItems.row(playing(tracks: ["i.7", "500"]), isExplicit: true))
        #expect(row.id == "i.7" && row.isExplicit && row.durationMs != nil)
        #expect(SongMenuItems.row(playing(isLive: true), isExplicit: false) == nil)
        #expect(SongMenuItems.row(playing(tracks: []), isExplicit: false) == nil)
    }
}

/// Las barras de «sonando»: qué las mueve y cómo cambian de velocidad.
@MainActor
struct EqualizerTests {
    private func bars(_ view: EqualizerView) -> [CALayer] { view.layer?.sublayers ?? [] }

    private func view(_ motions: EqualizerView.Motion...) -> EqualizerView {
        let view = EqualizerView()
        motions.forEach { view.configure(color: .controlAccentColor, motion: $0) }
        return view
    }

    @Test func threeBarsThatFillTheIcon() {
        let bars = bars(view(.still))
        #expect(bars.count == 3)
        #expect(bars.first?.frame.minX == 0 && bars.last?.frame.maxX == EqualizerView.size.width)
        #expect(bars.allSatisfy { $0.frame.minY == 0 && $0.frame.height <= EqualizerView.size.height })
    }

    @Test func eachMotionHasItsAnimations() {
        func keys(_ view: EqualizerView) -> Set<Set<String>> { Set(bars(view).map { Set($0.animationKeys() ?? []) }) }
        #expect(keys(view(.still)) == [[]])
        #expect(keys(view(.pulsing)) == [["pulse"]])
        // Una canción que ya sonaba al aparecer la fila no arranca: ya va lanzada.
        #expect(keys(view(.bouncing)) == [["dance"]])
        #expect(keys(view(.still, .bouncing)) == [["dance", "ramp"]])
        // Al frenar no queda nada que no se acabe.
        #expect(keys(view(.bouncing, .still)) == [["ramp"]])
        #expect(keys(view(.bouncing, .stopped)) == [[]])
    }

    @Test func onlyMovesInFrontAndInSight() {
        func motion(_ mark: TrackMark, isSeen: Bool = true, isFront: Bool = true, reduceMotion: Bool = false) -> EqualizerView.Motion {
            EqualizerIcon.motion(mark, isSeen: isSeen, isFront: isFront, reduceMotion: reduceMotion)
        }
        #expect(motion(.playing) == .bouncing && motion(.loading) == .pulsing && motion(.paused) == .still)
        for mark in [TrackMark.playing, .loading, .paused] {
            #expect(motion(mark, isFront: false) == .still)
            #expect(motion(mark, isSeen: false) == .stopped && motion(mark, isSeen: false, isFront: false) == .stopped)
            #expect(motion(mark, reduceMotion: true) == .stopped)
        }
    }

    /// Se frene cuando se frene: sale de donde estaba, va al reposo sin volver atrás y sin saltos.
    @Test(arguments: (0..<64).map { TimeInterval($0) / 16 })
    func brakesWithoutJumpsNorTurningBack(moment: TimeInterval) {
        var motion = EqualizerMotion()
        motion.appear(at: 0)
        let before = (0..<3).map { motion.height(of: $0, at: moment) }
        motion.brake(at: moment)
        for bar in 0..<3 {
            let path = stride(from: 0, through: 1.2, by: 0.01).map { motion.height(of: bar, at: moment + $0) }
            let rest = EqualizerMotion.heights[bar][0]
            #expect(abs(path[0] - before[bar]) < 0.0001)
            #expect(abs(path[path.count - 1] - rest) < 0.0001)
            let distances = path.map { abs($0 - rest) }
            #expect(zip(distances, distances.dropFirst()).allSatisfy { $0 >= $1 - 0.0001 })
            #expect(zip(path, path.dropFirst()).allSatisfy { abs($0 - $1) < 0.04 })
        }
    }

    /// Arranca parada y acaba a la velocidad de siempre, también si vuelve a mitad de un frenado.
    @Test(arguments: [0, 0.2, 0.5, 0.9, 3])
    func startsSlowlyFromWhereverItIs(brakingFor time: TimeInterval) {
        var motion = EqualizerMotion()
        motion.appear(at: 0)
        motion.brake(at: 0.4)
        let start = 0.4 + time
        let before = (0..<3).map { motion.height(of: $0, at: start) }
        motion.start(at: start)
        for bar in 0..<3 {
            func height(_ seconds: TimeInterval) -> CGFloat { motion.height(of: bar, at: start + seconds) }
            #expect(abs(height(0) - before[bar]) < 0.0001)
            #expect(abs(height(0.02) - height(0)) < 0.002)
            let path = stride(from: 0, through: 3, by: 0.01).map(height)
            #expect(zip(path, path.dropFirst()).allSatisfy { abs($0 - $1) < 0.04 })
            // Pasada la rampa es el mismo ciclo de siempre.
            #expect(abs(height(1.3) - height(1.3 + EqualizerMotion.period(of: bar))) < 0.0001)
        }
    }

    /// Lo que se le da a Core Animation, sin huecos entre la rampa y el movimiento normal.
    @Test func theRampEndsWhereTheDanceGoesOn() throws {
        var now: TimeInterval = 100
        let view = EqualizerView { now }
        view.configure(color: .controlAccentColor, motion: .still)
        now = 101
        view.configure(color: .controlAccentColor, motion: .bouncing)
        for (index, bar) in bars(view).enumerated() {
            let ramp = try #require(bar.animation(forKey: "ramp") as? CAKeyframeAnimation)
            let dance = try #require(bar.animation(forKey: "dance") as? CAKeyframeAnimation)
            #expect(ramp.beginTime == 101 && dance.beginTime == 102 && ramp.duration > 1)
            let last = try #require(ramp.values?.last as? CGFloat), values = try #require(dance.values as? [CGFloat])
            let cycle = (dance.timeOffset + ramp.duration - 1) / dance.duration * 4, step = Int(cycle)
            #expect(abs(last - (values[step] + (values[step + 1] - values[step]) * (cycle - Double(step)))) < 0.0001)
            #expect(ramp.values?.first as? CGFloat == EqualizerMotion.heights[index][0])
        }
    }
}

/// Qué se está mirando de la cola y qué queda arriba cuando cambia.
struct QueueViewportTests {
    private let queue = QueueDisplay(history: entries(1...2), current: entries(3...3)[0], upcoming: entries(4...9))

    private func advanced(_ queue: QueueDisplay) -> QueueDisplay {
        var next = queue
        _ = next.jump(to: queue.upcoming[0].id)
        return next
    }

    @Test(arguments: [(0, 0), (24, 0), (26, 1), (150, 3), (-40, 0)] as [(CGFloat, Int)])
    func theTopRowFollowsTheScroll(offset: CGFloat, row: Int) {
        #expect(QueueViewport(offset: offset).topRow == row)
    }

    @Test func historyIsWhatIsAboveItsTitle() {
        #expect(QueueViewport(offset: 0).isShowingHistory(of: queue))
        #expect(QueueViewport(offset: 50).isShowingHistory(of: queue))
        #expect(!QueueViewport(offset: 100).isShowingHistory(of: queue))
        #expect(!QueueViewport(offset: 0).isShowingHistory(of: QueueDisplay(upcoming: entries(1...3))))
    }

    @Test func advancingLeavesTheNextSongOnTop() {
        // Arriba está la primera de «a continuación» (dos del historial y su título), que pasa a sonar.
        #expect(QueueViewport(offset: 150).anchor(from: queue, to: advanced(queue)) == "5")
        // Sin historial no hay título.
        let fresh = QueueDisplay(current: entries(3...3)[0], upcoming: entries(4...9))
        #expect(QueueViewport().anchor(from: fresh, to: advanced(fresh)) == "5")
    }

    @Test func advancingDoesNotMoveWhatIsBeingRead() {
        #expect(QueueViewport(offset: 250).anchor(from: queue, to: advanced(queue)) == "6")
        #expect(QueueViewport(offset: 0).anchor(from: queue, to: advanced(queue)) == nil)
    }

    /// El título de la reproducción automática ocupa una fila más: lo que se mira debajo no se corre.
    @Test func theAutoplayHeadingCounts() {
        func automatic(_ range: ClosedRange<Int>) -> [QueueEntry] { entries(range).map { var entry = $0; entry.isAutoplay = true; return entry } }
        let queue = QueueDisplay(history: entries(1...2), current: entries(3...3)[0], upcoming: entries(4...5) + automatic(6...9)), lines = QueueLines(queue)
        #expect(lines.map(\.id) == ["4", "5", QueueLines.headingID, "6", "7", "8", "9"])
        #expect([0, 2, 3, 7].map(lines.place) == [0, 2, 2, 6] && lines.places(of: [1, 2, 3]) == [1, 2])
        #expect(QueueViewport(offset: 250).anchor(from: queue, to: advanced(queue)) == QueueLines.headingID)
        #expect(QueueViewport(offset: 300).anchor(from: queue, to: advanced(queue)) == "6")
        // Cuando solo queda eso, se ve desde el título.
        let last = QueueDisplay(history: entries(1...4), current: entries(5...5)[0], upcoming: automatic(6...9))
        #expect(QueueViewport(offset: 250).anchor(from: last, to: advanced(last)) == QueueLines.headingID)
        #expect(QueueLines(self.queue).heading == nil && QueueLines(self.queue).count == 6)
    }

    /// Lo que se añade al final va delante de lo automático, y lo que el usuario deja delante de algo suyo ya no lo es.
    @Test func whatTheUserAddsGoesBeforeAutoplay() {
        var queue = QueueDisplay(upcoming: entries(1...1) + entries(2...3).map { var entry = $0; entry.isAutoplay = true; return entry })
        queue.insert(entries(4...4), at: .last)
        #expect(queue.upcoming.map(\.id) == ["1", "4", "2", "3"] && queue.autoplayCount == 2)
        queue.move("3", before: "4")
        #expect(queue.upcoming.map(\.id) == ["1", "3", "4", "2"] && queue.autoplayCount == 1)
        var cleared = queue
        #expect(cleared.clearUpcoming() && cleared.upcoming.map(\.id) == ["2"] && !cleared.clearUpcoming())
        queue.insert(entries(5...5), at: .bottom)
        #expect(queue.upcoming.last?.id == "5" && queue.autoplayCount == 0)
    }

    @Test func editingWhatComesNextDoesNotScroll() {
        var edited = queue
        _ = edited.remove("5")
        #expect(QueueViewport(offset: 150).anchor(from: queue, to: edited) == nil)
    }

    @Test func theEndOfTheQueueHasNothingToAnchor() {
        let last = QueueDisplay(history: entries(1...2), current: entries(3...3)[0], upcoming: entries(4...4))
        #expect(QueueViewport(offset: 150).anchor(from: last, to: advanced(last)) == nil)
    }
}

/// Lo que piden la lista del sistema y el teclado.
@MainActor
struct QueueEditingTests {
    /// Lo que obliga a rehacer las filas, y lo que solo las mueve.
    @Test func onlyAnotherQueueOrAShuffleIsARearrangement() {
        let old = QueueDisplay(history: entries(1...2), current: entries(3...3)[0], upcoming: entries(4...12))
        func isRearranged(_ change: (inout QueueDisplay) -> Void) -> Bool {
            var new = old
            change(&new)
            return new.isRearrangement(of: old)
        }
        #expect(!isRearranged { _ in })
        #expect(!isRearranged { $0.jump(to: "4") } && !isRearranged { $0.jump(to: "8") } && !isRearranged { $0.jump(to: "1") })
        #expect(!isRearranged { $0.remove("6") } && !isRearranged { $0.clearUpcoming() })
        #expect(!isRearranged { $0.move("12", before: "4") } && !isRearranged { $0.move("4", before: nil) })
        #expect(!isRearranged { $0.insert(entries(20...30), at: .next) })
        #expect(isRearranged { $0 = QueueDisplay(history: $0.history, upcoming: entries(20...30)) })
        #expect(isRearranged { $0 = QueueDisplay(history: $0.history, upcoming: $0.upcoming.reversed()) })

        let player = PlayerBarModel(queue: old)
        player.queue.jump(to: "4")
        #expect(player.queueArrangement == 0)
        player.queue = QueueDisplay(upcoming: entries(40...50))
        #expect(player.queueArrangement == 1)
    }

    /// A long queue with nothing in common with what the list has is filled again little by little; one that moves on is not.
    @Test func onlyALongQueueWithNothingInCommonIsAReplacement() {
        let long = QueueDisplay(history: entries(1...2), upcoming: entries(3...300)), player = PlayerBarModel(queue: QueueDisplay())
        player.queue = long
        #expect(player.queueReplacement == 1)
        player.queue.jump(to: "4")
        player.queue.clearUpcoming()
        player.queue.insert(entries(400...700), at: .next)
        #expect(player.queueReplacement == 1 && player.queueArrangement == 0, "what has played is still there")
        player.queue = QueueDisplay()
        player.queue = QueueDisplay(upcoming: entries(1...50))
        #expect(player.queueReplacement == 1, "it is short")

        #expect(QueueDisplay(upcoming: entries(1...50)).nearby(isComplete: false).upcoming.count == 50)
        let much = QueueDisplay(history: entries(1...300), upcoming: entries(301...900)), nearby = much.nearby(isComplete: false)
        #expect(nearby.history.last == much.history.last && nearby.upcoming.first == much.upcoming.first)
        #expect(nearby.history.count + 1 + nearby.upcoming.count <= 200)
        #expect(much.nearby(isComplete: true).upcoming == much.upcoming)

        // One step less when everything on one side is already in the list.
        func steps(history: Int, upcoming: Int) -> [QueueDisplay.Reach] {
            let queue = QueueDisplay(history: entries(1...1000).suffix(history), upcoming: entries(1001...2000).suffix(upcoming))
            var steps = [queue.reach(after: .nearby)]
            while steps.last != .all, steps.count < 5 { steps.append(queue.reach(after: steps.last!)) }
            return steps
        }
        #expect(steps(history: 0, upcoming: 600) == [.all] && steps(history: 95, upcoming: 600) == [.all] && steps(history: 600, upcoming: 50) == [.all])
        #expect(steps(history: 96, upcoming: 96) == [.upcoming, .all] && much.nearby(isComplete: false).upcoming.count == 95)
    }

    private func makePlayer(_ log: @escaping @MainActor (String) -> Void = { _ in }) -> PlayerBarModel {
        PlayerBarModel(
            queue: QueueDisplay(history: entries(1...2), current: entries(3...3)[0], upcoming: entries(4...8)),
            actions: PlayerBarActions(removeEntry: { log("remove \($0)") }, moveEntry: { log("move \($0) \($1 ?? "-")") })
        )
    }

    @Test func removingSelectsTheNextOne() {
        var log: [String] = []
        let player = makePlayer { log.append($0) }
        #expect(player.removeEntryAndSelectNext("5") == "6")
        #expect(player.removeEntryAndSelectNext("8") == "7")
        #expect(ids(player.queue.upcoming) == ["4", "6", "7"])
        #expect(log == ["remove 5", "remove 8"])
    }

    @Test func removingTheLastOneLeavesNothingSelected() {
        let player = makePlayer()
        player.queue = QueueDisplay(upcoming: entries(4...4))
        #expect(player.removeEntryAndSelectNext("4") == nil)
        #expect(player.queue.upcoming.isEmpty)
    }

    @Test func historyCannotBeRemoved() {
        var log: [String] = []
        let player = makePlayer { log.append($0) }
        #expect(player.removeEntryAndSelectNext("1") == "1")
        #expect(ids(player.queue.history) == ["1", "2"] && log.isEmpty)
    }

    @Test func removesByPosition() {
        let player = makePlayer()
        player.removeUpcoming(at: [0, 2])
        #expect(ids(player.queue.upcoming) == ["5", "7", "8"])
    }

    /// El puesto de destino es el que da la lista: delante de qué fila se suelta, contando la movida.
    @Test(arguments: [
        (0, 2, ["5", "4", "6", "7", "8"], ["move 4 6"]),
        (3, 0, ["7", "4", "5", "6", "8"], ["move 7 4"]),
        (1, 5, ["4", "6", "7", "8", "5"], ["move 5 -"]),
        (1, 1, ["4", "5", "6", "7", "8"], []),
        (1, 2, ["4", "5", "6", "7", "8"], []),
    ] as [(Int, Int, [String], [String])])
    func movesByPosition(from: Int, to: Int, expected: [String], sent: [String]) {
        var log: [String] = []
        let player = makePlayer { log.append($0) }
        player.moveUpcoming(from: [from], to: to)
        #expect(ids(player.queue.upcoming) == expected)
        #expect(log == sent)
    }
}

/// Lo que oye quien usa VoiceOver, y lo que sustituye al ratón.
@MainActor
struct PlayerAccessibilityTests {
    @Test func theSongIsReadInOneGo() {
        #expect(PlayerSpeech.song(title: "T", artist: "A", album: "D") == "T, A, D")
        #expect(PlayerSpeech.song(title: "T", artist: "", album: nil) == "T")
        #expect(PlayerSpeech.song(title: nil) == L10n.notPlaying.text)
    }

    @Test func theStatusSaysWhatTheIconsShow() {
        #expect(PlayerSpeech.status(isPlaying: true, isLoading: false, isLive: false) == L10n.playing.text)
        #expect(PlayerSpeech.status(isPlaying: true, isLoading: true, isLive: false) == L10n.loading.text)
        // En pausa no carga nada, aunque el motor aún lo diga.
        #expect(PlayerSpeech.status(isPlaying: false, isLoading: true, isLive: false) == L10n.paused.text)
        #expect(PlayerSpeech.status(isPlaying: true, isLoading: false, isLive: true).hasPrefix(L10n.playing.text + ", "))
    }

    @Test func togglesSayTheirState() {
        #expect(PlayerSpeech.toggle(true) != PlayerSpeech.toggle(false))
        #expect(Set([.off, .all, .one].map(PlayerSpeech.repeatMode)).count == 3)
    }

    @Test func thePositionHasTimeAndDuration() {
        let clock = PlaybackClock(position: 83, date: .now, duration: 225, isRunning: false)
        func spoken(_ clock: PlaybackClock, _ fraction: Double? = nil) -> String { PlayerPositionFormat().format(clock.spokenPosition(at: clock.date, fraction: fraction)) }
        // En palabras: «1:23» se leería como una hora.
        #expect(spoken(clock) == L10n.positionOf.text(TrackSpeech.spoken(milliseconds: 83_000), TrackSpeech.spoken(milliseconds: 225_000)))
        #expect(spoken(clock, 0) == L10n.positionOf.text(TrackSpeech.spoken(milliseconds: 0), TrackSpeech.spoken(milliseconds: 225_000)))
        #expect(!spoken(clock).contains(":") && spoken(clock, 0).contains("0"))
        #expect(spoken(PlaybackClock(position: 83, date: .now, duration: nil, isRunning: true)).isEmpty)
    }

    /// Segundos y no una parte de la canción, y menos pasos cuanto más larga.
    @Test(arguments: [(30, 5), (240, 5), (301, 10), (900, 15), (1800, 30), (3600, 60), (7200, 60)] as [(TimeInterval, TimeInterval)])
    func aStepIsAFewSeconds(duration: TimeInterval, step: TimeInterval) {
        #expect(PlaybackClock(position: 0, date: .now, duration: duration, isRunning: false).stepLength == step)
        var seeks: [Double] = []
        let player = PlayerBarModel(nowPlaying: NowPlaying(id: "1", title: "", artist: "", isPlaying: false, position: 10, duration: duration), actions: PlayerBarActions(seek: { seeks.append($0) }))
        player.step(by: 1)
        #expect(abs((player.nowPlaying?.position ?? 0) - min(10 + step, duration)) < 0.001)
        player.step(by: -9)
        #expect(player.nowPlaying?.position == 0 && seeks.count == 2)
    }

    @Test func theVolumeIsAPercentage() {
        #expect(PlayerSpeech.volume(0.5) == 0.5.formatted(.percent.locale(L10n.locale)))
        #expect(PlayerSpeech.volume(1.4) == 1.0.formatted(.percent.locale(L10n.locale)))
    }

    @Test func queueEntriesSayIfTheyAreExplicit() {
        let track = QueueEntry(id: "1", track: TrackRow(id: "t", title: "T", artist: "A", isExplicit: true), artwork: nil)
        #expect(PlayerSpeech.entry(track) == "T, \(L10n.explicit.text), A")
        #expect(PlayerSpeech.entry(QueueEntry(id: "1", title: "T", artist: "A")) == "T, A")
        #expect(PlayerSpeech.entry(QueueEntry(id: "1", title: "T", artist: "A", durationMs: 225_000)) == "T, A", "lo que dura va aparte")
    }

    @Test func entriesMoveWithoutDragging() {
        var log: [String] = []
        let player = PlayerBarModel(
            queue: QueueDisplay(history: entries(1...2), current: entries(3...3)[0], upcoming: entries(4...6)),
            actions: PlayerBarActions(moveEntry: { log.append("move \($0) \($1 ?? "-")") })
        )
        #expect(!player.canMoveEntry("4", by: -1) && player.canMoveEntry("4", by: 1))
        #expect(player.canMoveEntry("6", by: -1) && !player.canMoveEntry("6", by: 1))
        #expect(!player.canMoveEntry("1", by: 1))
        player.moveEntry("4", by: 1)
        player.moveEntry("6", by: -1)
        player.moveEntry("6", by: 1)
        player.moveEntry("5", by: -1)
        #expect(ids(player.queue.upcoming) == ["5", "4", "6"])
        #expect(log == ["move 4 6", "move 6 4", "move 6 -"])
    }

    @Test func rowsGrowWithTheText() {
        #expect(QueueViewport(offset: 150, rowHeight: 75).topRow == 2)
    }
}

/// Con «Reducir movimiento» hay fundidos, no desplazamientos; el autotest las quita del todo.
@MainActor
@Suite(.alone)
struct PlayerMotionTests {
    @Test func theSelfTestTurnsThemOff() {
        #expect([PlayerMotion.panel, PlayerMotion.control, PlayerMotion.volume].allSatisfy { $0 != nil })
        UIAutomation.disablesAnimations = true
        defer { UIAutomation.disablesAnimations = false }
        #expect([PlayerMotion.panel, PlayerMotion.control, PlayerMotion.volume].allSatisfy { $0 == nil })
    }

    /// Con «Reducir movimiento», ni la cápsula se aparta ni la cola se desplaza animadas. Lo que solo cambia de opacidad
    /// se sigue animando.
    @Test func reduceMotionOnlyLeavesTheFades() {
        #expect(PlayerMotion.moving(PlayerMotion.panel, reduceMotion: true) == nil)
        #expect(PlayerMotion.moving(PlayerMotion.panel, reduceMotion: false) == PlayerMotion.panel)
    }

    /// Los botones de reproducir solo se mueven si alguien los ha pulsado, y nunca con «Reducir movimiento».
    @Test func onlyThePressedButtonMoves() {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 30, height: 34), styleMask: .borderless, backing: .buffered, defer: true)
        func moves(_ slide: SkipDirection?, from old: String, to new: String, isPressed: Bool, isStill: Bool = false) -> Bool {
            let view = TransportSymbolView()
            window.contentView = view
            view.show(old, size: 16, color: .black, slide: slide, presses: 0, isStill: isStill)
            view.show(new, size: 16, color: .black, slide: slide, presses: isPressed ? 1 : 0, isStill: isStill)
            return view.isMoving
        }
        #expect(moves(nil, from: "play.fill", to: "pause.fill", isPressed: true))
        #expect(!moves(nil, from: "play.fill", to: "pause.fill", isPressed: false))
        #expect(!moves(nil, from: "play.fill", to: "pause.fill", isPressed: true, isStill: true))
        #expect(moves(.forward, from: "forward.fill", to: "forward.fill", isPressed: true))
        #expect(!moves(.forward, from: "forward.fill", to: "forward.fill", isPressed: false))
        #expect(!moves(.forward, from: "forward.fill", to: "forward.fill", isPressed: true, isStill: true))
    }
}

@MainActor
@Suite(.serialized)
struct RootPlayerTests {
    private typealias Source = EmptySource

    @Test func aRowButtonPausesTheSongThatIsPlaying() {
        let source = Source()
        var toggles = 0
        let player = PlayerBarModel(nowPlaying: playing(tracks: ["t1"]), actions: PlayerBarActions(togglePlayPause: { toggles += 1 }))
        let root = RootModel(source: source, initialRoute: .home, player: player, isDebugPanelVisible: false)
        root.playOrPause(TrackRow(id: "t1", title: "", artist: ""), in: .home)
        #expect(toggles == 1 && source.played.isEmpty)
        root.playOrPause(TrackRow(id: "t2", title: "", artist: ""), in: .home)
        root.playOrPause(TrackRow(id: "t3", title: "", artist: "", isPlayable: false), in: .home)
        #expect(toggles == 1 && source.played.map(\.id) == ["t2"])
    }

    @Test func theQueuePanelStaysLoadedForAWhile() {
        let root = RootModel(source: Source(), initialRoute: .home, isDebugPanelVisible: false)
        #expect(!root.queueMount.isLoaded)
        root.toggleQueue()
        #expect(root.isQueueVisible && root.queueMount.phase == .loaded)
        root.toggleQueue()
        #expect(!root.isQueueVisible && root.queueMount.phase == .loaded)
    }

    private func hovering(retention: Duration) -> RootModel {
        let player = PlayerBarModel(nowPlaying: playing(), actions: PlayerBarActions())
        return RootModel(source: Source(), initialRoute: .home, player: player, isDebugPanelVisible: false, queueRetention: retention)
    }

    @Test func restingOnTheQueueButtonLoadsTheQueue() async throws {
        let root = hovering(retention: .seconds(600))
        // De paso, no: lo que iba a crearla se ha cancelado, por mucho que se espere.
        root.queueButtonHovered(true)
        root.queueButtonHovered(false)
        try await Task.sleep(for: .milliseconds(150))
        #expect(!root.queueMount.isLoaded)
        root.queueButtonHovered(true)
        #expect(await eventually { root.queueMount.phase == .loaded })
        #expect(!root.isQueueVisible)
    }

    /// Con un plazo casi nulo: lo que no se tiene que quitar se habría quitado ya, y lo demás no depende de llegar a tiempo.
    @Test func theQueueLoadedByTheMouseGoesAwayUnlessItIsOpened() async throws {
        let root = hovering(retention: .milliseconds(1))
        root.queueButtonHovered(true)
        #expect(await eventually { root.queueMount.phase == .draining })
        // Abierta ya no se quita.
        root.toggleQueue()
        try await Task.sleep(for: .milliseconds(100))
        #expect(root.queueMount.phase == .loaded)
        root.toggleQueue()
        #expect(await eventually { root.queueMount.phase != .loaded })
    }

    // MARK: Escape

    private func window(_ route: Route = .home, canChangeVolume: Bool = true) -> RootModel {
        let actions = canChangeVolume ? PlayerBarActions(setVolume: { _ in }) : PlayerBarActions()
        let player = PlayerBarModel(nowPlaying: playing(), volume: 0.5, actions: actions)
        return RootModel(source: Source(), initialRoute: route, player: player, isDebugPanelVisible: false)
    }

    @Test func escapeWithNothingOpenDoesNothing() {
        let root = window()
        #expect(root.escapeTarget == .nothing)
        root.escape()
        #expect(!root.isQueueVisible && !root.isLyricsVisible && !root.isVolumeExpanded)
    }

    @Test func escapeClosesTheOpenPanel() {
        let root = window()
        root.toggleQueue()
        #expect(root.escapeTarget == .queue)
        root.escape()
        #expect(!root.isQueueVisible)
        root.toggleLyrics()
        #expect(root.escapeTarget == .lyrics)
        root.escape()
        #expect(!root.isLyricsVisible && root.escapeTarget == .nothing)
    }

    /// Los menús siguen la regla de los botones: lo abierto se puede cerrar aunque la música se haya acabado.
    @Test func whatIsOpenCanAlwaysBeClosed() {
        let root = window()
        root.player?.nowPlaying = nil
        #expect(!root.canToggleQueue && !root.canToggleLyrics && !root.canToggleNowPlaying)
        root.player?.nowPlaying = playing()
        #expect(root.canToggleQueue && root.canToggleLyrics && root.canToggleNowPlaying)
        root.toggleQueue()
        root.player?.nowPlaying = nil
        #expect(root.canToggleQueue && !root.canToggleLyrics)
        root.toggleLyrics()
        #expect(root.canToggleLyrics && !root.canToggleQueue)
        root.toggleLyricsFullScreen()
        #expect(root.canToggleNowPlaying && !root.canToggleLyrics, "a pantalla completa solo se sale de ella")
    }

    /// Como la carátula: una canción sin letra, o una emisora, se abre con la cola.
    @Test(arguments: [(nil, false, .lyrics), (true, false, .lyrics), (false, false, .queue), (nil, true, .queue)] as [(Bool?, Bool, FullScreenPanel)])
    func theMenuOpensNowPlayingWithWhatTheSongHas(_ hasLyrics: Bool?, isLive: Bool, _ panel: FullScreenPanel) {
        let root = window()
        root.player?.nowPlaying = NowPlaying(id: "1", title: "Uno", artist: "Alguien", isPlaying: false, isLive: isLive, hasLyrics: hasLyrics)
        #expect(root.canToggleNowPlaying)
        root.toggleNowPlaying()
        #expect(root.isLyricsFullScreen && root.fullScreenPanel == panel)
        root.toggleNowPlaying()
        #expect(!root.isLyricsFullScreen)
    }

    /// Lo que no se sabe se ofrece: se averigua al abrirla.
    @Test func lyricsAreOnlyOfferedWhenTheSongMayHaveThem() {
        let root = window(), player = root.player!
        player.actions.showLyrics = {}
        for (known, isOffered) in [(nil, true), (true, true), (false, false)] as [(Bool?, Bool)] {
            player.nowPlaying?.hasLyrics = known
            #expect(player.canOpenLyrics == isOffered && root.canToggleLyrics == isOffered)
            #expect(MiniPlayerModel(player: player).canShowLyrics == isOffered)
        }
        // Si la siguiente no tiene, la que está abierta se puede cerrar.
        player.nowPlaying?.hasLyrics = nil
        root.toggleLyrics()
        player.nowPlaying?.hasLyrics = false
        #expect(root.canToggleLyrics)
        root.toggleLyrics()
        #expect(!root.canToggleLyrics)
        player.nowPlaying = NowPlaying(id: "ra", title: "Emisora", artist: "", isPlaying: true, isLive: true)
        #expect(!root.canToggleLyrics, "una emisora en directo no tiene letra")
    }

    @Test func escapeClosesTheNewestFirst() {
        let root = window()
        root.toggleQueue()
        root.isVolumeExpanded = true
        root.escape()
        #expect(!root.isVolumeExpanded && root.isQueueVisible)
        root.isVolumeExpanded = true
        // Pasar de la cola a la letra es abrir otro panel: ahora lo último es la letra.
        root.toggleLyrics()
        root.escape()
        #expect(root.isVolumeExpanded && !root.isLyricsVisible)
        root.escape()
        #expect(!root.isVolumeExpanded && root.escapeTarget == .nothing)
    }

    @Test func escapeSkipsAVolumeThatCannotBeSeen() {
        let root = window(canChangeVolume: false)
        root.isVolumeExpanded = true
        #expect(root.escapeTarget == .nothing)
        root.toggleQueue()
        #expect(root.escapeTarget == .queue)
    }

    @Test func escapeClosesFullScreenLyricsFirstAndIsLeftToDialogs() {
        let root = window()
        root.toggleQueue()
        root.toggleLyricsFullScreen()
        #expect(root.escapeTarget == .fullScreenLyrics)
        root.escape()
        #expect(root.isQueueVisible && !root.isLyricsFullScreen)
        root.editing.ask(.newPlaylist(.track(TrackRow(id: "t", title: "", artist: ""), route: .home)))
        #expect(root.escapeTarget == .other)
        root.editing.prompt = nil
        #expect(root.escapeTarget == .queue)
    }

    /// La taparía, y parecería que la orden no hace nada: «Ir al álbum» está en el «…» de la propia letra.
    @Test func goingToAPageClosesTheFullScreenLyrics() {
        let root = window(), album = Route.album(id: "9", library: false)
        let song = LibraryTarget.track(TrackRow(id: "t", title: "", artist: ""), route: .home)
        let orders: [(name: String, route: Route, go: () -> Void)] = [
            ("álbum", album, { root.perform(.goToAlbum(album), on: song) }),
            ("el mismo álbum", album, { root.open(album) }),
            ("atrás", .home, { root.goBack() }),
            ("adelante", album, { root.goForward() }),
            ("sección", .pins, { root.select(section: .pins) }),
            ("Buscar", .search, { root.showSearch() }),
            ("Buscar, ya en ella", .search, { root.showSearch() }),
        ]
        root.toggleLyrics()
        for order in orders {
            root.toggleLyricsFullScreen()
            #expect(root.isLyricsFullScreen)
            order.go()
            #expect(!root.isLyricsFullScreen && root.navigation.current.route == order.route, "\(order.name)")
        }
        #expect(root.isLyricsVisible, "el panel sigue como estaba")
    }

    /// En la pantalla completa de macOS, Escape es la tecla de salir: solo se queda para cerrar algo.
    @Test func escapeLeavesTheSystemFullScreen() {
        let root = window()
        #expect(root.takesEscape)
        root.isWindowFullScreen = true
        #expect(!root.takesEscape)
        root.toggleQueue()
        #expect(root.takesEscape)
        root.escape()
        #expect(!root.isQueueVisible && !root.takesEscape)
        root.isWindowFullScreen = false
        #expect(root.takesEscape)
        // La letra a pantalla completa también se cierra antes de salir de la del sistema.
        root.isWindowFullScreen = true
        root.toggleLyricsFullScreen()
        #expect(root.takesEscape)
        root.escape()
        #expect(!root.isLyricsFullScreen && !root.takesEscape)
    }

    @Test func escapeEmptiesTheSearchBeforeClosingThePanel() {
        let root = window(.search)
        root.toggleQueue()
        root.search.setText("algo")
        root.search.isFieldFocused = true
        #expect(root.escapeTarget == .other)
        root.search.isFieldFocused = false
        #expect(root.escapeTarget == .search)
        root.escape()
        #expect(root.search.text.isEmpty && root.isQueueVisible)
        root.escape()
        #expect(!root.isQueueVisible)
    }

    /// Lo que quedó escrito en Buscar no cuenta si se está en otra página.
    @Test func escapeIgnoresASearchThatIsNotOnScreen() {
        let root = window(.search)
        root.search.setText("algo")
        root.select(section: .home)
        root.toggleQueue()
        root.escape()
        #expect(!root.isQueueVisible && root.search.text == "algo")
    }
}

@Suite("Tarjetas que suenan")
struct PlayableCardTests {
    private let row = TrackRow(id: "1", title: "Canción", artist: "Artista")

    @Test("Una canción o una emisora no tienen página: pulsarlas las reproduce")
    func playsOnClick() {
        #expect(MediaCard(id: "s", title: "Canción", playable: .track(row)).playsOnClick)
        #expect(MediaCard(id: "r", title: "Radio", route: .station(id: "ra.1")).playsOnClick)
        #expect(MediaCard(id: "r", title: "Radio", route: .station(id: "ra.1"), playable: .station(id: "ra.1", isLive: true)).playsOnClick)
        #expect(!MediaCard(id: "a", title: "Álbum", route: .album(id: "1", library: false)).playsOnClick)
        #expect(!MediaCard(id: "x", title: "Suelta").playsOnClick)
    }

    @Test("El botón de reproducir sale en álbumes, playlists, emisoras y canciones")
    func isPlayable() {
        #expect(MediaCard(id: "s", title: "Canción", playable: .track(row)).isPlayable)
        #expect(MediaCard(id: "a", title: "Álbum", route: .album(id: "1", library: false)).isPlayable)
        #expect(MediaCard(id: "p", title: "Playlist", route: .playlist(id: "1", library: true)).isPlayable)
        #expect(MediaCard(id: "r", title: "Radio", route: .station(id: "ra.1")).isPlayable)
        #expect(!MediaCard(id: "ar", title: "Artista", route: .artist(id: "1", library: false)).isPlayable)
        #expect(!MediaCard(id: "x", title: "Suelta").isPlayable)
    }
}
