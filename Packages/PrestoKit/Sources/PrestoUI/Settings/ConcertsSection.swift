import SwiftUI

/// Dónde buscar conciertos: la ubicación del Mac o una ciudad.
struct ConcertsSection: View {
    @Bindable var location: ConcertLocation
    var say: (String) -> Void = { Announcer.post($0) }

    @Environment(\.openURL) private var openURL
    @Environment(\.textScale) private var textScale

    /// Privacidad y seguridad › Localización, en macOS 26.
    static let systemSettings = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocationServices")

    var body: some View {
        Section {
            SettingsToggle(title: .concertsUseLocation, isOn: $location.usesLocation)
                // El aviso cambia solo: al contestar a macOS, al llegar la posición o al retirar el permiso.
                .onChange(of: Self.notice(location)) { _, notice in if let notice { say(notice.text) } }
            if let notice = Self.notice(location) { notice.row(fix: fix) }
            CityField(location: location)
        } header: {
            SettingsHeader(.settingsConcerts)
        } footer: {
            SettingsFooter(L10n.concertsFooter.text)
        }
    }

    /// Qué está mandando o qué falta, y cómo se arregla.
    struct Notice: Hashable {
        var text: String
        var action: L10n?

        @MainActor func row(fix: @escaping (L10n) -> Void) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: text).prestoFont(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let action { Button { fix(action) } label: { SettingsLabel(action.text) } }
            }
        }
    }

    static func notice(_ location: ConcertLocation) -> Notice? {
        let city = location.city?.name
        switch location.status {
        case .off: return nil
        case .inUse: return Notice(text: city == nil ? L10n.locationInUse.text : L10n.locationOverCity.text)
        case .looking: return Notice(text: L10n.locationLooking.text)
        case .failed: return Notice(text: city.map { L10n.locationFailedCity.text($0) } ?? L10n.locationFailed.text)
        case .undecided: return Notice(text: city.map { L10n.locationUndecidedCity.text($0) } ?? L10n.locationUndecided.text, action: .allowLocation)
        case .denied: return Notice(text: city.map { L10n.locationDeniedCity.text($0) } ?? L10n.locationDenied.text, action: .openSystemSettings)
        }
    }

    private func fix(_ action: L10n) {
        if action == .allowLocation { location.ask() } else if let address = Self.systemSettings { openURL(address) }
    }
}

/// La ciudad, con las que propone Mapas debajo mientras se escribe. Solo vale una de esas: lo escrito a medias no es
/// ningún sitio.
private struct CityField: View {
    let location: ConcertLocation

    @FocusState private var isFocused: Bool

    var body: some View {
        @Bindable var finder = location.finder
        LabeledContent {
            HStack(spacing: 6) {
                TextField(L10n.concertsCity.text, text: $finder.text, prompt: Text(verbatim: L10n.concertsCityPrompt.text))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .prestoFont(.body)
                    .focused($isFocused)
                    .onSubmit { submit() }
                    .onExitCommand { leave() }
                    .accessibilityHint(L10n.concertsCityHint.text)
                if finder.isPlacing {
                    ProgressView().controlSize(.small).accessibilityLabel(L10n.loading.text)
                } else if location.city != nil {
                    Button { location.setCity(nil) } label: { Image(systemName: "xmark.circle.fill").prestoFont(.body) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help(L10n.concertsForgetCity.text)
                        .accessibilityLabel(L10n.concertsForgetCity.text)
                }
            }
        } label: {
            SettingsLabel(L10n.concertsCity.text)
        }
        .task(id: finder.text) { await finder.textChanged() }
        // Las propuestas se quedan mientras se va a ellas con el tabulador.
        .onChange(of: isFocused) { _, isFocused in if !isFocused, finder.suggestions.isEmpty { leave() } }
        ForEach(finder.suggestions) { suggestion in
            Button { choose(suggestion) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: suggestion.title).prestoFont(.body)
                    if !suggestion.detail.isEmpty { Text(verbatim: suggestion.detail).prestoFont(.subheadline).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.concertsChooseCity.text(suggestion.name))
        }
        if let problem = finder.problem {
            Text(verbatim: problem.text)
                .prestoFont(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func choose(_ suggestion: CitySuggestion) {
        Task { if let city = await location.finder.place(suggestion) { location.setCity(city) } }
    }

    private func submit() {
        guard location.finder.hasQuestion else { return leave() }
        Task { if let city = await location.finder.submit() { location.setCity(city) } }
    }

    /// Sin elegir ninguna, se queda la que había.
    private func leave() { location.finder.finish(showing: location.city?.name ?? "") }
}
