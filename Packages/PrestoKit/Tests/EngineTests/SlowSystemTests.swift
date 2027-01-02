import Foundation
import Testing
@testable import Engine
@testable import EngineTestSupport

/// The system takes its time: that may not cost the user any songs.
@MainActor
@Suite("A system that is slow to answer")
struct SlowSystemTests {
    let clock = ManualClock()
    let backend: FakeBackend
    let engine: PlayerEngine

    init() {
        backend = FakeBackend(clock: clock)
        engine = PlayerEngine(backend: backend, clock: clock.engineClock)
    }

    private var queuesSent: Int { backend.log.count { $0.hasPrefix("cola") } }

    // MARK: Showing the queue

    @Test("A queue that takes seconds to show keeps all its songs", arguments: [1500, 2500, 4500], [20, 1500, 9000])
    func slowToShow(delay: Int, load: Int) async {
        (backend.neighborsDelay, backend.loadDelay) = (.milliseconds(load + delay), .milliseconds(load))
        engine.play(tracks("ABCDEFGHIJKL"))
        await clock.advance(by: .seconds(30))
        #expect(engine.queue.text == "|A|BCDEFGHIJKL" && backend.text == "[A]BCDEFGHI", "\(backend.text)")
        #expect(engine.status == .playing && engine.lastError == nil && queuesSent == 1)
    }

    @Test("Not even if it shows some of them first", arguments: [0, 1])
    func slowToShowTheRest(index: Int) async {
        (backend.neighborsDelay, backend.shownAtFirst) = (.milliseconds(4500), 2)
        engine.play(tracks("ABCDEFGH"), startingAt: index)
        await clock.advance(by: .seconds(20))
        #expect(engine.queue.text == (index == 0 ? "|A|BCDEFGH" : "A|B|CDEFGH") && backend.text == (index == 0 ? "[A]BCDEFGH" : "A[B]CDEFGH"))
    }

    @Test("Nor does pausing it while it loads lose any")
    func pausedWhileLoading() async {
        (backend.neighborsDelay, backend.loadDelay) = (.seconds(21), .seconds(20))
        engine.play(tracks("ABCDEFGH"))
        await clock.advance(by: .seconds(1))
        engine.pause()
        await clock.advance(by: .seconds(30))
        #expect(engine.queue.text == "|A|BCDEFGH" && engine.status == .paused && queuesSent == 1)
    }

    @Test("Nor are songs just added lost if they take seconds to show", arguments: [1500, 2500, 4500])
    func slowToShowAdded(delay: Int) async {
        engine.play(tracks("AB"))
        await clock.advance(by: .seconds(5))
        backend.editDelay = .milliseconds(delay)
        engine.append(tracks("CDEF"))
        await clock.advance(by: .seconds(20))
        #expect(engine.queue.text == "|A|BCDEF" && backend.text == "[A]BCDEF")
    }

    /// What it shows then may be the queue from before, or ours without an answer yet.
    @Test("Until the system says that its queue is the one it was given, nothing is taken out")
    func unconfirmed() async {
        (backend.hasConfirmedQueue, backend.unknown) = (false, ["X"])
        engine.play(tracks("AXBC"))
        await clock.advance(by: .seconds(20))
        #expect(engine.queue.text == "|A|XBC")
        backend.hasConfirmedQueue = true
        backend.onChange?()
        await clock.advance(by: .seconds(3))
        #expect(engine.queue.text == "|A|BC" && backend.text == "[A]BC")
    }

    /// Nothing tells these apart from a slow system, so they take longer to go.
    @Test("Songs that Apple does not recognize go even if they are all there was", arguments: ["AX", "AXY"])
    func allRejected(list: String) async {
        backend.unknown = ["X", "Y"]
        engine.play(tracks(list))
        await clock.advance(by: .seconds(8))
        #expect(engine.queue.text == "|A|" && backend.text == "[A]" && engine.status == .playing)
        backend.reachEnd()
        await clock.advance(by: .seconds(1))
        #expect(engine.status == .stopped)
    }
}
