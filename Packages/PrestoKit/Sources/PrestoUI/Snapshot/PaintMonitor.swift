import Foundation

/// Sabe qué se ha pintado y si quedan carátulas por llegar. Lo usa la captura de
/// ventana para no hacer la foto antes de tiempo.
@MainActor
final class PaintMonitor {
    static let shared = PaintMonitor()

    enum Phase: Int, Comparable {
        case nothing, skeleton, content
        static func < (a: Phase, b: Phase) -> Bool { a.rawValue < b.rawValue }
    }

    private(set) var phase = Phase.nothing
    private var artworksLoading = 0
    var isLoadingArtworks: Bool { artworksLoading > 0 }
    private var lastActivity = ContinuousClock.now

    func painted(_ phase: Phase) {
        self.phase = phase
        lastActivity = .now
    }

    func artworkStarted() {
        artworksLoading += 1
        lastActivity = .now
    }

    func artworkFinished() {
        artworksLoading -= 1
        lastActivity = .now
    }

    /// Waits for the covers of a page that has just been drawn: those on this Mac take one or two frames. Those still to be downloaded are not waited for.
    func coversDrawn(limit: Duration = .milliseconds(100)) async {
        let end = ContinuousClock.now + limit
        // They are asked for once the page is drawn.
        repeat { try? await Task.sleep(for: .milliseconds(8)) } while isLoadingArtworks && .now < end
        await withCheckedContinuation { drawn in AfterCommit.run { drawn.resume() } }
    }

    /// Espera a que se haya pintado al menos `phase` y a que lleve `quiet` sin actividad.
    /// Devuelve `false` si vence el plazo.
    func waitUntilSettled(_ phase: Phase, quiet: Duration, timeout: Duration) async -> Bool {
        let start = ContinuousClock.now
        while start.duration(to: .now) < timeout {
            if self.phase >= phase, phase == .skeleton || artworksLoading == 0, lastActivity.duration(to: .now) >= quiet { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }
}
