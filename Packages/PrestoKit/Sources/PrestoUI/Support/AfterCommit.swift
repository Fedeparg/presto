import QuartzCore

/// Runs something once the frame in progress has been handed to the system: the nearest to "it is on the screen" that can be known from the
/// app, short of the refresh of the display.
///
/// Core Animation says when. The end of the turn of the main run loop does not: on macOS 27 AppKit may commit in a later one, and then what was
/// meant to wait for the page, such as its toolbar (some 100 ms), was done first and the page waited for it.
@MainActor
enum AfterCommit {
    /// Core Animation also waits for the animations that began in the same frame, and something else may take the place of the block.
    private static let limit = Duration.milliseconds(100)

    static func run(_ action: @escaping @MainActor () -> Void) {
        let once = Once(action)
        let others = CATransaction.completionBlock()
        CATransaction.setCompletionBlock {
            others?()
            MainActor.assumeIsolated { once.run() }
        }
        Task {
            try? await Task.sleep(for: limit)
            once.run()
        }
    }

    @MainActor
    private final class Once {
        private var action: (@MainActor () -> Void)?
        init(_ action: @escaping @MainActor () -> Void) { self.action = action }
        func run() {
            let action = action
            self.action = nil
            action?()
        }
    }
}
