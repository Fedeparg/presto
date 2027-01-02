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
            // Oculta del todo si el reproductor del sistema no tiene la función.
            if model.crossfade.isAvailable { PlaybackSection(crossfade: model.crossfade) }
            if let concerts = model.concerts { ConcertsSection(location: concerts) }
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
            if let automatic = model.automaticUpdates { UpdatesSection(automatic: automatic) }
        }
        .formStyle(.grouped)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: Self.width(textScale: textScale))
        .frame(minHeight: 320, idealHeight: Self.idealHeight(of: model), maxHeight: .infinity)
    }

    /// Crece la mitad que el texto: las etiquetas largas pasan a otra línea.
    static func width(textScale: CGFloat) -> CGFloat { (500 * (1 + (textScale - 1) / 2)).rounded() }
    static func idealHeight(of model: SettingsModel) -> CGFloat { idealHeight(hasCrossfade: model.crossfade.isAvailable, hasConcerts: model.concerts != nil, hasUpdates: model.automaticUpdates != nil) }
    /// Cabe entera al 100 %, con la sección del fundido o sin ella. Ampliada se desplaza: en un portátil no
    /// cabría una ventana más alta. It counts the title bar, which is over the content.
    static func idealHeight(hasCrossfade: Bool, hasConcerts: Bool = false, hasUpdates: Bool = false) -> CGFloat { (hasCrossfade ? 900 : 740) + (hasConcerts ? 210 : 0) + (hasUpdates ? 150 : 0) }
    /// Con cuánto se abre la ventana en una pantalla con ese alto libre. El sistema no la acorta solo: la
    /// abriría con el final por debajo del borde y, como cabe entera en la ventana, sin desplazamiento.
    static func openingSize(ideal: CGSize, displayHeight: CGFloat) -> CGSize { CGSize(width: ideal.width, height: min(ideal.height, displayHeight)) }
}

/// Los textos de un formulario no crecen solos: cada uno lleva su estilo del sistema, ampliado. En un botón
/// tiene que ir dentro: el estilo del sistema no hace caso de la letra puesta por fuera.
struct SettingsLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(verbatim: text).prestoFont(.body).fixedSize(horizontal: false, vertical: true) }
}

struct SettingsHeader: View {
    let title: L10n
    init(_ title: L10n) { self.title = title }
    var body: some View { Text(verbatim: title.text).prestoFont(.headline).accessibilityAddTraits(.isHeader) }
}

struct SettingsFooter: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(verbatim: text).prestoFont(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsToggle: View {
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

/// El fundido entre canciones: interruptor, y deslizador con los segundos a la vista.
private struct PlaybackSection: View {
    @Bindable var crossfade: CrossfadeSetting

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Section {
            SettingsToggle(title: .crossfade, isOn: $crossfade.isOn)
            LabeledContent {
                HStack(spacing: 10) {
                    Slider(value: $crossfade.seconds, in: CrossfadeSetting.range, step: 1)
                        .frame(minWidth: 120)
                        .accessibilityLabel(L10n.crossfadeDuration.text)
                        .accessibilityValue(CrossfadeSetting.text(seconds: crossfade.seconds))
                        // De segundo en segundo, que es lo que se puede elegir.
                        .accessibilityAdjustableAction { direction in
                            switch direction {
                            case .increment: crossfade.seconds += 1
                            case .decrement: crossfade.seconds -= 1
                            @unknown default: break
                            }
                        }
                    // El hueco es el del valor más largo: al mover el deslizador no cambia de ancho.
                    Text(verbatim: CrossfadeSetting.text(seconds: CrossfadeSetting.range.upperBound))
                        .prestoFont(.body.monospacedDigit())
                        .hidden()
                        .overlay(alignment: .trailing) {
                            Text(verbatim: CrossfadeSetting.text(seconds: crossfade.seconds))
                                .prestoFont(.body.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText(value: crossfade.seconds))
                                .animation(reduceMotion ? nil : .snappy, value: crossfade.seconds)
                                .fixedSize()
                        }
                        // Lo dice el deslizador.
                        .accessibilityHidden(true)
                }
            } label: {
                SettingsLabel(L10n.crossfadeDuration.text)
            }
            // Apagado no se esconde: se ve cuánto durará al encenderlo.
            .disabled(!crossfade.isOn)
        } header: {
            SettingsHeader(.settingsPlayback)
        } footer: {
            SettingsFooter(L10n.crossfadeFooter.text)
        }
    }
}

/// El tamaño del texto, entre los mismos pasos que recorren ⌘+ y ⌘−. Con un botón para cada orden, al 100 %
/// salían apagados el de reducir y el de volver, y parecía que el control no funcionaba.
struct TextSizeSection: View {
    @AppStorage(TextSize.key) private var percent = TextSize.standard
    @TextScaled private var indicatorSide = 20.0

    var body: some View {
        Section {
            LabeledContent {
                Menu {
                    TextSizePicker()
                } label: {
                    // El dibujo del menú de un formulario. En el del sistema la letra no crece, ni con `Picker` ni con
                    // `Menu`: al 200 % diría «200 %» en pequeño.
                    HStack(spacing: 8) {
                        Text(verbatim: TextSize.name(percent)).monospacedDigit()
                        Image(systemName: "chevron.up.chevron.down")
                            .imageScale(.small)
                            .fontWeight(.semibold)
                            .frame(width: indicatorSide, height: indicatorSide)
                            .background(.quaternary, in: .circle)
                    }
                    .prestoFont(.body)
                    // El formulario pone los valores en gris, y en un control el gris parece apagado.
                    .foregroundStyle(Color.primary)
                    .contentShape(.rect)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(L10n.settingsTextSize.text)
                .accessibilityValue(TextSize.name(percent))
            } label: {
                SettingsLabel(L10n.settingsTextSize.text)
            }
        } header: {
            SettingsHeader(.settingsText)
        } footer: {
            SettingsFooter(L10n.settingsTextShortcuts.text(TextSize.name(TextSize.standard)))
        }
    }
}

/// La lista del menú del tamaño. Lee y guarda ella la preferencia: así se prueba montada tal cual, sin abrir el menú.
struct TextSizePicker: View {
    @AppStorage(TextSize.key) private var percent = TextSize.standard

    var body: some View {
        // Lo guardado puede no ser uno de los pasos: sin redondear, no saldría ninguno marcado.
        Picker(L10n.settingsTextSize.text, selection: Binding { TextSize.normalized(percent) } set: { percent = $0 }) {
            ForEach(TextSize.steps, id: \.self) { Text(verbatim: TextSize.name($0)).tag($0) }
        }
        .pickerStyle(.inline)
        .labelsHidden()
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
