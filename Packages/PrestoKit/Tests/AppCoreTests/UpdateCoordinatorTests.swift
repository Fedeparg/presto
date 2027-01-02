import CryptoKit
import Foundation
import PreferencesTestSupport
import Synchronization
import Testing
@testable import AppCore
@testable import PrestoUI
@testable import Updates

/// An updater that touches nothing and writes down what it is asked.
private final class FakeUpdater: Sendable {
    struct State {
        var calls: [String] = []
        var checks: [Result<AvailableUpdate?, UpdateError>] = []
        var placeError, downloadError, stageError, swapError: UpdateError?
    }

    let state = Mutex(State())
    let holdsChecks = Mutex(false), holdsDownloads = Mutex(false)
    var calls: [String] { state.withLock { $0.calls } }

    private func note(_ call: String, _ error: (State) -> UpdateError? = { _ in nil }) throws {
        if let error = state.withLock({ state in
            state.calls.append(call)
            return error(state)
        }) { throw error }
    }

    var work: UpdateWork {
        UpdateWork(
            checkPlace: { try self.note("place") { $0.placeError } },
            check: {
                try self.note("check")
                while self.holdsChecks.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(2)) }
                return try self.state.withLock { $0.checks.count > 1 ? $0.checks.removeFirst() : $0.checks[0] }.get()
            },
            download: { _, progress in
                progress(0.5)
                try self.note("download") { $0.downloadError }
                while self.holdsDownloads.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(2)) }
                return URL(filePath: "/nowhere/Presto.zip")
            },
            stage: { _, update in
                try self.note("stage") { $0.stageError }
                return StagedUpdate(app: URL(filePath: "/nowhere/new/Presto.app"), folder: URL(filePath: "/nowhere"), version: update.version)
            },
            swap: { _ in try self.note("swap") { $0.swapError } },
            discard: { _ in try? self.note("discard") },
            reopen: { try self.note("reopen") },
            forget: { try? self.note("forget") }
        )
    }
}

/// A clock that only moves when the test says so.
private final class TestTimer: Sendable {
    private let state = Mutex<(asked: [Duration], waiting: [CheckedContinuation<Void, any Error>])>(([], []))
    var asked: [Duration] { state.withLock { $0.asked } }
    var isWaiting: Bool { state.withLock { !$0.waiting.isEmpty } }

    func sleep(_ duration: Duration) async throws {
        try await withCheckedThrowingContinuation { continuation in
            state.withLock {
                $0.asked.append(duration)
                $0.waiting.append(continuation)
            }
        }
    }

    func fire() {
        let waiting = state.withLock { state in
            defer { state.waiting = [] }
            return state.waiting
        }
        waiting.forEach { $0.resume() }
    }
}

@MainActor
private final class Rig {
    let updater = FakeUpdater(), timer = TestTimer()
    private let name = ScratchPreferences.name()
    let defaults: UserDefaults
    let model: UpdateModel
    let coordinator: UpdateCoordinator
    var date = Date(timeIntervalSince1970: 1_800_000_000)
    var isPlaying = false
    var quits = 0

    /// - Parameter previous: the preferences of the last time the app was open.
    init(_ answers: Result<AvailableUpdate?, UpdateError>..., previous: [String: Any] = [:]) {
        defaults = UserDefaults(suiteName: name)!
        for (key, value) in previous { defaults.set(value, forKey: key) }
        updater.state.withLock { $0.checks = answers }
        weak var rig: Rig?
        model = UpdateModel(installed: "0.1.0", automatic: SwitchSetting(key: UpdateCoordinator.Key.automatic, defaults: defaults), isPlaying: { rig?.isPlaying == true })
        coordinator = UpdateCoordinator(
            model: model, work: updater.work, defaults: defaults, now: { rig?.date ?? .now }, sleep: { [timer] in try await timer.sleep($0) }, quit: { rig?.quits += 1 }
        )
        rig = self
    }

    func until(_ condition: () -> Bool) async -> Bool {
        // The timer has background priority: with the Mac busy it can take many seconds to get its turn.
        for _ in 0..<60_000 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return condition()
    }

    /// Lets the timer go off and waits until the next one is set.
    func fire() async {
        _ = await until { timer.isWaiting }
        let asked = timer.asked.count
        timer.fire()
        _ = await until { timer.asked.count > asked }
    }

    func check() async {
        model.ask()
        _ = await until { model.phase != .checking }
    }

    func install(_ moment: UpdateModel.Moment) async {
        model.actions.install(moment)
        _ = await until { if case .preparing = model.phase { false } else { true } }
    }

    /// Like the app delegate.
    func quit() async {
        if coordinator.installsWhenQuitting { await coordinator.prepareToQuit() }
        coordinator.installBeforeExit()
    }
}

private func update(_ version: String) -> AvailableUpdate {
    AvailableUpdate(
        manifest: UpdateManifest(bundleIdentifier: "app.presto.Presto", version: version, minimumSystemVersion: "26.0", archive: "Presto-\(version).zip", length: 8_000_000, sha256: "", notes: "- Something"),
        version: AppVersion(version)!, tag: "v\(version)"
    )
}

@MainActor
@Suite("When updates are looked for and installed")
struct UpdateCoordinatorTests {
    @Test func openingTheAppAsksNothingUntilMuchLater() async {
        let rig = Rig(.success(nil))
        rig.coordinator.start()
        #expect(await rig.until { rig.timer.asked == [UpdateCoordinator.launchDelay] })
        #expect(rig.updater.calls.isEmpty && rig.model.phase == .idle)
        #expect(UpdateCoordinator.launchDelay >= .seconds(60))
        await rig.fire()
        #expect(rig.updater.calls == ["check"])
        #expect(rig.timer.asked.last == .seconds(UpdateCoordinator.interval))
        #expect(rig.model.phase == .idle && rig.model.notice == nil, "nothing new, nothing said")
    }

    @Test func openedManyTimesADayItAsksOnce() async {
        let rig = Rig(.success(nil), previous: [UpdateCoordinator.Key.lastCheck: Date(timeIntervalSince1970: 1_800_000_000 - 3600)])
        rig.coordinator.start()
        await rig.fire()
        #expect(rig.updater.calls.isEmpty)
        #expect(rig.timer.asked.last == .seconds(23 * 3600))
        rig.date += 23 * 3600
        await rig.fire()
        #expect(rig.updater.calls == ["check"])
    }

    @Test func aFailureIsSilentAndOnlyWithoutNetworkIsItTriedBeforeADay() async {
        let rig = Rig(.failure(.unreachable), .failure(.rateLimited(until: nil)))
        rig.coordinator.start()
        await rig.fire()
        #expect(rig.model.phase == .idle)
        #expect(rig.timer.asked.last == .seconds(UpdateCoordinator.offlineInterval))
        rig.date += UpdateCoordinator.offlineInterval
        await rig.fire()
        #expect(rig.updater.calls == ["check", "check"])
        #expect(rig.model.phase == .idle && rig.timer.asked.last == .seconds(UpdateCoordinator.interval))
    }

    @Test func aClockSetBackDoesNotStopTheChecks() async {
        let rig = Rig(.success(nil), previous: [UpdateCoordinator.Key.lastCheck: Date(timeIntervalSince1970: 1_900_000_000)])
        rig.coordinator.start()
        await rig.fire()
        #expect(rig.updater.calls == ["check"])
    }

    @Test func switchedOffNothingIsAskedUntilTheUserDoes() async {
        let rig = Rig(.success(update("0.2.0")), previous: [UpdateCoordinator.Key.automatic: false])
        rig.coordinator.start()
        #expect(rig.timer.asked.isEmpty && rig.updater.calls.isEmpty)
        await rig.check()
        #expect(rig.model.phase == .available(.init(number: "0.2.0", notes: "- Something", bytes: 8_000_000)))
    }

    @Test func aNewVersionIsOnlyNoticed() async {
        let rig = Rig(.success(update("0.2.0")))
        rig.coordinator.start()
        await rig.fire()
        #expect(rig.model.notice == L10n.updateAvailable.text("0.2.0"))
        #expect(rig.updater.calls == ["check"], "nothing is downloaded without asking")
        #expect(!rig.coordinator.installsWhenQuitting)
        await rig.quit()
        #expect(!rig.updater.calls.contains("swap"))
    }

    @Test func aSkippedVersionIsNotAnnouncedAgainButTheNextOneIs() async {
        let rig = Rig(.success(update("0.2.0")), .success(update("0.2.0")), .success(update("0.3.0")))
        rig.coordinator.start()
        await rig.fire()
        rig.model.actions.skip()
        #expect(rig.model.notice == nil)
        rig.date += UpdateCoordinator.interval
        await rig.fire()
        #expect(rig.updater.calls.count { $0 == "check" } == 2 && rig.model.notice == nil)
        rig.date += UpdateCoordinator.interval
        await rig.fire()
        #expect(rig.model.notice == L10n.updateAvailable.text("0.3.0"))
    }

    /// The app is left open for weeks: one check by hand without Wi-Fi must not be the last one.
    @Test(arguments: [true, false]) func afterAFailureItGoesOnLooking(whileDownloading: Bool) async {
        let rig = whileDownloading ? Rig(.success(update("0.2.0")), .success(nil), .success(update("0.2.0"))) : Rig(.failure(.unreachable), .success(nil), .success(update("0.2.0")))
        rig.updater.state.withLock { $0.downloadError = .unreachable }
        rig.coordinator.start()
        await rig.check()
        if whileDownloading { await rig.install(.whenQuitting) }
        let failed = UpdateModel.Phase.failed(UpdateError.unreachable.text)
        #expect(rig.model.phase == failed)
        rig.date += UpdateCoordinator.interval
        await rig.fire()
        #expect(rig.updater.calls.count { $0 == "check" } == 2 && rig.model.phase == failed, "with nothing new, what is written stays")
        rig.date += UpdateCoordinator.interval
        await rig.fire()
        #expect(rig.model.notice == L10n.updateAvailable.text("0.2.0"))
    }

    /// 0.2.1 may have been withdrawn because of an error.
    @Test func anOfferOnlyGivesWayToALaterVersion() async {
        let rig = Rig(.success(update("0.2.1")), .success(update("0.2.0")), .failure(.unreachable), .success(nil), .success(update("0.2.2")))
        rig.coordinator.start()
        await rig.fire()
        for checks in 2...4 {
            rig.date += UpdateCoordinator.interval
            await rig.fire()
            #expect(rig.updater.calls.count { $0 == "check" } == checks && rig.model.notice == L10n.updateAvailable.text("0.2.1"))
        }
        rig.date += UpdateCoordinator.interval
        await rig.fire()
        #expect(rig.model.notice == L10n.updateAvailable.text("0.2.2"))
        // And it is the one that is installed.
        await rig.install(.whenQuitting)
        #expect(rig.model.notice == L10n.updateReady.text("0.2.2"))
    }

    /// The timer goes off while it is downloading, and the answer to a check that had started before arrives in the middle.
    @Test(arguments: [true, false]) func whatIsBeingInstalledIsNotReplaced(checkStartedBefore: Bool) async {
        let rig = Rig(.success(update("0.2.1")), .success(update("0.2.2")))
        rig.coordinator.start()
        await rig.fire()
        rig.date += UpdateCoordinator.interval
        if checkStartedBefore {
            rig.updater.holdsChecks.withLock { $0 = true }
            rig.timer.fire()
            #expect(await rig.until { rig.updater.calls.count { $0 == "check" } == 2 })
        }
        rig.updater.holdsDownloads.withLock { $0 = true }
        rig.model.actions.install(.whenQuitting)
        #expect(await rig.until { rig.updater.calls.contains("download") })
        if checkStartedBefore {
            let asked = rig.timer.asked.count
            rig.updater.holdsChecks.withLock { $0 = false }
            #expect(await rig.until { rig.timer.asked.count > asked })
        } else {
            await rig.fire()
            #expect(rig.updater.calls.count { $0 == "check" } == 1)
        }
        guard case .preparing(let version, _) = rig.model.phase else { return #expect(Bool(false), "\(rig.model.phase)") }
        #expect(version.number == "0.2.1")
        rig.updater.holdsDownloads.withLock { $0 = false }
        #expect(await rig.until { rig.coordinator.installsWhenQuitting })
        #expect(rig.model.notice == L10n.updateReady.text("0.2.1"))
    }

    /// What could not be installed is not kept: the next attempt downloads it again.
    @Test func whatIsRejectedIsDeleted() async {
        let rig = Rig(.success(update("0.2.0")))
        rig.updater.state.withLock { $0.stageError = .badContents }
        await rig.check()
        await rig.install(.whenQuitting)
        #expect(rig.model.phase == .failed(UpdateError.badContents.text) && rig.updater.calls.last == "forget")
    }

    @Test func installingWhenQuittingDoesNotQuit() async {
        let rig = Rig(.success(update("0.2.0")))
        await rig.check()
        await rig.install(.whenQuitting)
        #expect(rig.quits == 0 && rig.coordinator.installsWhenQuitting)
        #expect(rig.model.notice == L10n.updateReady.text("0.2.0"))
        #expect(rig.updater.calls == ["check", "place", "download", "stage", "discard"])
        await rig.quit()
        #expect(rig.updater.calls.suffix(4) == ["stage", "swap", "forget", "discard"])
        #expect(!rig.updater.calls.contains("reopen"))
    }

    @Test func installingNowQuitsAndReopens() async {
        let rig = Rig(.success(update("0.2.0")))
        rig.isPlaying = true
        await rig.check()
        // It was playing when it was chosen, with the warning in front.
        await rig.install(.now)
        #expect(rig.quits == 1)
        await rig.quit()
        #expect(rig.updater.calls.suffix(5) == ["stage", "swap", "forget", "discard", "reopen"])
    }

    /// The download can take a while. What starts to play in it is not cut: it waits for the user.
    @Test func musicThatStartsDuringTheDownloadIsNotCut() async {
        let rig = Rig(.success(update("0.2.0")))
        await rig.check()
        rig.model.actions.install(.now)
        rig.isPlaying = true
        #expect(await rig.until { rig.coordinator.installsWhenQuitting })
        #expect(rig.quits == 0 && rig.model.wouldCutMusic)
        #expect(rig.model.phase == .ready(.init(number: "0.2.0", notes: "- Something", bytes: 8_000_000)))
        rig.model.actions.install(.now)
        #expect(rig.quits == 1)
    }

    @Test(arguments: [UpdateError.damagedDownload, .unreachable]) func aFailedDownloadIsExplainedAndNothingIsInstalled(error: UpdateError) async {
        let rig = Rig(.success(update("0.2.0")))
        rig.updater.state.withLock { $0.downloadError = error }
        await rig.check()
        await rig.install(.now)
        #expect(rig.model.phase == .failed(error.text) && rig.quits == 0 && !rig.coordinator.installsWhenQuitting)
        await rig.quit()
        #expect(!rig.updater.calls.contains("swap"))
    }

    @Test func aFolderThatCannotBeWrittenIsSaidBeforeDownloading() async {
        let rig = Rig(.success(update("0.2.0")))
        rig.updater.state.withLock { $0.placeError = .notWritable }
        await rig.check()
        await rig.install(.whenQuitting)
        #expect(rig.model.phase == .failed(UpdateError.notWritable.text) && !rig.updater.calls.contains("download"))
    }

    /// Nobody sees what fails while quitting: it is said the next time, quietly.
    @Test(arguments: [true, false]) func aFailureWhileQuittingIsSaidTheNextTime(whileSwapping: Bool) async {
        let rig = Rig(.success(update("0.2.0")))
        await rig.check()
        await rig.install(.now)
        rig.updater.state.withLock { if whileSwapping { $0.swapError = .swapFailed(code: 1) } else { $0.stageError = .noSpace } }
        await rig.quit()
        #expect(rig.updater.calls.last == "reopen", "what was installed opens again")
        #expect(rig.updater.calls.contains("forget"), "the download is not kept")
        let failure = (whileSwapping ? UpdateError.swapFailed(code: 1) : .noSpace).text
        #expect(rig.defaults.string(forKey: UpdateCoordinator.Key.failure) == failure)

        let next = Rig(.success(nil), .success(update("0.2.0")), previous: [UpdateCoordinator.Key.failure: failure, UpdateCoordinator.Key.lastCheck: Date(timeIntervalSince1970: 1_800_000_000)])
        next.coordinator.start()
        await next.fire()
        #expect(next.model.phase == .failed(failure) && next.model.notice == L10n.updateFailed.text)
        #expect(next.defaults.string(forKey: UpdateCoordinator.Key.failure) == nil, "only once")
        // A check that finds nothing does not take it away, and nobody has to look at it for the checks to go on.
        next.date += UpdateCoordinator.interval
        await next.fire()
        #expect(next.updater.calls == ["check"] && next.model.phase == .failed(failure) && next.model.notice == L10n.updateFailed.text)
        next.date += UpdateCoordinator.interval
        await next.fire()
        #expect(next.model.notice == L10n.updateAvailable.text("0.2.0"))
    }

    /// “Install and Reopen” quits from a task. AppKit then waits, holding the thread, for another task that has to be able to run.
    @Test func whileQuittingIsHeldUpOtherTasksCanRun() async {
        let ran = await withCheckedContinuation { continuation in
            UpdateCoordinator.outsideTheMainQueue {
                var ran = false
                Task { ran = true }
                let limit = Date(timeIntervalSinceNow: 30)
                while !ran, limit.timeIntervalSinceNow > 0 { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05)) }
                continuation.resume(returning: ran)
            }
        }
        #expect(ran)
    }

    @Test func changingOnesMindLeavesEverythingAsItWas() async {
        let rig = Rig(.success(update("0.2.0")))
        await rig.check()
        await rig.install(.whenQuitting)
        rig.model.actions.cancel()
        #expect(rig.model.phase == .idle && !rig.coordinator.installsWhenQuitting && rig.updater.calls.last == "forget")
        await rig.quit()
        #expect(!rig.updater.calls.contains("swap"))
    }

    /// A development build, or a copy without a key, has no updater at all.
    @Test func aCopyThatCannotUpdateAsksNothing() {
        let model = UpdateModel(installed: "0.1.0", automatic: nil, phase: .unavailable(isDevelopment: true))
        let coordinator = UpdateCoordinator(model: model, work: nil, defaults: UserDefaults(suiteName: ScratchPreferences.name())!, sleep: { _ in Issue.record("a timer has been set") })
        coordinator.start()
        model.ask()
        model.actions.install(.now)
        #expect(model.phase == .unavailable(isDevelopment: true) && !coordinator.installsWhenQuitting)
    }

    /// This test program is not the published app, whichever way it is compiled.
    @Test func theRealOneIsOffOutsideThePublishedApp() {
        let coordinator = UpdateCoordinator.live(folder: URL(filePath: "/nowhere"), environment: [:]) { false }
        guard case .unavailable = coordinator.model.phase else { return #expect(Bool(false), "\(coordinator.model.phase)") }
        #expect(coordinator.model.automatic == nil)
    }

    /// The key of the app that is going to be published. Empty until the owner creates theirs, and then a real one.
    @Test func theKeyInTheProjectIsEmptyOrReal() throws {
        let repository = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../..").standardizedFileURL
        let data = try Data(contentsOf: repository.appending(path: "App/Info.plist"))
        let info = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let key = try #require(info[UpdateKey.infoKey] as? String)
        #expect(key.isEmpty || UpdateKey.publicKey(key) != nil)
        // `xcodegen` writes the file again from here.
        #expect(try String(contentsOf: repository.appending(path: "project.yml"), encoding: .utf8).contains("\(UpdateKey.infoKey): \"\(key)\""))
        #expect(info["NSAppTransportSecurity"] == nil, "nothing without encryption")
    }

    /// The log can be read by other apps and ends up in the reports that people send.
    @Test func theLogNamesTheErrorAndNotTheFile() throws {
        let path = "/Users/alguien/Library/Caches/app.presto.Presto/Updates"
        let error = CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: path, NSUnderlyingErrorKey: URLError(.badURL, userInfo: [NSURLErrorKey: URL(filePath: path)])])
        #expect(String(describing: error).contains("alguien"), "the whole of it does say it")
        #expect(UpdateCoordinator.logName(error) == "NSCocoaErrorDomain 513")
        #expect(UpdateCoordinator.logName(UpdateError.swapFailed(code: 1)) == "swapFailed(code: 1)")
        // No line goes back to writing it whole.
        let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/AppCore/Updates/UpdateCoordinator.swift")
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").filter { $0.contains("log.") && $0.contains("rror") }
        #expect(lines.count == 3 && lines.allSatisfy { $0.contains("logName(") && !$0.contains(/String\(describing: \w+\), privacy: \.public/) }, "\(lines)")
    }

    @Test func everyErrorHasItsWords() {
        let errors: [UpdateError] = [
            .noKey, .unreachable, .rateLimited(until: nil), .rateLimited(until: .now), .server(status: 500), .unexpectedAnswer, .badSignature, .wrongUpdate, .notNewer,
            .needsNewerSystem("27.0"), .damagedDownload, .badContents, .translocated, .notWritable, .replacedMeanwhile, .openElsewhere, .swapFailed(code: 1), .noSpace, .toolFailed("x"),
        ]
        for error in errors { #expect(!error.text.contains("updates.error") && !error.text.contains("%@"), "\(error)") }
    }
}
