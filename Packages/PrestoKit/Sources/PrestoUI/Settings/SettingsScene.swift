import SwiftUI

/// La ventana de Ajustes del sistema. Declararla pone «Ajustes…» (⌘,) en el menú de la app y hace que
/// `openSettings()`, que es lo que llama la cuenta de la barra lateral, abra esta ventana.
public struct PrestoSettingsScene: Scene {
    private let model: SettingsModel

    public init(model: SettingsModel) { self.model = model }

    public var body: some Scene {
        Settings {
            SettingsView(model: model)
                .background { TextSizeAlternateKey() }
                .modifier(TextSizing())
                // Se repite en cada ventana: ver `RootView`.
                .allowsWindowActivationEvents(UIAutomation.acceptsGesturesWhileInactive ? true : nil)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: SettingsView.width(textScale: 1), height: SettingsView.idealHeight(hasCrossfade: model.crossfade.isAvailable))
    }
}
