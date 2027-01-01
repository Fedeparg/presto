import Lyrics
import Observation

/// Cómo está la letra de la canción que suena.
public enum LyricsState: Sendable {
    case loading
    /// La canción no tiene letra, o lo que suena no puede tenerla.
    case unavailable
    /// No se ha podido pedir.
    case failed
    /// Estática o sincronizada, según `Lyrics.timing`.
    case ready(Lyrics)
}

/// La letra que pinta el panel. La escribe la app (`PlayerBarModel.lyrics`) y solo la observa la
/// vista de la letra, así que cambiarla no repinta ni la barra ni la página.
@MainActor
@Observable
public final class LyricsModel {
    public private(set) var state: LyricsState = .loading
    /// Entrada de la cola (`NowPlaying.id`) a la que corresponde `state`.
    public private(set) var entryID: String?
    /// Las ventanas que pueden enseñarla.
    enum Viewer { case mainWindow, miniPlayer, nowPlayingWindow }
    /// Las que la enseñan. Hay una sola letra para todas.
    @ObservationIgnored var viewers: Set<Viewer> = []
    /// Hay una vista de la letra abierta.
    public var isPresented: Bool { !viewers.isEmpty }

    public init() {}

    /// Con la letra cerrada no guarda nada.
    public func show(_ state: LyricsState, for entryID: String?) {
        guard isPresented else { return }
        self.state = state
        self.entryID = entryID
    }

    /// Suelta la letra.
    func clear() {
        state = .loading
        entryID = nil
    }
}
