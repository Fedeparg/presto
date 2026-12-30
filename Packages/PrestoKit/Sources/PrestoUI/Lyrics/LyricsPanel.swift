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
