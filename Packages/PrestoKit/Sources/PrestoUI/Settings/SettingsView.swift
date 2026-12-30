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
                SettingsToggle(title: .miniPlayerOnTop, isOn: $miniPlayerStaysOnTop)
                SettingsToggle(title: .videoOnTop, isOn: $videoStaysOnTop)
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

/// Los textos de un formulario no crecen solos: cada uno lleva su estilo del sistema, ampliado. En un botón
/// tiene que ir dentro: el estilo del sistema no hace caso de la letra puesta por fuera.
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

private struct SettingsToggle: View {
    let title: L10n
    /// Por qué no se puede cambiar, si no se puede.
    var reason: String?
    @Binding var isOn: Bool

    @Environment(\.textScale) private var textScale

    var body: some View {
        Toggle(isOn: $isOn) {
            SettingsLabel(title.text)
            if let reason { Text(verbatim: reason).prestoFont(.subheadline).fixedSize(horizontal: false, vertical: true) }
        }
        // En un formulario, el sistema deja el texto aparte y el interruptor, sin nombre.
        .accessibilityLabel(title.text)
        .accessibilityHint(reason ?? "")
        // El pequeño es el que pone el sistema en un formulario. No crece con el texto, así que se cambia por otro.
        .controlSize(textScale < 1.5 ? .mini : .regular)
        .disabled(reason != nil)
    }
}

/// Uno de los que Presto puede fijar al abrirse: entonces va desactivado y dice por qué.
private struct SwitchRow: View {
    let title: L10n
    @Bindable var setting: SwitchSetting

    var body: some View { SettingsToggle(title: title, reason: SettingsModel.explanation(of: setting.lock), isOn: $setting.isOn) }
}

/// Las mismas órdenes que en el menú Visualización, con el tamaño que hay puesto.
private struct TextSizeSection: View {
    @AppStorage(TextSize.key) private var percent = TextSize.standard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.textScale) private var textScale
    /// Las dos letras miden distinto: sin un sitio común, cada botón tendría su alto.
    @TextScaled private var symbolSide = 16.0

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
                .controlSize(textScale < 1.5 ? .regular : .large)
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
                Label(command.title.text, systemImage: symbol).labelStyle(.iconOnly).prestoFont(.body).frame(width: symbolSide, height: symbolSide)
            } else {
                SettingsLabel(command.title.text)
            }
        }
        .help(command.title.text)
        .disabled(command.target(from: percent) == nil)
    }
}

private struct AccountSection: View {
    @Bindable var model: SettingsModel

    @Environment(\.textScale) private var textScale
    @TextScaled private var side = 36.0

    var body: some View {
        let account = model.account
        Section {
            LabeledContent {
                Group {
                    switch account {
                    case .signedIn: Button(role: .destructive) { model.askToSignOut() } label: { SettingsLabel(L10n.signOut.text) }
                    case .signedOut: Button { model.signIn() } label: { SettingsLabel(L10n.signIn.text) }
                    case .none: EmptyView()
                    }
                }
                .controlSize(textScale < 1.5 ? .regular : .large)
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
