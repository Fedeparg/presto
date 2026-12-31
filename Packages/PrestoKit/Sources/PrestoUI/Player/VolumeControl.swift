import SwiftUI

/// Altavoz de la cápsula. Al pulsarlo se abre a su lado el deslizador; otro clic lo cierra. Con el teclado o con
/// VoiceOver, el foco pasa al deslizador, que está antes que el altavoz y nadie lo buscaría ahí; al cerrarlo, vuelve.
/// Funciona desde que se abre la app, suene algo o no. Si el sistema no deja controlar el volumen
/// sale desactivado en su sitio: así la cápsula no cambia de disposición.
struct VolumeControl: View {
    let player: PlayerBarModel
    let root: RootModel

    enum Part { case button, slider }
    @FocusState private var focus: Part?
    @AccessibilityFocusState private var spokenFocus: Part?

    var body: some View {
        let _ = BodyCount.add("VolumeControl")
        let volume = player.canChangeVolume ? player.volume : nil
        HStack(spacing: 4) {
            if let volume, root.isVolumeExpanded {
                Slider(value: Binding { player.volume ?? volume } set: { player.setVolume($0) }, in: 0...1)
                    .controlSize(.mini)
                    .labelsHidden()
                    .frame(width: 92)
                    .accessibilityLabel(L10n.volume.text)
                    .accessibilityValue(PlayerSpeech.volume(player.volume ?? volume))
                    .focused($focus, equals: .slider)
                    .accessibilityFocused($spokenFocus, equals: .slider)
                    .onAppear(perform: followFocus)
                    .transition(PlayerMotion.volumeTransition)
            }
            // Dice el volumen, que es lo que enseña el símbolo, y no si el deslizador está abierto.
            PlayerButton(label: .volume, symbol: Self.symbol(for: volume ?? 1), size: 14, value: volume.map(PlayerSpeech.volume) ?? "", hint: L10n.volumeHint.text, action: volume == nil ? nil : toggle)
                .focused($focus, equals: .button)
                .accessibilityFocused($spokenFocus, equals: .button)
        }
        .onChange(of: root.isVolumeExpanded) { if !root.isVolumeExpanded { followFocus() } }
    }

    private func followFocus() {
        focus = Self.focus(from: focus, isExpanded: root.isVolumeExpanded)
        spokenFocus = Self.focus(from: spokenFocus, isExpanded: root.isVolumeExpanded)
    }

    /// Adónde va el foco al abrir o cerrar el deslizador. Si no estaba en el volumen (se ha pulsado con el ratón), se
    /// queda donde esté.
    static func focus(from part: Part?, isExpanded: Bool) -> Part? {
        guard part != nil else { return nil }
        return isExpanded ? .slider : .button
    }

    private func toggle() { root.isVolumeExpanded.toggle() }

    static func symbol(for volume: Double) -> String {
        switch volume {
        case ...0: "speaker.slash.fill"
        case ..<0.34: "speaker.wave.1.fill"
        case ..<0.67: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }
}
