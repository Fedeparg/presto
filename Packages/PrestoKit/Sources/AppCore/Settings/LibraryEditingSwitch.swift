import Foundation
import PrestoUI

/// Enciende y apaga la edición de la biblioteca con la app abierta, como diga Ajustes.
///
/// `LibraryEditor` nace encendido o apagado y así se queda. Por eso hay dos, y se pone uno u otro en
/// `LivePageSource`, que es a quien preguntan los menús. Lo que ya se había pedido al apagarla se termina
/// de enviar: el usuario lo vio hecho.
@MainActor
final class LibraryEditingSwitch {
    let setting: SwitchSetting
    private let pages: LivePageSource
    private let makeEditor: @MainActor (_ isEnabled: Bool) -> LibraryEditor
    /// El que no está puesto. No hay hasta que se cambia por primera vez.
    private var spare: LibraryEditor?
    private var relay: Task<Void, Never>?

    init(environment: [String: String], defaults: UserDefaults = .standard, pages: LivePageSource, makeEditor: @escaping @MainActor (_ isEnabled: Bool) -> LibraryEditor) {
        self.pages = pages
        self.makeEditor = makeEditor
        setting = SwitchSetting(key: SwitchSetting.libraryEditingKey, lock: Self.lock(environment), defaults: defaults)
        pages.editor = makeEditor(setting.isOn)
        setting.onChange = { [weak self] in self?.apply($0) }
    }

    /// Lo mismo que decide `LibraryEditor.writesAllowed`, y además por qué. `nil`: decide el usuario.
    static func lock(_ environment: [String: String]) -> SwitchSetting.Lock? {
        let isAllowed = LibraryEditor.writesAllowed(environment)
        if ["0", "1"].contains(environment[LibraryEditor.environmentKey]) { return .variable(LibraryEditor.environmentKey, isOn: isAllowed) }
        return isAllowed ? nil : .unattended
    }

    private func apply(_ isOn: Bool) {
        let previous = pages.editor
        let next = spare ?? makeEditor(isOn)
        spare = previous
        pages.editor = next
        // Los avisos, también los del reproductor, salen por el editor que esté puesto, y la ventana sigue
        // escuchando al que había cuando se abrió.
        relay?.cancel()
        guard let previous else { return }
        let notices = next.hub.notices()
        relay = Task { for await notice in notices { previous.hub.send(notice.message) } }
    }
}
