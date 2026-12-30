import SwiftUI

/// Los Ajustes de Presto: solo lo que Presto decide. La calidad del sonido, por ejemplo, es del sistema.
struct SettingsView: View {
    let model: SettingsModel

    @AppStorage(MiniPlayerSettings.staysOnTopKey) private var miniPlayerStaysOnTop = false
    @AppStorage(VideoScene.staysOnTopKey) private var videoStaysOnTop = false
    @Environment(\.textScale) private var textScale

    var body: some View {
        Form {
            AccountSection(model: model)
            TextSizeSection()
            Section {
                SwitchRow(title: .animatedArtwork, setting: model.animatedArtwork)
            } header: {
                SettingsHeader(.settingsArtwork)
            } footer: {
                SettingsFooter(L10n.animatedArtworkFooter.text)
            }
            // Aquí irá «Reproducción», con el fundido entre canciones, cuando salga de su rama de experimento.
            Section {
                SwitchRow(title: .libraryEditing, setting: model.libraryEditing)
            } header: {
                SettingsHeader(.library)
            } footer: {
                SettingsFooter(L10n.libraryEditingFooter.text)
            }
            Section {
                Toggle(isOn: $miniPlayerStaysOnTop) { SettingsLabel(L10n.miniPlayerOnTop.text) }
                Toggle(isOn: $videoStaysOnTop) { SettingsLabel(L10n.videoOnTop.text) }
            } header: {
                SettingsHeader(.settingsWindows)
            }
        }
        .formStyle(.grouped)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: Self.width(textScale: textScale))
        .frame(minHeight: 320, idealHeight: Self.idealHeight, maxHeight: .infinity)
    }

    /// Crece la mitad que el texto: las etiquetas largas pasan a otra línea.
    static func width(textScale: CGFloat) -> CGFloat { (500 * (1 + (textScale - 1) / 2)).rounded() }
    /// Cabe entera al 100 %. Ampliada se desplaza: en un portátil no cabría una ventana más alta.
    static let idealHeight: CGFloat = 700
}

/// Los textos de un formulario no crecen solos: cada uno lleva su estilo del sistema, ampliado.
private struct SettingsLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(verbatim: text).prestoFont(.body).fixedSize(horizontal: false, vertical: true) }
}

private struct SettingsHeader: View {
    let title: L10n
    init(_ title: L10n) { self.title = title }
    var body: some View { Text(verbatim: title.text).prestoFont(.headline).accessibilityAddTraits(.isHeader) }
}

private struct SettingsFooter: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(verbatim: text).prestoFont(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Un interruptor. Si no se puede cambiar en esta ejecución, va desactivado y dice por qué.
private struct SwitchRow: View {
    let title: L10n
    @Bindable var setting: SwitchSetting

    var body: some View {
        let reason = SettingsModel.explanation(of: setting.lock)
        Toggle(isOn: $setting.isOn) {
            SettingsLabel(title.text)
            if let reason { Text(verbatim: reason).prestoFont(.subheadline).fixedSize(horizontal: false, vertical: true) }
        }
        .disabled(setting.lock != nil)
    }
}

/// Las mismas órdenes que en el menú Visualización, con el tamaño que hay puesto.
private struct TextSizeSection: View {
    @AppStorage(TextSize.key) private var percent = TextSize.standard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var value: String { (Double(TextSize.normalized(percent)) / 100).formatted(.percent.precision(.fractionLength(0)).locale(L10n.locale)) }

    var body: some View {
        Section {
            LabeledContent {
                HStack(spacing: 8) {
                    button(.decrease, symbol: "textformat.size.smaller")
                    Text(verbatim: value)
                        .prestoFont(.body.monospacedDigit())
                        .contentTransition(.numericText(value: Double(percent)))
                        .animation(reduceMotion ? nil : .snappy, value: percent)
                    button(.increase, symbol: "textformat.size.larger")
                    button(.actual)
                }
            } label: {
                SettingsLabel(L10n.settingsTextSize.text)
            }
        } footer: {
            SettingsFooter(L10n.settingsTextShortcuts.text)
        }
    }

    private func button(_ command: TextSizeCommand, symbol: String? = nil) -> some View {
        Button { command.perform() } label: {
            if let symbol {
                Label(command.title.text, systemImage: symbol).labelStyle(.iconOnly)
            } else {
                Text(verbatim: command.title.text)
            }
        }
        .prestoFont(.body)
        .help(command.title.text)
        .disabled(command.target(from: percent) == nil)
    }
}

private struct AccountSection: View {
    @Bindable var model: SettingsModel

    @TextScaled private var side = 36.0

    var body: some View {
        let account = model.account
        Section {
            LabeledContent {
                switch account {
                case .signedIn: Button(L10n.signOut.text, role: .destructive) { model.askToSignOut() }.prestoFont(.body)
                case .signedOut: Button(L10n.signIn.text) { model.signIn() }.prestoFont(.body)
                case .none: EmptyView()
                }
            } label: {
                HStack(spacing: 10) {
                    AccountAvatar(account: shown, side: side)
                    Text(verbatim: account.name).prestoFont(.headline).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            SettingsHeader(.account)
        } footer: {
            SettingsFooter(account.footer)
        }
        .task { await model.followAccount() }
        .confirmationDialog(L10n.signOutTitle.text, isPresented: $model.isConfirmingSignOut, titleVisibility: .visible) {
            Button(L10n.confirmSignOut.text, role: .destructive) { model.confirmSignOut() }
            Button(L10n.cancel.text, role: .cancel) {}
        } message: {
            Text(verbatim: L10n.signOutMessage.text)
        }
    }

    private var shown: SidebarAccount { if case .signedIn(let account) = model.account { account } else { .unnamed } }
}
