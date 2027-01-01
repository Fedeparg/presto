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

/// Moverse por la canción.
struct SeekMenu: View {
    let player: PlayerBarModel?

    var body: some View {
        ForEach(SeekCommand.allCases, id: \.self) { command in
            Button(command.title.text) { command.perform(on: player) }
                .keyboardShortcut(command.key, modifiers: [.command, .option])
                .disabled(player?.canSkip != true)
        }
    }
}

/// Aleatorio y repetir: en el menú «Controles» y en el «…» del minirreproductor.
struct PlaybackOrderMenu: View {
    let player: PlayerBarModel?
    /// En la barra de menús, como en Música: los dos son submenús, con su icono.
    var isInBar = false

    var body: some View {
        let now = player?.nowPlaying
        let isFixed = now == nil || now?.isStation == true
        let isShuffled = Binding { now?.isShuffled == true } set: { if $0 != (now?.isShuffled == true) { player?.actions.toggleShuffle?() } }
        Group {
            if isInBar {
                Picker(selection: isShuffled) {
                    Text(verbatim: L10n.shuffleOn.text).tag(true)
                    Text(verbatim: L10n.repeatChoiceOff.text).tag(false)
                } label: { Label(L10n.shuffle.text, systemImage: "shuffle") }
            } else {
                Toggle(L10n.shuffle.text, isOn: isShuffled)
            }
        }
        .disabled(isFixed || player?.actions.toggleShuffle == nil)
        // Un submenú con los tres modos, como en Música: una marca sola no dice si es la lista o la canción.
        Picker(selection: Binding { now?.repeatMode ?? .off } set: { player?.setRepeatMode($0) }) {
            ForEach(RepeatChoice.allCases, id: \.self) { choice in Text(verbatim: choice.title.text).tag(choice.mode) }
        } label: {
            if isInBar { Label(L10n.repeatMode.text, systemImage: "repeat") } else { Text(verbatim: L10n.repeatMode.text) }
        }
        .disabled(isFixed || player?.actions.cycleRepeat == nil)
    }
}

/// Los modos de repetición, con los nombres y el orden de Música.
enum RepeatChoice: CaseIterable {
    case off, all, one

    var mode: NowPlaying.RepeatDisplay {
        switch self {
        case .off: .off
        case .all: .all
        case .one: .one
        }
    }

    var title: L10n {
        switch self {
        case .off: .repeatChoiceOff
        case .all: .repeatChoiceAll
        case .one: .repeatChoiceOne
        }
    }
}

extension PlayerBarModel {
    /// El motor solo sabe pasar al modo siguiente: se le pide las veces que haga falta, contadas antes
    /// de empezar.
    func setRepeatMode(_ mode: NowPlaying.RepeatDisplay) {
        let modes = RepeatChoice.allCases.map(\.mode)
        guard let current = nowPlaying?.repeatMode, let from = modes.firstIndex(of: current), let to = modes.firstIndex(of: mode) else { return }
        for _ in 0..<(to - from + modes.count) % modes.count { cycleRepeat() }
    }

    var canSkip: Bool { actions.seek != nil && nowPlaying?.isLive == false && nowPlaying?.clock.duration != nil }

    /// Se mueve por la canción sin salirse de ella.
    func skip(by seconds: TimeInterval, at date: Date = .now) {
        guard canSkip, let clock = nowPlaying?.clock, let duration = clock.duration else { return }
        seek(to: (clock.elapsed(at: date) + seconds) / duration)
    }
}
