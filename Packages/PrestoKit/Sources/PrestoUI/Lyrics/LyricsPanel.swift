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

    var body: some View {
        LyricsContent(player: player, root: root, style: .panel)
            .frame(maxWidth: .infinity)
            .modifier(PanelButtons(player: player) { root.toggleLyricsFullScreen() })
            .background { ArtworkTint(artwork: player.nowPlaying?.artwork) }
            .panelMaterial()
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.lyrics.text)
    }
}

/// Los botones de la esquina: pasar a la pantalla completa y, si la letra los trae, traducción y pronunciación.
///
/// El primero tapa la letra, así que solo se ve con el ratón sobre el panel o con el foco del teclado; para
/// VoiceOver está siempre, y la orden sigue en el menú. El otro se ve siempre: dice que hay algo más que leer.
private struct PanelButtons: ViewModifier {
    let player: PlayerBarModel
    let action: () -> Void

    @State private var isHovering = false
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverEnabled

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 6) {
                    Button(action: action) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .focused($isFocused)
                        .help(L10n.fullScreenLyrics.text)
                        .accessibilityLabel(L10n.fullScreenLyrics.text)
                        // Con 0 dejaría de existir para el tabulador y para VoiceOver.
                        .opacity(isHovering || isFocused || isVoiceOverEnabled ? 1 : 0.001)
                        .animation(Motion.replace, value: isHovering || isFocused)
                    LyricsExtrasButton(player: player)
                }
                .padding(10)
            }
            .onHover { isHovering = $0 }
    }
}
