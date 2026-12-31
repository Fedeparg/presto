import SwiftUI

/// El panel de la letra, en la misma columna lateral que la cola. Cerrado no existe, así que no
/// ocupa memoria ni trabaja.
struct LyricsPanelOverlay: View {
    let player: PlayerBarModel
    let root: RootModel

    var body: some View {
        // A pantalla completa la letra ya se ve: dos a la vez trabajarían el doble.
        if root.isLyricsVisible, !root.isLyricsFullScreen {
            LyricsPanel(player: player, root: root)
        }
    }
}

struct LyricsPanel: View {
    let player: PlayerBarModel
    let root: RootModel

    static let width = QueuePanel.width

    @PlayerClearance private var playerClearance

    var body: some View {
        LyricsContent(player: player, root: root, style: .panel)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottomTrailing) {
                Button { root.toggleLyricsFullScreen() } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .help(L10n.fullScreenLyrics.text)
                .accessibilityLabel(L10n.fullScreenLyrics.text)
                .padding(.trailing, 10)
                // En una ventana estrecha la barra del reproductor pasa por encima del panel.
                .padding(.bottom, playerClearance - 10)
            }
            .panelMaterial()
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.lyrics.text)
    }
}

/// El botón que pasa a la pantalla completa, arriba a la derecha. Tapa la letra, así que solo se ve con el
/// ratón sobre el panel o con el foco del teclado; para VoiceOver está siempre. La orden sigue en el menú.
private struct ExpandButton: ViewModifier {
    let action: () -> Void

    @State private var isHovering = false
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverEnabled

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                Button(action: action) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .focused($isFocused)
                    .help(L10n.fullScreenLyrics.text)
                    .accessibilityLabel(L10n.fullScreenLyrics.text)
                    // Con 0 dejaría de existir para el tabulador y para VoiceOver.
                    .opacity(isHovering || isFocused || isVoiceOverEnabled ? 1 : 0.001)
                    .animation(Motion.replace, value: isHovering || isFocused)
                    .padding(10)
            }
            .onHover { isHovering = $0 }
    }
}
