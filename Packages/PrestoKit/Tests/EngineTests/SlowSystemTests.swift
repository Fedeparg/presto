import Foundation
import Testing
@testable import Engine
@testable import EngineTestSupport

/// The system takes its time, or never answers: neither may cost the user songs or music.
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

    // MARK: Loading

    /// A load that never answers, as far as anybody is going to wait.
    private func neverAnswers() { (backend.loadDelay, backend.ignoresCancellation) = (.seconds(86_400), true) }

    @Test("A slow load is never cut off", arguments: [14, 45, 110])
    func slowLoad(seconds: Int) async {
        backend.loadDelay = .seconds(seconds)
        engine.play(tracks("AB"))
        await clock.advance(by: .seconds(2 * seconds + 3))
        #expect(engine.status == .playing && backend.isPlaying && engine.failureCount == 0 && queuesSent == 1, "\(backend.log)")
    }

    @Test("A load that never answers is asked for once more, and it plays from where it was going to")
    func askedAgain() async {
        neverAnswers()
        engine.play(tracks("AB"))
        await clock.advance(by: .seconds(5))
        engine.seek(to: 60)
        backend.loadDelay = .milliseconds(20)
        await clock.advance(by: .seconds(100))
        #expect(engine.status == .loading && queuesSent == 1)
        await clock.advance(by: .seconds(20))
        #expect(engine.status == .playing && backend.isPlaying && engine.failureCount == 0 && queuesSent == 2)
        #expect((60...80).contains(engine.position), "\(engine.position)")
    }

    @Test("If the second one does not answer either, it says so and stops waiting")
    func givesUp() async {
        neverAnswers()
        engine.play(tracks("AB"))
        await clock.advance(by: .seconds(300))
        #expect(engine.lastError == .serviceInterrupted && engine.status == .paused && !engine.hasPendingOrder && queuesSent == 2)
        (backend.loadDelay, backend.ignoresCancellation) = (.milliseconds(20), false)
        engine.resume()
        await clock.advance(by: .seconds(3))
        #expect(engine.status == .playing && backend.isPlaying)
    }

    @Test("Paused while loading something that never answers, it can be resumed later")
    func pausedForGood() async {
        neverAnswers()
        engine.play(tracks("AB"))
        await clock.advance(by: .seconds(1))
        engine.pause()
        await clock.advance(by: .seconds(150))
        #expect(engine.status == .paused && engine.lastError == nil && !backend.isPlaying)
        (backend.loadDelay, backend.ignoresCancellation) = (.milliseconds(20), false)
        engine.resume()
        await clock.advance(by: .seconds(3))
        #expect(engine.status == .playing && backend.isPlaying)
    }

    /// The music may be heard all the same: only the news that it has loaded is missing.
    @Test("If it plays without ever saying that it has loaded, it goes on playing")
    func playsWithoutAnswering() async {
        let service = FakeService(clock: clock), engine = PlayerEngine(backend: service, clock: clock.engineClock)
        service.prepareReturnTime = .seconds(86_400)
        engine.play(tracks("AB"))
        await clock.advance(by: .seconds(130))
        #expect(engine.status == .playing && engine.failureCount == 0 && !engine.hasPendingOrder)
        #expect(service.heard == ["A"] && service.elapsed > 120 && service.log.count { $0.hasPrefix("cola") } == 1, "\(service.log)")
        #expect(service.hangs.isEmpty && service.aborts.isEmpty)
    }

    @Test("The song made ready under the pointer does not block the next one for ever")
    func preparedForGood() async {
        neverAnswers()
        engine.prepare(track("A"))
        await clock.advance(by: .seconds(125))
        (backend.loadDelay, backend.ignoresCancellation) = (.milliseconds(20), false)
        engine.prepare(track("B"))
        await clock.advance(by: .seconds(2))
        #expect(backend.text == "[B]" && engine.lastError == nil)
    }
}
