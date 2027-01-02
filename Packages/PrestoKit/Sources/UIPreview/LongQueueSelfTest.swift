import AppKit
import Metrics
import PrestoUI

/// Queues with more rows than the system's table takes in one go (200): opening one, changing it for another with the panel
/// open, changing the text size, and removing the list halfway through. `PRESTO_SELFTEST_ONLY=queue-long`.
@MainActor
enum LongQueueSelfTest {
    private static var model: PlayerBarModel { PreviewPlayer.shared.model }
    private static func check(_ name: String, _ passed: Bool) { SelfTest.check(name, passed) }
    private static var warnings = 0

    static func run() async {
        print("\nLong queues:")
        warnings = SystemLog.count(of: "reentrant operation")
        await opening()
        await reopening()
        // Only what is worth measuring, in less than two minutes.
        if ProcessInfo.processInfo.environment["PRESTO_QUEUE_MEASURE"] == "1" { return }
        // One round was not enough to see a fill stop halfway.
        for _ in 0..<4 { await changing() }
        await removing()
        PreviewPlayer.shared.fillQueue(8)
        if UIAutomation.isQueueVisible { UIAutomation.toggleQueue() }
        await SelfTest.pause(500)
    }

    /// How many times the system has complained since the last look.
    private static func newWarnings() -> Int {
        let all = SystemLog.count(of: "reentrant operation")
        defer { warnings = all }
        return all - warnings
    }

    private static func queue(_ name: String, history: Int, upcoming: Int) -> QueueDisplay {
        func entries(_ range: Range<Int>) -> [QueueEntry] { range.map { QueueEntry(id: "\(name)-\($0)", title: "Song \($0)", artist: "Somebody") } }
        return QueueDisplay(history: entries(0..<history), current: entries(history..<(history + 1))[0], upcoming: entries((history + 1)..<(history + 1 + upcoming)))
    }

    /// Everything is in the list, and what comes next is at the top.
    private static func isComplete() -> Bool {
        guard let table = SelfTest.tables.last, let clip = table.enclosingScrollView?.contentView else { return false }
        let above = model.queue.history.isEmpty ? 0 : model.queue.history.count + 1
        return table.numberOfRows == above + model.queue.upcoming.count && table.row(at: CGPoint(x: 100, y: clip.bounds.minY + clip.contentInsets.top + 25)) == above
    }

    private static func completes() async -> Bool {
        for _ in 0..<100 {
            if isComplete() { return true }
            await SelfTest.pause(30)
        }
        return false
    }

    private static func state() -> String {
        guard let table = SelfTest.tables.last, let clip = table.enclosingScrollView?.contentView else { return "no list" }
        return "\(table.numberOfRows) rows, row \(table.row(at: CGPoint(x: 100, y: clip.bounds.minY + clip.contentInsets.top + 25))) on top"
    }

    /// The longest the main thread has been busy, and the processor time it has used, for one second.
    private static func cost(of action: () -> Void) async -> (stall: Double, total: Double) {
        let start = threadTime, clock = ContinuousClock()
        var longest = 0.0, last = clock.now
        action()
        let end = last + .seconds(1)
        while last < end {
            await SelfTest.pause(1)
            let now = clock.now
            longest = max(longest, (now - last) / .milliseconds(1))
            last = now
        }
        return (longest, threadTime - start)
    }

    private static func opening() async {
        for (history, upcoming) in [(0, 150), (0, 1000), (100, 1000), (500, 50), (500, 500), (1000, 1000), (0, 5000)] {
            var stalls: [Double] = [], totals: [Double] = [], complete = true
            for round in 0..<5 {
                if UIAutomation.isQueueVisible { UIAutomation.toggleQueue() }
                await SelfTest.pause(400)
                UIAutomation.forgetQueue()
                model.queue = queue("open\(round)", history: history, upcoming: upcoming)
                await SelfTest.pause(400)
                let (stall, total) = await cost { UIAutomation.toggleQueue() }
                stalls.append(stall)
                totals.append(total)
                if await !completes() { complete = false }
            }
            let new = newWarnings()
            print("  \(history) + \(upcoming): longest stall \(format(stalls.sorted()[2])) (worst \(format(stalls.max()!))), main thread \(format(totals.sorted()[2]))")
            check("a queue of \(history) played and \(upcoming) to come opens whole, by what comes next (\(state())) and with no warning (\(new))", complete && new == 0)
        }
    }

    /// The queue changes while the panel is closed but its list is still there, and then the panel opens.
    private static func reopening() async {
        for (history, upcoming) in [(0, 1000), (1000, 1000)] {
            var closed: [Double] = [], stalls: [Double] = [], totals: [Double] = [], paints: [Double] = [], complete = true
            for round in 0..<5 {
                if !UIAutomation.isQueueVisible { UIAutomation.toggleQueue() }
                await SelfTest.pause(400)
                UIAutomation.toggleQueue()
                await SelfTest.pause(600)
                closed.append(await cost { model.queue = queue("reopen\(round)", history: history, upcoming: upcoming) }.total)
                let (stall, total) = await cost { UIAutomation.toggleQueue() }
                stalls.append(stall)
                totals.append(total)
                if let paint = SelfTest.last("queue.paint")?.milliseconds { paints.append(paint) }
                if await !completes() { complete = false }
            }
            let new = newWarnings()
            func middle(_ values: [Double]) -> String { values.isEmpty ? "-" : format(values.sorted()[values.count / 2]) }
            print("  \(history) + \(upcoming), changed while closed: main thread \(middle(closed)) closed; opening it, painted in \(middle(paints)), longest stall \(middle(stalls)) (worst \(format(stalls.max()!))), main thread \(middle(totals))")
            check("a queue of \(history) played and \(upcoming) to come, changed with the panel closed, opens whole (\(state())) and with no warning (\(new))", complete && new == 0)
        }
    }

    private static func changing() async {
        func change(_ name: String, _ action: () -> Void) async {
            let (stall, total) = await cost(of: action)
            let complete = await completes(), new = newWarnings()
            print("  \(name): longest stall \(format(stall)), main thread \(format(total))")
            check("\(name), with the queue open (\(state()), \(new) warnings)", complete && new == 0)
        }
        await change("another queue, nothing played") { model.queue = queue("a", history: 0, upcoming: 1000) }
        await change("and another") { model.queue = queue("b", history: 0, upcoming: 1000) }
        await change("one with songs played") { model.queue = queue("c", history: 300, upcoming: 1000) }
        await change("shuffled") { model.queue = QueueDisplay(history: model.queue.history, current: model.queue.current, upcoming: model.queue.upcoming.shuffled()) }
        await change("from there to one with nothing played") { model.queue = queue("d", history: 0, upcoming: 1000) }
        model.queue = QueueDisplay()
        await SelfTest.pause(400)
        await change("from an empty queue to a long one") { model.queue = queue("e", history: 0, upcoming: 1000) }
        await change("text at 125 %") { UIAutomation.textSize = 125 }
        model.queue = queue("f", history: 300, upcoming: 1000)
        _ = await completes()
        await change("text back at 100 %, with songs played") { UIAutomation.textSize = 100 }
    }

    /// A list completed in steps closed the app when it was removed while a side panel was opening (`fase-9-portada.md`).
    private static func removing() async {
        for round in 0..<12 {
            if UIAutomation.isQueueVisible { UIAutomation.toggleQueue() }
            await SelfTest.pause(350)
            UIAutomation.forgetQueue()
            await SelfTest.pause(100)
            model.queue = queue("remove\(round)", history: round.isMultiple(of: 2) ? 300 : 0, upcoming: 1000)
            UIAutomation.toggleQueue()
            await SelfTest.pause([0, 5, 15, 30, 60, 120][round % 6])
            // Closed, taken away and another panel in its place, all while it is being filled.
            UIAutomation.toggleLyrics()
            UIAutomation.forgetQueue()
            await SelfTest.pause([5, 40][round / 6])
            UIAutomation.toggleQueue()
            await SelfTest.pause(200)
            UIAutomation.toggleQueue()
        }
        if !UIAutomation.isQueueVisible { UIAutomation.toggleQueue() }
        let complete = await completes(), new = newWarnings()
        check("removing it while it fills and another panel opens does no harm (\(state()), \(new) warnings)", complete && new == 0)
    }

    private static var threadTime: Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }
    private static func format(_ milliseconds: Double) -> String { milliseconds.formatted(.number.precision(.fractionLength(1))) + " ms" }
}
