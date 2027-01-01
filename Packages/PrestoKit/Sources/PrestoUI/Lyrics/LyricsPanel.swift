import SwiftUI

/// El panel de la letra, en la misma columna lateral que la cola. Cerrado no existe, así que no
/// ocupa memoria ni trabaja.
///
/// Sin fondo propio, como en Música: el color lo pone la página que tenga debajo, no lo que suena.
struct LyricsPanelOverlay: View {
    let player: PlayerBarModel
    let root: RootModel

    var body: some View {
        // A pantalla completa la letra ya se ve: dos a la vez trabajarían el doble.
        if root.isLyricsVisible || root.leavingPanel == .lyrics, !root.isLyricsFullScreen {
            LyricsPanel(player: player, root: root)
        }
    }
}

struct LyricsPanel: View {
    let player: PlayerBarModel
    let root: RootModel

    static let width = QueuePanel.width

    var body: some View {
        AfterFirstFrame { LyricsContent(player: player, root: root, style: .panel) }
            .frame(maxWidth: .infinity)
            .modifier(LyricsCorner(player: player) { root.toggleLyricsFullScreen() })
            .panelMaterial()
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.lyrics.text)
    }
}

/// Los botones de la esquina, en el panel y en el minirreproductor: pasar a la pantalla completa, donde la haya, y
/// traducción y pronunciación, si la letra las trae.
///
/// Tapan el final de los versos, así que solo se ven con el ratón encima o con el foco del teclado. Con VoiceOver o
/// Control por botón están siempre, y las órdenes siguen en el menú Visualización.
struct LyricsCorner: ViewModifier {
    let player: PlayerBarModel
    var expand: (() -> Void)?

    private enum Item { case expand, extras }

    @State private var isHovering = false
    @FocusState private var focus: Item?
    @Environment(\.accessibilityVoiceOverEnabled) private var usesVoiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var usesSwitchControl

    /// Con 0 dejarían de existir para el tabulador y para VoiceOver.
    static func opacity(isHovering: Bool, hasFocus: Bool, usesAssistiveControl: Bool) -> Double {
        isHovering || hasFocus || usesAssistiveControl ? 1 : 0.001
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 6) {
                    if let expand {
                        Button(action: expand) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.circle)
                            .focused($focus, equals: .expand)
                            .help(L10n.fullScreenLyrics.text)
                            .accessibilityLabel(L10n.fullScreenLyrics.text)
                    }
                    LyricsExtrasButton(player: player).focused($focus, equals: .extras)
                }
                .opacity(Self.opacity(isHovering: isHovering, hasFocus: focus != nil, usesAssistiveControl: usesVoiceOver || usesSwitchControl))
                .animation(Motion.replace, value: isHovering || focus != nil)
                .padding(10)
            }
            .modifier(HoverReader(isHovering: $isHovering))
    }
}
