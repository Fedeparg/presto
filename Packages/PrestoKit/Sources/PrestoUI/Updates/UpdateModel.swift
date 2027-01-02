import Foundation
import Observation

/// What the interface knows about updates. It decides nothing: whoever does the work changes `phase` and fills in `actions`.
@MainActor
@Observable
public final class UpdateModel {
    /// A version that can be installed.
    public struct Version: Hashable, Sendable {
        public var number: String
        /// In Markdown.
        public var notes: String
        public var bytes: Int

        public init(number: String, notes: String, bytes: Int) { (self.number, self.notes, self.bytes) = (number, notes, bytes) }
    }

    public enum Moment: Sendable { case whenQuitting, now }

    public enum Phase: Hashable, Sendable {
        case idle, checking, upToDate
        case available(Version)
        case preparing(Version, progress: Double)
        /// Downloaded and checked: it goes in when Presto quits.
        case ready(Version)
        case failed(String)
        /// This copy of the app cannot update itself.
        case unavailable(isDevelopment: Bool)
    }

    public struct Actions {
        public var check: () -> Void = {}
        public var install: (Moment) -> Void = { _ in }
        /// Stops the download, or leaves things as they were if it was ready.
        public var cancel: () -> Void = {}
        public var skip: () -> Void = {}

        public init() {}
    }

    public var phase: Phase
    /// The last attempt failed while quitting, when nobody could see it: it is said the next time.
    public var failedWhileQuitting = false
    public let installed: String
    /// The switch in Settings. Nil if this copy never checks by itself.
    public let automatic: SwitchSetting?
    @ObservationIgnored public var actions = Actions()
    /// Something would be cut off if Presto closed now.
    @ObservationIgnored private let isPlaying: @MainActor () -> Bool

    public init(installed: String, automatic: SwitchSetting?, phase: Phase = .idle, isPlaying: @escaping @MainActor () -> Bool = { false }) {
        (self.installed, self.automatic, self.phase, self.isPlaying) = (installed, automatic, phase, isPlaying)
    }

    /// Reads the player, which is observable: the warning comes and goes with the music.
    public var wouldCutMusic: Bool { isPlaying() }

    /// The line at the bottom of the sidebar. Nil almost always.
    var notice: String? {
        switch phase {
        case .available(let version): L10n.updateAvailable.text(version.number)
        case .ready(let version): L10n.updateReady.text(version.number)
        case .failed: failedWhileQuitting ? L10n.updateFailed.text : nil
        case .idle, .checking, .upToDate, .preparing, .unavailable: nil
        }
    }

    /// “Check for Updates…”. If there is already something to tell, it is not asked again.
    func ask() {
        switch phase {
        case .idle, .upToDate, .failed: actions.check()
        case .checking, .available, .preparing, .ready, .unavailable: break
        }
    }
}
