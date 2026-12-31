import SwiftUI

/// Lo que se puede hacer desde una pantalla de la primera ejecución.
enum FirstRunAction: Hashable, CaseIterable {
    case requestPermission, openPrivacySettings, openAccountSettings, openMusic, retry, checkAgain, continueAnyway, signIn

    var title: L10n {
        switch self {
        case .requestPermission, .continueAnyway: .firstRunContinue
        case .openPrivacySettings, .openAccountSettings: .firstRunOpenSettings
        case .openMusic: .firstRunOpenMusic
        case .retry: .retry
        case .checkAgain: .firstRunCheckAgain
        case .signIn: .signIn
        }
    }

    /// Las que abren otra app, adónde llevan. Los paneles se han comprobado en los de macOS 26.
    var url: URL? {
        switch self {
        // Privacidad y seguridad › Multimedia y Apple Music.
        case .openPrivacySettings: URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Media")
        case .openAccountSettings: URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings")
        case .openMusic: URL(string: "music://")
        default: nil
        }
    }

    @MainActor
    func perform(_ model: FirstRunModel, open: OpenURLAction) {
        switch self {
        case .requestPermission: model.requestPermission()
        case .retry, .checkAgain: model.refresh(isAsked: true)
        case .continueAnyway: model.continueWithoutSubscription()
        case .signIn: model.signIn()
        case .openPrivacySettings, .openAccountSettings, .openMusic: if let url { open(url) }
        }
    }
}

extension FirstRunStep {
    var title: L10n {
        switch self {
        case .welcome: .firstRunWelcomeTitle
        case .permissionDenied: .firstRunDeniedTitle
        case .permissionRestricted: .firstRunRestrictedTitle
        case .signedOut: .firstRunSignedOutTitle
        case .connecting: .firstRunConnecting
        case .noSession: .firstRunNoSessionTitle
        case .privacy: .firstRunPrivacyTitle
        case .offline: .firstRunOfflineTitle
        case .unavailable: .firstRunUnavailableTitle
        case .noSubscription: .firstRunNoSubscriptionTitle
        }
    }

    var message: L10n? {
        switch self {
        case .welcome: .firstRunWelcomeMessage
        case .permissionDenied: .firstRunDeniedMessage
        case .permissionRestricted: .firstRunRestrictedMessage
        case .signedOut: .firstRunSignedOutMessage
        case .connecting: nil
        case .noSession: .firstRunNoSessionMessage
        case .privacy: .firstRunPrivacyMessage
        case .offline: .firstRunOfflineMessage
        case .unavailable: .firstRunUnavailableMessage
        case .noSubscription: .firstRunNoSubscriptionMessage
        }
    }

    var symbol: String {
        switch self {
        case .welcome, .connecting: "music.note"
        case .permissionDenied: "lock"
        case .permissionRestricted: "lock.shield"
        case .signedOut, .noSession: "person.crop.circle"
        case .privacy: "hand.raised"
        case .offline: "wifi.slash"
        case .unavailable: "exclamationmark.icloud"
        case .noSubscription: "music.note.list"
        }
    }

    /// La primera es la que se hace con Intro.
    var actions: [FirstRunAction] {
        switch self {
        case .welcome: [.requestPermission]
        case .permissionDenied: [.openPrivacySettings, .checkAgain]
        case .permissionRestricted: [.checkAgain]
        case .signedOut: [.signIn]
        case .connecting: []
        case .noSession: [.openAccountSettings, .retry]
        case .privacy: [.openMusic, .retry]
        case .offline, .unavailable: [.retry]
        case .noSubscription: [.continueAnyway]
        }
    }
}

/// Una pantalla de la primera ejecución: qué pasa y qué se puede hacer.
struct FirstRunScreen: View {
    let step: FirstRunStep
    let model: FirstRunModel

    @Environment(\.openURL) private var openURL
    @Environment(\.textScale) private var textScale

    var body: some View {
        // Con el texto ampliado puede no caber en la ventana más baja: entonces se desplaza la
        // explicación y los botones se quedan abajo, a la vista.
        ViewThatFits(in: .vertical) {
            content(withActions: true).padding(24)
            ScrollView { content(withActions: false).padding(24).frame(maxWidth: .infinity) }
                .safeAreaBar(edge: .bottom) { actions.padding(.vertical, 16) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            // Para las capturas: es una pantalla terminada.
            AfterCommit.run { PaintMonitor.shared.painted(.content) }
        }
    }

    @ViewBuilder private func content(withActions: Bool) -> some View {
        if step == .connecting {
            ProgressView { Text(verbatim: step.title.text).prestoFont(.body) }
        } else {
            ContentUnavailableView {
                Label { Text(verbatim: step.title.text).prestoFont(.unavailable).accessibilityAddTraits(.isHeader) } icon: { Image(systemName: step.symbol) }
            } description: {
                if let message = model.message(for: step) { Text(verbatim: message.text).prestoFont(.unavailable).fixedSize(horizontal: false, vertical: true) }
            } actions: {
                if withActions { actions }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if step != .connecting {
            VStack(spacing: 10) {
                ForEach(Array(step.actions.enumerated()), id: \.element) { index, action in
                    button(action, isDefault: index == 0)
                }
                // Ocupa su sitio siempre: los botones no saltan al empezar a esperar.
                ProgressView().controlSize(.small).opacity(model.isBusy ? 1 : 0).accessibilityHidden(!model.isBusy)
            }
            .controlSize(textScale < 1.5 ? .large : .extraLarge)
            .disabled(model.isBusy)
        }
    }

    @ViewBuilder private func button(_ action: FirstRunAction, isDefault: Bool) -> some View {
        // La letra va en el texto: a la de un botón del sistema no le llega la de fuera.
        let button = Button { action.perform(model, open: openURL) } label: { Text(verbatim: action.title.text).prestoFont(.body) }
        if isDefault {
            button.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}
