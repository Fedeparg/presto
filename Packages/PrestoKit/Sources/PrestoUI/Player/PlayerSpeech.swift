import Foundation

/// Lo que VoiceOver dice del reproductor. Aparte de las vistas para poder probarlo.
enum PlayerSpeech {
    /// Estado de un botón que se queda encendido.
    static func toggle(_ isOn: Bool) -> String { (isOn ? L10n.on : .off).text }

    static func repeatMode(_ mode: NowPlaying.RepeatMode) -> String {
        switch mode {
        case .off: L10n.off.text
        case .all: L10n.repeatAll.text
        case .one: L10n.repeatOne.text
        }
    }

    /// «Título, artista, álbum», o que no hay nada.
    static func song(title: String?, artist: String? = nil, album: String? = nil) -> String {
        guard let title else { return L10n.notPlaying.text }
        return list([title, artist, album])
    }

    static func status(isPlaying: Bool, isLoading: Bool, isLive: Bool) -> String {
        let status = !isPlaying ? L10n.paused : isLoading ? .loading : .playing
        return list([status.text, isLive ? L10n.live.text.localizedLowercase : nil])
    }

    /// «1 minuto y 23 segundos de 3 minutos y 45 segundos». Leído tal cual, «1:23» parece una hora.
    static func position(elapsed: Int, duration: Int) -> String {
        L10n.positionOf.text(TrackSpeech.spoken(milliseconds: elapsed * 1000), TrackSpeech.spoken(milliseconds: duration * 1000))
    }

    static func volume(_ volume: Double) -> String { min(max(volume, 0), 1).formatted(.percent.precision(.fractionLength(0))) }

    static func entry(_ entry: QueueEntry) -> String {
        list([entry.title, entry.isExplicit ? L10n.explicit.text : nil, entry.artist, entry.album, entry.durationMs.map(TrackSpeech.spoken(milliseconds:))])
    }

    private static func list(_ parts: [String?]) -> String { parts.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ") }
}

/// `PlayerSpeech.position` como formato: SwiftUI no lo aplica hasta que alguien lee el texto. La posición cambia
/// dos veces por segundo mientras suena, y sin VoiceOver nadie la lee.
struct PlayerPositionFormat: FormatStyle {
    struct Input: Hashable {
        var elapsed = 0
        /// `nil`: una emisora, que no tiene posición que decir.
        var duration: Int?
    }

    func format(_ input: Input) -> String { input.duration.map { PlayerSpeech.position(elapsed: input.elapsed, duration: $0) } ?? "" }
}

/// `PlayerSpeech.entry`, igual: solo si alguien la lee.
struct QueueEntryFormat: FormatStyle {
    func format(_ entry: QueueEntry) -> String { PlayerSpeech.entry(entry) }
}
