import AppKit
import PrestoUI
import Updates
import os

/// When to look for a new version, and what to do with it.
///
/// The installed app is only replaced while quitting, and only if the user asked for it: an app that is open still reads
/// texts and images from its folder, and they would be those of another version.
@MainActor
final class UpdateCoordinator {
    enum Key {
        static let automatic = "updates.automatic"
        /// When GitHub was last asked.
        static let lastCheck = "updates.lastCheck"
        /// The version the user does not want to hear about.
        static let skipped = "updates.skipped"
        /// Why the last installation failed, if nobody has been told yet.
        static let failure = "updates.failure"
    }

    /// Long after the first page, and after the library sync that follows it.
    static let launchDelay = Duration.seconds(180)
    static let interval: TimeInterval = 24 * 60 * 60
    /// Without network GitHub has not been asked anything. Waiting a whole day, a laptop that is opened offline would never know.
    static let offlineInterval: TimeInterval = 3 * 60 * 60
    /// How long quitting can be held up. It usually takes well under a second.
    static let quitLimit = Duration.seconds(20)

    let model: UpdateModel
    private let work: UpdateWork?
    private let defaults: UserDefaults
    private let now: () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void
    private let quit: () -> Void
    private let log = Logger(subsystem: "app.presto.Presto", category: "Updates")

    private var found: AvailableUpdate?
    /// Downloaded, checked and accepted.
    private var accepted: (update: AvailableUpdate, zip: URL)?
    private var staged: StagedUpdate?
    private var reopens = false
    private var job: Task<Void, Never>?
    private var timer: Task<Void, Never>?

    /// - Parameter work: nil if this copy cannot update itself.
    init(
        model: UpdateModel, work: UpdateWork?, defaults: UserDefaults = .standard, now: @escaping () -> Date = { .now },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0, tolerance: $0 / 10, clock: .continuous) },
        quit: @escaping () -> Void = { UpdateCoordinator.outsideTheMainQueue { NSApp.terminate(nil) } }
    ) {
        (self.model, self.work, self.defaults, self.now, self.sleep, self.quit) = (model, work, defaults, now, sleep, quit)
        model.actions.check = { [weak self] in self?.check() }
        model.actions.install = { [weak self] in self?.install($0) }
        model.actions.cancel = { [weak self] in self?.cancel() }
        model.actions.skip = { [weak self] in self?.skip() }
        model.automatic?.onChange = { [weak self] _ in self?.schedule(after: .zero) }
    }

    /// Only the published app, with its key, updates itself. Development builds do not even look.
    static func live(folder: URL, environment: [String: String], isPlaying: @escaping @MainActor () -> Bool) -> UpdateCoordinator {
        let app = InstalledApp()
        func coordinator(_ source: UpdateSource, isAutomatic: Bool) -> UpdateCoordinator {
            let canUpdate = app?.canVerifyUpdates == true
            let model = UpdateModel(
                installed: app?.version.description ?? "", automatic: isAutomatic && canUpdate ? SwitchSetting(key: Key.automatic) : nil,
                phase: canUpdate ? .idle : .unavailable(isDevelopment: false), isPlaying: isPlaying
            )
            return UpdateCoordinator(model: model, work: canUpdate ? app.map { .live(app: $0, source: source, folder: folder) } : nil)
        }
#if PRESTO_PUBLICA
        return coordinator(.presto, isAutomatic: true)
#else
        if let port = checkPort(environment) { return coordinator(.local(port: port), isAutomatic: false) }
        return UpdateCoordinator(model: UpdateModel(installed: app?.version.description ?? "", automatic: nil, phase: .unavailable(isDevelopment: true), isPlaying: isPlaying), work: nil)
#endif
    }

#if !PRESTO_PUBLICA
    /// Anything that is not a port asks for the check all the same, and it fails: it must not open the app as if nothing had been said.
    static func checkPort(_ environment: [String: String]) -> UInt16? { environment["PRESTO_UPDATE_CHECK"].flatMap { $0.isEmpty ? nil : UInt16($0) ?? 0 } }

    /// Accepts whatever there is, as if the user had pressed that button, and quits. With `.now` it also opens again.
    func installUnattended(_ moment: UpdateModel.Moment) {
        check()
        Task {
            await job?.value
            install(moment)
            await job?.value
            log.notice("unattended: \(String(describing: self.model.phase), privacy: .public)")
            // Installed with `.now`, it is quitting already.
            if moment == .whenQuitting || accepted == nil { quit() }
        }
    }
#endif

    // MARK: Automatic checks

    /// With the first page already painted. Nothing is done yet: it only leaves a timer.
    func start() {
        guard work != nil, model.automatic != nil else { return }
        schedule(after: Self.launchDelay)
    }

    /// One timer for the whole day. The system can delay it to make it coincide with something else.
    private func schedule(after delay: Duration) {
        timer?.cancel()
        // Once accepted there is nothing to look for.
        guard let automatic = model.automatic, automatic.isOn || defaults.string(forKey: Key.failure) != nil, accepted == nil else { return timer = nil }
        timer = Task(priority: .background) { [weak self, sleep] in
            var delay = delay
            while true {
                guard (try? await sleep(delay)) != nil, let next = await self?.timerFired() else { return }
                delay = next
            }
        }
    }

    /// - Returns: how long until the next one. Nil if there is no next one.
    private func timerFired() async -> Duration? {
        if let failure = defaults.string(forKey: Key.failure), model.phase == .idle {
            defaults.removeObject(forKey: Key.failure)
            model.failedWhileQuitting = true
            model.phase = .failed(failure)
        } else if model.automatic?.isOn == true, remaining() <= 0 {
            await checkQuietly()
        }
        guard !Task.isCancelled, model.automatic?.isOn == true else { return nil }
        // Never less than an hour, whatever the clock of the Mac says.
        return .seconds(max(60 * 60, remaining()))
    }

    private func remaining() -> TimeInterval {
        guard let last = defaults.object(forKey: Key.lastCheck) as? Date else { return 0 }
        let passed = now().timeIntervalSince(last)
        // With the clock set back, the last time would be in the future, and might never be reached.
        return passed < 0 ? 0 : Self.interval - passed
    }

    /// Nothing is being done and there is nothing that the user still has to read. A failure of something they asked for was read when it
    /// happened; one while quitting stays in the sidebar until they look at it, and looking at it asks again.
    private var canCheckQuietly: Bool {
        guard job == nil else { return false }
        return switch model.phase {
        case .idle, .upToDate, .available: true
        case .failed: !model.failedWhileQuitting
        case .checking, .preparing, .ready, .unavailable: false
        }
    }

    /// Only speaks if there is something new. What is already on offer only gives way to a later version.
    private func checkQuietly() async {
        guard let work, canCheckQuietly else { return }
        defaults.set(now(), forKey: Key.lastCheck)
        do {
            guard let update = try await work.check(), update.version.description != defaults.string(forKey: Key.skipped) else { return }
            // Meanwhile the user may have asked too.
            guard !Task.isCancelled, canCheckQuietly else { return }
            if case .available = model.phase, let found, update.version <= found.version { return }
            show(update)
        } catch {
            log.notice("no answer: \(Self.logName(error), privacy: .public) \(String(describing: error), privacy: .private)")
            if error as? UpdateError == .unreachable { defaults.set(now().addingTimeInterval(Self.offlineInterval - Self.interval), forKey: Key.lastCheck) }
        }
    }

    // MARK: What the user asks for

    private func show(_ update: AvailableUpdate) {
        found = update
        model.failedWhileQuitting = false
        model.phase = .available(version(update))
    }

    private func version(_ update: AvailableUpdate) -> UpdateModel.Version {
        .init(number: update.version.description, notes: update.manifest.notes, bytes: update.manifest.length)
    }

    private func check() {
        guard let work else { return }
        begin(.checking) { [self] in
            let update = try await work.check()
            defaults.set(now(), forKey: Key.lastCheck)
            try Task.checkCancellation()
            // Asked for by hand, a skipped version is shown again.
            if let update { show(update) } else { model.phase = .upToDate }
        }
    }

    private func install(_ moment: UpdateModel.Moment) {
        guard let work else { return }
        if accepted != nil {
            guard moment == .now else { return }
            reopens = true
            return quit()
        }
        guard let found, case .available(let version) = model.phase else { return }
        let wasPlaying = model.wouldCutMusic
        begin(.preparing(version, progress: 0)) { [self] in
            try work.checkPlace()
            let zip = try await work.download(found) { progress in
                Task { @MainActor [weak self] in
                    // They arrive one by one and can be late.
                    if case .preparing = self?.model.phase { self?.model.phase = .preparing(version, progress: progress) }
                }
            }
            // A rehearsal: if it cannot be installed, better to know now than after quitting.
            do { work.discard(try await work.stage(zip, found)) } catch {
                // Cancelled, there may be another download on its way to the same folder.
                if !Task.isCancelled { work.forget() }
                throw error
            }
            try Task.checkCancellation()
            accepted = (found, zip)
            timer?.cancel()
            // If Presto never gets to quit normally, the next time it opens it is due again.
            defaults.removeObject(forKey: Key.lastCheck)
            model.phase = .ready(version)
            // Something started to play during the download, and nobody has been told that it would stop.
            guard moment == .now, wasPlaying || !model.wouldCutMusic else { return }
            reopens = true
            quit()
        }
    }

    private func cancel() {
        job?.cancel()
        job = nil
        if accepted != nil {
            accepted = nil
            work?.forget()
            defaults.set(now(), forKey: Key.lastCheck)
            schedule(after: .seconds(Self.interval))
        }
        if model.phase != .upToDate { model.phase = .idle }
    }

    private func skip() {
        guard let found else { return }
        defaults.set(found.version.description, forKey: Key.skipped)
        cancel()
    }

    /// One thing at a time. Whatever it throws ends up in the window.
    private func begin(_ phase: UpdateModel.Phase, _ action: @escaping @MainActor () async throws -> Void) {
        guard job == nil else { return }
        model.failedWhileQuitting = false
        model.phase = phase
        job = Task { [weak self] in
            var failure: (any Error)?
            do { try await action() } catch { failure = error }
            // Cancelled: whoever did it has already left everything in its place, and there may be another one.
            guard let self, !Task.isCancelled else { return }
            job = nil
            if let failure {
                log.error("failed: \(Self.logName(failure), privacy: .public) \(String(describing: failure), privacy: .private)")
                model.phase = .failed(Self.text(failure))
            }
        }
    }

    /// What anyone can read in the system log. Ours are a fixed name with a number or a version at most; those of the system can carry the
    /// path of a file, and with it the name of the user.
    static func logName(_ error: any Error) -> String {
        if let error = error as? UpdateError { return String(describing: error) }
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }

    private static func text(_ error: any Error) -> String { (error as? UpdateError ?? .toolFailed("")).text }

    // MARK: Quitting

    var installsWhenQuitting: Bool { accepted != nil }

    /// Unzips and checks the new version again: days may have passed since the rehearsal. The installed one is not touched.
    func prepareToQuit() async {
        guard let accepted, let work else { return }
        let task = Task { try await work.stage(accepted.zip, accepted.update) }
        let limit = Task { [sleep] in
            try await sleep(Self.quitLimit)
            task.cancel()
        }
        do { staged = try await task.value } catch {
            remember(error)
            work.forget()
        }
        limit.cancel()
    }

    /// The exchange, when nothing else is left to do. If it fails, what was installed stays, and is what opens again.
    func installBeforeExit() {
        guard let work else { return }
        if let staged {
            do {
                try work.swap(staged)
                defaults.set(now(), forKey: Key.lastCheck)
            } catch { remember(error) }
            work.forget()
            work.discard(staged)
        }
        if reopens { try? work.reopen() }
    }

    /// While the app waits for `applicationShouldTerminate`, AppKit holds the thread that asked to quit. If that was a task of the main
    /// actor, no other one can run until it ends, `prepareToQuit` included: Presto would hang.
    static func outsideTheMainQueue(_ action: @escaping @MainActor () -> Void) {
        RunLoop.main.perform { MainActor.assumeIsolated(action) }
    }

    private func remember(_ error: any Error) {
        log.error("not installed: \(Self.logName(error), privacy: .public) \(String(describing: error), privacy: .private)")
        defaults.set(Self.text(error), forKey: Key.failure)
    }
}
