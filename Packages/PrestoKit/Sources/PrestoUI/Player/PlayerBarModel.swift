import Foundation
import Observation

/// Lo que suena, tal como lo pinta la barra del reproductor.
public struct NowPlaying: Hashable, Sendable {
    public enum RepeatMode: Hashable, Sendable { case off, all, one }

    /// Identificador de lo que suena.
    public var id: String
    public var title: String
    public var artist: String
    public var album: String?
    public var artwork: ArtworkSpec?
    public var isPlaying: Bool
    /// Segundos reproducidos en el instante `positionDate`. Mientras suena, la barra avanza
    /// sola a partir de ahí: basta con actualizarlo al pausar, saltar o cambiar de canción.
    public var position: TimeInterval
    public var positionDate: Date
    /// `nil` en la radio en directo.
    public var duration: TimeInterval?
    public var isShuffled: Bool
    public var repeatMode: RepeatMode

    public init(id: String, title: String, artist: String, album: String? = nil, artwork: ArtworkSpec? = nil, isPlaying: Bool, position: TimeInterval = 0, positionDate: Date = .now, duration: TimeInterval? = nil, isShuffled: Bool = false, repeatMode: RepeatMode = .off) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.artwork = artwork
        self.isPlaying = isPlaying
        self.position = position
        self.positionDate = positionDate
        self.duration = duration
        self.isShuffled = isShuffled
        self.repeatMode = repeatMode
    }

    /// Parte reproducida, de 0 a 1, en un instante dado.
    public func progress(at date: Date) -> Double {
        guard let duration, duration > 0 else { return 0 }
        let elapsed = position + (isPlaying ? max(0, date.timeIntervalSince(positionDate)) : 0)
        return min(max(elapsed / duration, 0), 1)
    }
}

/// Acciones de la barra. Las que son `nil` salen desactivadas.
public struct PlayerBarActions {
    public typealias Action = @MainActor () -> Void

    public var togglePlayPause: Action?
    public var next: Action?
    public var previous: Action?
    public var toggleShuffle: Action?
    public var cycleRepeat: Action?
    /// Salta a una parte de la canción, de 0 a 1.
    public var seek: (@MainActor (Double) -> Void)?
    public var showLyrics: Action?
    public var showQueue: Action?
    public var showOutput: Action?
    public var showVolume: Action?
    public var showMore: Action?

    public init(togglePlayPause: Action? = nil, next: Action? = nil, previous: Action? = nil, toggleShuffle: Action? = nil, cycleRepeat: Action? = nil, seek: (@MainActor (Double) -> Void)? = nil, showLyrics: Action? = nil, showQueue: Action? = nil, showOutput: Action? = nil, showVolume: Action? = nil, showMore: Action? = nil) {
        self.togglePlayPause = togglePlayPause
        self.next = next
        self.previous = previous
        self.toggleShuffle = toggleShuffle
        self.cycleRepeat = cycleRepeat
        self.seek = seek
        self.showLyrics = showLyrics
        self.showQueue = showQueue
        self.showOutput = showOutput
        self.showVolume = showVolume
        self.showMore = showMore
    }
}

/// Modelo de la barra del reproductor. Solo la barra lo observa: cambiarlo no repinta la página.
@MainActor
@Observable
public final class PlayerBarModel {
    /// `nil` cuando no hay nada cargado; la barra no se muestra.
    public var nowPlaying: NowPlaying?
    @ObservationIgnored public var actions: PlayerBarActions

    public init(nowPlaying: NowPlaying? = nil, actions: PlayerBarActions = PlayerBarActions()) {
        self.nowPlaying = nowPlaying
        self.actions = actions
    }
}
