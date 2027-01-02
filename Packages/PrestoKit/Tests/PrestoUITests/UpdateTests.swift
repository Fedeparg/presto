import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

@MainActor
private final class Recorder {
    var calls: [String] = []
    let model: UpdateModel

    init(_ phase: UpdateModel.Phase, isPlaying: Bool = false) {
        model = UpdateModel(installed: "0.1.0", automatic: nil, phase: phase, isPlaying: { isPlaying })
        model.actions.check = { [unowned self] in calls.append("check") }
        model.actions.install = { [unowned self] in calls.append("install \($0)") }
        model.actions.cancel = { [unowned self] in calls.append("cancel") }
        model.actions.skip = { [unowned self] in calls.append("skip") }
    }
}

private let version = UpdateModel.Version(number: "0.2.0", notes: "### Added\n\n- **One** thing that\n  goes on.\n- Another.\n\nA paragraph.", bytes: 8_100_000)

@Suite("Notes of a version")
struct UpdateNotesTests {
    @Test func aSectionOfTheChangelogIsSplitIntoItsParts() {
        #expect(UpdateNotes.blocks(version.notes) == [
            .init(kind: .title, text: "Added"), .init(kind: .item, text: "**One** thing that goes on."), .init(kind: .item, text: "Another."), .init(kind: .paragraph, text: "A paragraph."),
        ])
        #expect(UpdateNotes.blocks("").isEmpty)
    }
}

extension MountedTests {
    @MainActor struct UpdateWindowTests {
        private func mount(_ recorder: Recorder, textScale: CGFloat = 1) async -> Mounted {
            let mounted = Mounted(UpdateWindow(model: recorder.model).environment(\.textScale, textScale), size: CGSize(width: 800, height: 900), isAccessible: true)
            await mounted.settle(10)
            return mounted
        }

        private func buttons(_ mounted: Mounted) -> [String] { mounted.elements.filter { $0.role == "AXButton" }.map(\.label) }

        @Test func eachStateSaysWhatHappensAndWhatCanBeDone() async {
            let states: [(UpdateModel.Phase, String, [L10n])] = [
                (.checking, L10n.updateChecking.text, [.cancel]),
                (.upToDate, L10n.updateNone.text, [.updateClose]),
                (.available(version), L10n.updateAvailable.text("0.2.0"), [.updateSkip, .updateWhenQuitting, .updateNow]),
                (.preparing(version, progress: 0.4), L10n.updatePreparing.text("0.2.0"), [.cancel]),
                (.ready(version), L10n.updateReady.text("0.2.0"), [.updateForget, .updateReopen, .updateClose]),
                (.failed("A reason."), L10n.updateFailed.text, [.updateDownloadPage, .retry]),
                (.unavailable(isDevelopment: true), L10n.updateDevelopment.text, [.updateDownloadPage]),
                (.unavailable(isDevelopment: false), L10n.updateNoKey.text, [.updateDownloadPage]),
            ]
            for (phase, title, expected) in states {
                let recorder = Recorder(phase), mounted = await mount(recorder)
                let texts = mounted.elements.flatMap { [$0.label, $0.value] }
                #expect(texts.contains { $0 == title }, "\(phase): \(texts)")
                #expect(buttons(mounted) == expected.map(\.text), "\(phase)")
                if case .failed = phase { #expect(texts.contains { $0.contains("A reason.") && $0.contains(L10n.updateStillInstalled.text("0.1.0")) }, "\(texts)") }
                mounted.close()
            }
        }

        @Test func theButtonsDoWhatTheySay() async throws {
            for (title, call) in [(L10n.updateWhenQuitting, "install whenQuitting"), (.updateNow, "install now"), (.updateSkip, "skip")] {
                let recorder = Recorder(.available(version)), mounted = await mount(recorder)
                try #require(mounted.elements.first { $0.role == "AXButton" && $0.label == title.text }).press()
                #expect(await mounted.until { recorder.calls == [call] }, "\(title): \(recorder.calls)")
                mounted.close()
            }
        }

        /// Return does the safe thing: with music on, what does not stop it.
        @Test func returnPressesTheHighlightedButton() async throws {
            for (phase, isPlaying, expected) in [
                (UpdateModel.Phase.available(version), false, ["install now"]), (.available(version), true, ["install whenQuitting"]),
                (.failed("x"), false, ["check"]), (.ready(version), false, []), (.ready(version), true, []),
            ] {
                let recorder = Recorder(phase, isPlaying: isPlaying), mounted = await mount(recorder)
                let enter = try #require(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: mounted.window.windowNumber, context: nil,
                    characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
                ))
                #expect(mounted.window.performKeyEquivalent(with: enter), "\(phase)")
                #expect(await mounted.until { recorder.calls == expected }, "\(phase), playing \(isPlaying): \(recorder.calls)")
                mounted.close()
            }
        }

        /// Tab goes through them in the order they are read. Pressing them with Space cannot be tried: a window that is not shown ignores it.
        @Test func theKeyboardReachesEveryButton() async {
            let states: [(UpdateModel.Phase, [L10n])] = [
                (.available(version), [.updateSkip, .updateWhenQuitting, .updateNow]), (.ready(version), [.updateForget, .updateReopen, .updateClose]), (.failed("x"), [.updateDownloadPage, .retry]),
            ]
            for (phase, titles) in states {
                let mounted = Mounted(UpdateWindow(model: Recorder(phase).model), size: CGSize(width: 800, height: 900), isAccessible: true, isKey: true)
                await mounted.settle(10)
                mounted.window.recalculateKeyViewLoop()
                mounted.window.makeFirstResponder(mounted.window.contentView?.nextValidKeyView)
                var path: [String] = []
                for _ in 0..<10 where path.last != titles.last?.text {
                    await mounted.settle(10)
                    if let focused = mounted.elements.first(where: { $0.role == "AXButton" && $0.isFocused })?.label, path.last != focused { path.append(focused) }
                    mounted.window.selectNextKeyView(nil)
                }
                #expect(path == titles.map(\.text), "\(phase)")
                mounted.close()
            }
        }

        @Test(arguments: [true, false]) func itWarnsOnlyIfSomethingIsPlaying(isPlaying: Bool) async {
            for phase in [UpdateModel.Phase.available(version), .ready(version)] {
                let recorder = Recorder(phase, isPlaying: isPlaying), mounted = await mount(recorder)
                #expect(mounted.elements.contains { $0.label.contains(L10n.updateCutsMusic.text) || $0.value.contains(L10n.updateCutsMusic.text) } == isPlaying)
                mounted.close()
            }
        }

        /// At 200 % the buttons go one under another instead of being cut.
        @Test func withLargeTextAllTheButtonsFit() async {
            let recorder = Recorder(.available(version)), mounted = await mount(recorder, textScale: 2)
            defer { mounted.close() }
            #expect(buttons(mounted) == [L10n.updateSkip, .updateWhenQuitting, .updateNow].map(\.text))
        }

        @Test func theMenuAsksOnlyWhenThereIsNothingToTell() {
            for (phase, calls) in [(UpdateModel.Phase.idle, ["check"]), (.upToDate, ["check"]), (.failed("x"), ["check"]), (.available(version), []), (.ready(version), []), (.unavailable(isDevelopment: true), [])] {
                let recorder = Recorder(phase), menu = NSHostingMenu(rootView: UpdateMenu(model: recorder.model))
                menu.update()
                #expect(menu.items.map(\.title) == [L10n.checkForUpdates.text])
                recorder.model.ask()
                #expect(recorder.calls == calls, "\(phase)")
            }
        }

        /// A line above the account, that is not there when there is nothing new.
        @Test func theSidebarTellsItQuietly() async {
            let source = RecordingSource()
            source.sidebar = SidebarContents(account: SidebarAccount(name: "Laura Ejemplo"))
            let root = RootModel(source: source, initialRoute: .home, isDebugPanelVisible: false, defaults: .temporary()), recorder = Recorder(.idle)
            root.updates = recorder.model
            let mounted = Mounted(SidebarView(root: root).environment(root), size: CGSize(width: SidebarWidth.standard, height: 600), isAccessible: true)
            defer { mounted.close() }
            await mounted.settle(10)
            let notice = L10n.updateAvailable.text("0.2.0")
            func shows(_ text: String) -> Bool { mounted.elements.contains { $0.role == "AXButton" && $0.label.contains(text) } }
            #expect(!shows("Presto"))
            recorder.model.phase = .available(version)
            #expect(await mounted.until { shows(notice) })
            #expect(shows("Laura Ejemplo"))
            recorder.model.phase = .idle
            #expect(await mounted.until { !shows(notice) })
        }

        @Test func theSectionInSettingsFitsInItsWindow() async throws {
            let editing = SwitchSetting(key: "a", defaults: .temporary()), automatic = SwitchSetting(key: "b", defaults: .temporary())
            let model = SettingsModel(source: RecordingSource(), animatedArtwork: editing, crossfade: CrossfadeSetting(isAvailable: true, defaults: .temporary()), libraryEditing: editing, automaticUpdates: automatic, session: AccountSession(defaults: .temporary()))
            let height = SettingsView.idealHeight(hasCrossfade: true, hasUpdates: true)
            let mounted = Mounted(SettingsView(model: model).defaultAppStorage(.temporary()), size: CGSize(width: 500, height: height), isAccessible: true)
            defer { mounted.close() }
            func toggle() -> Mounted.Element? { mounted.elements.first { $0.label == L10n.updateAutomatic.text && $0.role == "AXCheckBox" || $0.label == L10n.updateAutomatic.text && $0.role == "AXSwitch" } }
            #expect(await mounted.until { toggle() != nil }, "\(mounted.elements.map { "\($0.role) \($0.label)" })")
            await mounted.settle()
            let scroll = try #require(mounted.views(NSScrollView.self).first), content = try #require(scroll.documentView)
            print("Settings with updates: \(content.frame.height) of \(height)")
            #expect(content.frame.height <= scroll.contentSize.height)
            try #require(toggle()).press()
            #expect(await mounted.until { !automatic.isOn })
        }
    }
}
