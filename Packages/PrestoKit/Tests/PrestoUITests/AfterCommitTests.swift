import AppKit
import Testing
@testable import PrestoUI

@MainActor
struct AfterCommitTests {
    /// The page has its toolbar changed there: if it came before the frame, the page would wait for it.
    @Test func itRunsOnceTheFrameHasBeenDrawn() async {
        final class Drawn: NSView {
            var isDrawn = false
            override var wantsUpdateLayer: Bool { true }
            override func updateLayer() { isDrawn = true }
        }
        let window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: 50, height: 50), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = Drawn()
        view.wantsLayer = true
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }
        for _ in 0..<5 {
            view.isDrawn = false
            view.needsDisplay = true
            let wasDrawn = await withCheckedContinuation { done in AfterCommit.run { done.resume(returning: view.isDrawn) } }
            #expect(wasDrawn)
        }
    }

    @Test func allOfThemRunOnceAndInOrder() async {
        var order: [Int] = []
        for number in 0..<3 { AfterCommit.run { order.append(number) } }
        #expect(await eventually { order.count == 3 })
        // Past the limit, when it gives up on Core Animation.
        try? await Task.sleep(for: .milliseconds(200))
        #expect(order == [0, 1, 2])
    }

    /// The toolbar comes after the covers that are on the Mac, and does not wait for the ones that are not.
    @Test func theCoversAreWaitedForButNotForLong() async {
        let monitor = PaintMonitor()
        monitor.artworkStarted()
        var isDone = false
        let waiting = Task { await monitor.coversDrawn(limit: .seconds(30)); isDone = true }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!isDone)
        monitor.artworkFinished()
        await waiting.value
        #expect(isDone)
        monitor.artworkStarted()
        await monitor.coversDrawn(limit: .milliseconds(20))
        #expect(monitor.isLoadingArtworks)
    }
}
