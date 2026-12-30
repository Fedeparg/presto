import SwiftUI

/// Altavoz de la cápsula. Al pulsarlo se abre a su lado el deslizador; otro clic lo cierra.
/// No se muestra si el volumen no se puede controlar.
struct VolumeControl: View {
    let player: PlayerBarModel
    let root: RootModel

    var body: some View {
        if player.canChangeVolume, let volume = player.volume {
            let _ = BodyCount.add("VolumeControl")
            HStack(spacing: 4) {
                if root.isVolumeExpanded {
                    Slider(value: Binding { player.volume ?? volume } set: { player.setVolume($0) }, in: 0...1)
                        .controlSize(.mini)
                        .labelsHidden()
                        .frame(width: 92)
                        .accessibilityLabel(L10n.volume.text)
                }
                PlayerButton(label: .volume, symbol: Self.symbol(for: volume), size: 14) { root.isVolumeExpanded.toggle() }
            }
        }
    }

    static func symbol(for volume: Double) -> String {
        switch volume {
        case ...0: "speaker.slash.fill"
        case ..<0.34: "speaker.wave.1.fill"
        case ..<0.67: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }
}
