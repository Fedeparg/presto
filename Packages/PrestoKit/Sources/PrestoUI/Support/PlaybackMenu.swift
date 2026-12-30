import SwiftUI

/// Órdenes del menú «Controles» que dependen de la canción: moverse por ella, aleatorio y repetir.
/// Va aparte para que al cambiar de canción no se rehagan los demás menús.
struct PlaybackMenu: View {
    let player: PlayerBarModel?

    /// Segundos que se avanza o se retrocede con ⌥⌘→ y ⌥⌘←.
    static let step: TimeInterval = 10

    var body: some View {
        let now = player?.nowPlaying
        let isFixed = now == nil || now?.isLive == true
        Button(L10n.seekForward.text) { player?.skip(by: Self.step) }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled(player?.canSkip != true)
        Button(L10n.seekBackward.text) { player?.skip(by: -Self.step) }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            .disabled(player?.canSkip != true)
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
