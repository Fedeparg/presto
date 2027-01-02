import AppKit
import Testing
@testable import PrestoUI

/// AppKit sorts the press and the release by time, and loses a release that comes out first.
@MainActor
@Suite(.serialized) struct ClickOrderTests {
    private func event(_ type: NSEvent.EventType, at time: TimeInterval, clicks: Int = 1) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: CGPoint(x: 12, y: 34), modifierFlags: .command, timestamp: time, windowNumber: 7, context: nil, eventNumber: 5, clickCount: clicks, pressure: 0))
    }

    @Test func aReleaseFromBeforeItsPressGoesAfterIt() throws {
        let press = try event(.leftMouseDown, at: 100), release = try event(.leftMouseUp, at: 99.923, clicks: 2)
        #expect(ClickOrder.inOrder(press) === press)
        let fixed = ClickOrder.inOrder(release)
        #expect(fixed.timestamp > press.timestamp && fixed.timestamp < press.timestamp + 0.01)
        // The rest is the click that was made.
        #expect(fixed.type == .leftMouseUp && fixed.locationInWindow == release.locationInWindow && fixed.windowNumber == 7)
        #expect(fixed.clickCount == 2 && fixed.eventNumber == 5 && fixed.modifierFlags.contains(.command))
    }

    @Test func anyOtherClickIsLeftAlone() throws {
        let press = try event(.leftMouseDown, at: 100), release = try event(.leftMouseUp, at: 100.03)
        #expect(ClickOrder.inOrder(press) === press && ClickOrder.inOrder(release) === release)
        // Without its press, which went somewhere else, there is nothing to compare it with.
        let alone = try event(.leftMouseUp, at: 50)
        #expect(ClickOrder.inOrder(alone) === alone)
    }
}
