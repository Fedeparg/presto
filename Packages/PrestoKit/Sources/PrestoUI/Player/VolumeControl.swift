import SwiftUI

/// Altavoz de la cápsula. Al pulsarlo se abre a su lado el deslizador; otro clic lo cierra.
/// Si el volumen no se puede controlar, o aún no ha sonado nada y no se sabe, sale desactivado
/// en su sitio: así la cápsula no cambia de disposición con la primera canción.
struct VolumeControl: View {
    let player: PlayerBarModel
    let root: RootModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                    .transition(PlayerMotion.volumeTransition(reduceMotion: reduceMotion))
            }
            PlayerButton(label: .volume, symbol: Self.symbol(for: volume ?? 1), size: 14, isToggle: true, value: PlayerSpeech.toggle(root.isVolumeExpanded), action: volume == nil ? nil : toggle)
        }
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
