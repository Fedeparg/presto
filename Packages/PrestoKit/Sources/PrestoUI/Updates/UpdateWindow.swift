import SwiftUI

/// The “Software Update” window. It only opens when asked for, from the app menu or from the line in the sidebar.
public struct UpdateScene: Scene {
    static let id = "updates"

    private let model: UpdateModel

    public init(model: UpdateModel) { self.model = model }

    public var body: some Scene {
        Window(L10n.updateWindow.text, id: Self.id) { UpdateWindow(model: model).background { OpeningFocus() }.modifier(TextSizing()) }
            .windowResizability(.contentSize)
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
            .commandsRemoved()
    }
}

/// “Check for Updates…”, under “About Presto”, where Mac apps have it.
struct UpdateMenu: View {
    let model: UpdateModel

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(L10n.checkForUpdates.text) {
            model.ask()
            openWindow(id: UpdateScene.id)
        }
    }
}

/// The quiet notice: one line above the account, which opens the window. Without news it takes no room.
struct SidebarUpdateRow: View {
    let model: UpdateModel

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let notice = model.notice {
            Button { openWindow(id: UpdateScene.id) } label: {
                Label {
                    Text(verbatim: notice).prestoFont(.callout).prestoLineLimit(3).multilineTextAlignment(.leading)
                } icon: {
                    Image(systemName: model.failedWhileQuitting ? "exclamationmark.triangle" : "arrow.down.circle").foregroundStyle(.tint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .contentShape(.rect(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityHint(L10n.updateOpensWindow.text)
            .padding(.horizontal, 8)
            .padding(.top, 6)
            // It arrives by itself: whoever does not see it has to hear it, once.
            .onChange(of: notice, initial: true) { _, notice in Announcer.post(notice) }
        }
    }
}

struct UpdateWindow: View {
    let model: UpdateModel

    @Environment(\.textScale) private var textScale
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openURL) private var openURL

    static let downloadPage = URL(string: "https://github.com/Fedeparg/presto/releases")!

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol).prestoFont(.title2).foregroundStyle(.tint).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    line(title, .headline).accessibilityAddTraits(.isHeader)
                    if let detail { line(detail, .body).foregroundStyle(.secondary) }
                }
            }
            content
            buttons.controlSize(textScale < 1.5 ? .regular : .large).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(20)
        .frame(width: (500 * (1 + (textScale - 1) / 2)).rounded())
        .fixedSize(horizontal: false, vertical: true)
        .onExitCommand { close() }
        // The window changes without the cursor moving.
        .onChange(of: title) { _, title in Announcer.post(title) }
    }

    private func line(_ text: String, _ font: Font) -> some View { Text(verbatim: text).prestoFont(font).fixedSize(horizontal: false, vertical: true) }

    private var title: String {
        switch model.phase {
        case .idle, .checking: L10n.updateChecking.text
        case .upToDate: L10n.updateNone.text
        case .available(let version): L10n.updateAvailable.text(version.number)
        case .preparing(let version, _): L10n.updatePreparing.text(version.number)
        case .ready(let version): L10n.updateReady.text(version.number)
        case .failed: L10n.updateFailed.text
        case .unavailable(let isDevelopment): (isDevelopment ? L10n.updateDevelopment : .updateNoKey).text
        }
    }

    private var detail: String? {
        switch model.phase {
        case .idle, .checking, .preparing: nil
        case .upToDate: L10n.updateInstalled.text(model.installed)
        case .available(let version): L10n.updateAvailableDetail.text(model.installed, Int64(version.bytes).formatted(.byteCount(style: .file).locale(L10n.locale)))
        case .ready: L10n.updateReadyDetail.text
        // What was wrong, and that nothing was lost.
        case .failed(let message): message + "\n" + L10n.updateStillInstalled.text(model.installed)
        case .unavailable: L10n.updateUnavailableDetail.text
        }
    }

    private var symbol: String {
        switch model.phase {
        case .idle, .checking, .available, .preparing: "arrow.down.circle"
        case .upToDate, .ready: "checkmark.circle"
        case .failed: "exclamationmark.triangle"
        case .unavailable: "info.circle"
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .checking, .idle: ProgressView().progressViewStyle(.linear).accessibilityLabel(L10n.updateChecking.text)
        case .preparing(_, let progress): ProgressView(value: progress).accessibilityLabel(title)
        case .available(let version):
            ScrollView { UpdateNotes(text: version.notes).padding(10) }
                .frame(height: 200)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                .accessibilityLabel(L10n.updateNotes.text)
            line(L10n.updatePermission.text, .subheadline).foregroundStyle(.secondary)
            musicWarning
        case .ready: musicWarning
        case .upToDate, .failed, .unavailable: EmptyView()
        }
    }

    @ViewBuilder private var musicWarning: some View {
        if model.wouldCutMusic {
            Label { line(L10n.updateCutsMusic.text, .body) } icon: { Image(systemName: "speaker.wave.2").accessibilityHidden(true) }
        }
    }

    @ViewBuilder private var buttons: some View {
        switch model.phase {
        case .idle, .checking, .preparing:
            button(.cancel) {
                model.actions.cancel()
                close()
            }
        case .upToDate: button(.updateClose, isDefault: true) { close() }
        case .available:
            // With music on, Return does what does not stop it.
            let isPlaying = model.wouldCutMusic
            row(apart: button(.updateSkip) {
                model.actions.skip()
                close()
            }) {
                button(.updateWhenQuitting, isDefault: isPlaying) { model.actions.install(.whenQuitting) }
                button(.updateNow, isDefault: !isPlaying) { model.actions.install(.now) }
            }
        case .ready:
            row(apart: button(.updateForget) {
                model.actions.cancel()
                close()
            }) {
                button(.updateReopen) { model.actions.install(.now) }
                button(.updateClose, isDefault: true) { close() }
            }
        case .failed:
            row(apart: EmptyView()) {
                button(.updateDownloadPage) { openURL(Self.downloadPage) }
                button(.retry, isDefault: true) { model.ask() }
            }
        case .unavailable: button(.updateDownloadPage, isDefault: true) { openURL(Self.downloadPage) }
        }
    }

    /// The one that says no, away from the others. In a column if they do not fit, as with large text.
    private func row(apart: some View, @ViewBuilder _ others: () -> some View) -> some View {
        let others = others()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                apart
                Spacer(minLength: 8)
                others
            }
            VStack(alignment: .trailing, spacing: 8) {
                apart
                others
            }
        }
    }

    @ViewBuilder private func button(_ title: L10n, isDefault: Bool = false, action: @escaping () -> Void) -> some View {
        let button = Button(action: action) { Text(verbatim: title.text).prestoFont(.body).fixedSize() }
        if isDefault { button.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) } else { button }
    }

    private func close() { dismissWindow(id: UpdateScene.id) }
}

/// The section in Settings. It is not shown in copies that never check by themselves.
struct UpdatesSection: View {
    @Bindable var automatic: SwitchSetting

    var body: some View {
        Section {
            SettingsToggle(title: .updateAutomatic, reason: SettingsModel.explanation(of: automatic.lock), isOn: $automatic.isOn)
        } header: {
            SettingsHeader(.settingsUpdates)
        } footer: {
            SettingsFooter(L10n.updateAutomaticFooter.text)
        }
    }
}
