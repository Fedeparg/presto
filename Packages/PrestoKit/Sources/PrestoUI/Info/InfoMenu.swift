import SwiftUI

/// «Obtener información», en el menú de una canción, un vídeo, un álbum o una playlist: el del clic derecho,
/// el de «…» y el de la barra de menús, que es el que lleva ⌘I. Para lo demás no sale.
struct InfoMenuItem: View {
    static let symbol = "info.circle"
    static let key: KeyEquivalent = "i"

    let target: LibraryTarget?
    let root: RootModel?
    /// En la barra de menús: lleva el atajo y, sin nada de lo que informar, sale apagada.
    var hasShortcut = false
    /// Hay órdenes por encima: va separada de ellas.
    var isSeparated = true

    private var isOffered: Bool { root != nil && target?.hasInfo == true }

    var body: some View {
        if isOffered || hasShortcut {
            if isSeparated { Divider() }
            Button {
                if let root, let target { root.showInfo(of: target) }
            } label: {
                Label(L10n.getInfo.text, systemImage: Self.symbol)
            }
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
