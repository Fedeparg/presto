import SwiftUI

/// El panel de la letra sobre la parte derecha de la página, como el de la cola: sin cambiar su
/// tamaño. Cerrado no existe, así que no ocupa memoria ni trabaja.
struct LyricsPanelOverlay: View {
    let player: PlayerBarModel
    let root: RootModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // A pantalla completa la letra ya se ve: dos a la vez trabajarían el doble.
            if root.isLyricsVisible, !root.isLyricsFullScreen {
                LyricsPanel(player: player, root: root)
                    .transition(PlayerMotion.panelTransition(reduceMotion: reduceMotion))
            }
        }
        .animation(PlayerMotion.panel, value: root.isLyricsVisible)
    }
}

struct LyricsPanel: View {
    let player: PlayerBarModel
    let root: RootModel

    static let width = QueuePanel.width

    var body: some View {
        LyricsContent(player: player, root: root, style: .panel)
            .frame(width: Self.width)
            .overlay(alignment: .bottomTrailing) {
                Button { root.toggleLyricsFullScreen() } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .floatingGlass(.circle, isInteractive: true)
                .help(L10n.fullScreenLyrics.text)
                .accessibilityLabel(L10n.fullScreenLyrics.text)
                .padding(10)
            }
            .background(alignment: .leading) { Rectangle().fill(.separator).frame(width: 0.5).ignoresSafeArea() }
            .panelMaterial()
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.lyrics.text)
    }
}
