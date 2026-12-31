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
        guard let title else { return L10n.nothingPlaying.text }
        return list([title, artist, album])
    }

    static func status(isPlaying: Bool, isLoading: Bool, isLive: Bool) -> String {
        let status = !isPlaying ? L10n.paused : isLoading ? .loading : .playing
        return list([status.text, isLive ? L10n.live.text.localizedLowercase : nil])
    }

    /// «1:23 de 3:45».
    static func position(elapsed: String, duration: String) -> String { L10n.positionOf.text(elapsed, duration) }

    static func volume(_ volume: Double) -> String { min(max(volume, 0), 1).formatted(.percent.precision(.fractionLength(0))) }

    /// Lo que identifica una entrada de la cola. Lo demás lo dice `QueueEntrySpeech`.
    static func entry(_ entry: QueueEntry) -> String {
        list([entry.title, entry.isExplicit ? L10n.explicit.text : nil, entry.artist, entry.album])
    }

    /// «Artista — álbum».
    static func byline(_ entry: QueueEntry) -> String { [entry.artist, entry.album].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " — ") }

    /// La ayuda de una fila de la cola: entero lo que en ella puede salir cortado, y lo que dura.
    static func help(_ entry: QueueEntry) -> String {
        [entry.title, byline(entry), entry.durationMs.map(DurationText.format(milliseconds:)) ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func list(_ parts: [String?]) -> String { parts.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ") }
}
