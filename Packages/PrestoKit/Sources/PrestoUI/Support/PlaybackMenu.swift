import SwiftUI

/// Moverse por la canción desde el menú, con los atajos de Música.
enum SeekCommand: CaseIterable {
    case forward, backward

    var title: L10n { self == .forward ? .seekForward : .seekBackward }
    var key: KeyEquivalent { self == .forward ? .rightArrow : .leftArrow }
    /// Segundos que se mueve; negativos, hacia atrás.
    var seconds: TimeInterval { self == .forward ? 10 : -10 }

    @MainActor func perform(on player: PlayerBarModel?) { player?.skip(by: seconds) }
}

/// Los extremos del volumen, con los atajos de Música.
enum VolumeExtreme: CaseIterable {
    case maximum, minimum

    var title: L10n { self == .maximum ? .volumeMaximum : .volumeMinimum }
    var key: KeyEquivalent { self == .maximum ? .upArrow : .downArrow }
    var volume: Double { self == .maximum ? 1 : 0 }
}

/// Va detrás de subir y bajar el volumen, y aparte de la canción: no cambia con ella.
struct VolumeExtremesMenu: View {
    let player: PlayerBarModel?

    var body: some View {
        ForEach(VolumeExtreme.allCases, id: \.self) { extreme in
            Button(extreme.title.text) { player?.setVolume(extreme.volume) }
                .keyboardShortcut(extreme.key, modifiers: [.command, .shift])
                .disabled(player?.canChangeVolume != true)
        }
    }
}

/// Órdenes del menú «Controles» que dependen de la canción: moverse por ella, aleatorio y repetir.
/// Va aparte para que al cambiar de canción no se rehagan los demás menús.
struct PlaybackMenu: View {
    let player: PlayerBarModel?

    var body: some View {
        let now = player?.nowPlaying
        let isFixed = now == nil || now?.isLive == true
        ForEach(SeekCommand.allCases, id: \.self) { command in
            Button(command.title.text) { command.perform(on: player) }
                .keyboardShortcut(command.key, modifiers: [.command, .option])
                .disabled(player?.canSkip != true)
        }
        Divider()
        Toggle(L10n.shuffle.text, isOn: Binding { now?.isShuffled == true } set: { _ in player?.actions.toggleShuffle?() })
            .disabled(isFixed || player?.actions.toggleShuffle == nil)
        Toggle(L10n.repeatMode.text, isOn: Binding { now.map { $0.repeatMode != .off } ?? false } set: { _ in player?.actions.cycleRepeat?() })
            .disabled(isFixed || player?.actions.cycleRepeat == nil)
    }
}

extension PlayerBarModel {
    var canSkip: Bool { actions.seek != nil && nowPlaying?.isLive == false && nowPlaying?.clock.duration != nil }

    /// Se mueve por la canción sin salirse de ella.
    func skip(by seconds: TimeInterval, at date: Date = .now) {
        guard canSkip, let clock = nowPlaying?.clock, let duration = clock.duration else { return }
        seek(to: (clock.elapsed(at: date) + seconds) / duration)
    }
}
