import SwiftUI

/// «Obtener información», en el menú de una canción, un vídeo, un álbum o una playlist: el del clic derecho,
/// el de «…» y el de la barra de menús, que es el que lleva ⌘I. Para lo demás no sale. Su sitio lo dice `MenuKind.order`.
struct InfoMenuItem: View {
    static let key: KeyEquivalent = "i"

    let target: LibraryTarget?
    let root: RootModel?
    /// En la barra de menús: lleva el atajo y, sin nada de lo que informar, sale apagada.
    var hasShortcut = false

    private var isOffered: Bool { root != nil && target?.hasInfo == true }

    var body: some View {
        if isOffered || hasShortcut {
            Button(L10n.getInfo.text) { if let root, let target { root.showInfo(of: target) } }
            .keyboardShortcut(hasShortcut ? KeyboardShortcut(Self.key, modifiers: .command) : nil)
            .disabled(!isOffered)
        }
    }
}

/// El panel, como hoja de la ventana: se cierra con su botón, con Intro y con Escape.
struct InfoSheet: ViewModifier {
    let root: RootModel

    @Environment(\.textScale) private var textScale

    func body(content: Content) -> some View {
        let info = root.info
        // Leído aquí, para que la ventana se entere cuando cambie.
        let isPresented = info.isPresented
        content.sheet(isPresented: Binding { isPresented } set: { if !$0 { info.close() } }) {
            // La hoja es otra ventana: el tamaño del texto se le da a mano.
            InfoPanel(model: info).environment(\.textScale, textScale)
        }
    }
}
