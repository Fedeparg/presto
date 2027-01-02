import AppKit
import Metrics

/// A click whose release says it came before its press. It happens while Presto is busy for a moment, as with the first click after opening it: macOS
/// gives the press the time at which Presto takes it, and the release the time at which it was made.
///
/// AppKit keeps both until the gestures of the row have had their say, and then sends them sorted by time. The release went first and was lost, and the
/// list kept waiting for it, with the row highlighted and the page unopened, until the next click. Seen in the sidebar on macOS 27.
@MainActor
public enum ClickOrder {
    private static var monitor: Any?
    private static var pressed: TimeInterval?

    /// Before the first window, so that it sees each click before anything else does.
    public static func keep() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { inOrder($0) }
    }

    /// The monitors are always called in the main thread.
    nonisolated static func inOrder(_ event: NSEvent) -> NSEvent {
        let (type, time) = (event.type, event.timestamp)
        guard let time = MainActor.assumeIsolated({ timeToMove(type, at: time) }) else { return event }
        return NSEvent.mouseEvent(
            with: type, location: event.locationInWindow, modifierFlags: event.modifierFlags, timestamp: time, windowNumber: event.windowNumber,
            context: nil, eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure
        ) ?? event
    }

    /// When a release has to say it was made. `nil` if it is fine as it is.
    private static func timeToMove(_ type: NSEvent.EventType, at time: TimeInterval) -> TimeInterval? {
        guard type == .leftMouseUp else {
            pressed = time
            return nil
        }
        defer { pressed = nil }
        guard let pressed, time <= pressed else { return nil }
        Metrics.event("click.reordered", "\(Int(((pressed - time) * 1000).rounded())) ms")
        return pressed + 0.001
    }
}
