import Observation
import SwiftUI

/// Un videoclip que se puede abrir.
public struct VideoItem: Hashable, Sendable, Identifiable {
    /// El del catálogo o el de la biblioteca, según de dónde salga.
    public var id: String
    /// El del catálogo, si se sabe ya. Es el único que sabe reproducir Apple.
    public var catalogID: String?
    public var title: String
    public var artist: String

    public init(id: String, catalogID: String? = nil, title: String, artist: String = "") {
        self.id = id
        self.catalogID = catalogID
        self.title = title
        self.artist = artist
    }
}

public enum VideoPhase: Hashable, Sendable {
    case loading, playing, paused, ended
    /// No se puede ver, con el motivo ya escrito para el usuario.
    case failed(message: String)

    /// Para el botón: con un vídeo cargando se enseña «pausar», que es lo que se ha pedido.
    var isRunning: Bool { self == .playing || self == .loading }
}

/// Órdenes de la ventana de vídeo a la app.
public struct VideoActions {
    public var play: @MainActor () -> Void = {}
    public var pause: @MainActor () -> Void = {}
    /// Segundos desde el principio.
    public var seek: @MainActor (Double) -> Void = { _ in }
    public var setVolume: @MainActor (Double) -> Void = { _ in }
    public var retry: @MainActor () -> Void = {}
    /// Se va a abrir en la app Música: hay que pausarlo aquí. Devuelve adónde ir, y lo abre la ventana.
    public var openInMusic: @MainActor () -> URL? = { nil }
    /// La ventana se ha cerrado: hay que soltar el motor de vídeo.
    public var close: @MainActor () -> Void = {}

    public init() {}
}

/// Lo que pinta la ventana de vídeo. Lo escribe la app.
@MainActor
@Observable
public final class VideoPlayerModel {
    public private(set) var item: VideoItem?
    public private(set) var phase = VideoPhase.loading
    public private(set) var volume = 1.0
    /// La vista donde se pinta el vídeo. Solo existe con la ventana abierta.
    public var surface: NSView?
    /// Cambia cada vez que se pide un vídeo: la ventana se abre o pasa delante.
    private(set) var presentation = 0
    private(set) var clock = PlaybackClock(position: 0, date: .now, duration: nil, isRunning: false)
    public internal(set) var isFullScreen = false
    /// Tapada del todo o minimizada, la línea de tiempo se para.
    var isWindowVisible = true
    @ObservationIgnored public var actions = VideoActions()

    /// Lo que puede separarse el reloj de lo que dice el reproductor sin corregirlo. Así la ventana no se
    /// repinta con cada aviso, que llegan varios por segundo.
    private static let tolerance = 0.75
    static let skipSeconds = 10.0
    static let volumeStep = 1.0 / 16

    public init() {}

    /// Segundos vistos ahora mismo, según lo que enseña la ventana.
    public var position: Double { clock.elapsed(at: .now) }
    /// Segundos. `nil` hasta que se sabe.
    public var duration: Double? { clock.duration }

    /// Enseña la ventana con este vídeo, cargando.
    public func present(_ item: VideoItem, volume: Double) {
        self.item = item
        self.volume = volume
        phase = .loading
        clock = PlaybackClock(position: 0, date: .now, duration: nil, isRunning: false)
        presentation += 1
    }

    /// Ya no hay vídeo. Si la ventana sigue abierta, se cierra.
    public func dismiss() {
        surface = nil
        item = nil
        isFullScreen = false
    }

    /// Lo último que se sabe del reproductor.
    public func update(phase: VideoPhase, position: Double, duration: Double?, at date: Date = .now) {
        if phase != self.phase { self.phase = phase }
        let new = PlaybackClock(position: position, date: date, duration: duration, isRunning: phase == .playing)
        let isSame = new.isRunning == clock.isRunning && new.duration == clock.duration
        if !isSame || abs(clock.elapsed(at: date) - position) > Self.tolerance { clock = new }
    }

    /// El volumen ha cambiado fuera de esta ventana. No da ninguna orden: quien lo dice ya lo ha puesto.
    public func show(volume: Double) {
        let volume = min(max(volume, 0), 1)
        if volume != self.volume { self.volume = volume }
    }

    // MARK: Órdenes de la interfaz

    var canControl: Bool {
        guard item != nil else { return false }
        if case .failed = phase { return false }
        return true
    }
    var canSeek: Bool { canControl && clock.duration != nil }

    public func togglePlayPause() {
        guard canControl else { return }
        if phase.isRunning {
            pause()
        } else {
            if phase == .ended { seek(toSeconds: 0) }
            show(.playing)
            actions.play()
        }
    }

    /// Para el vídeo, esté como esté. Es lo que tiene que usar quien no viene del botón: si ya lo han pausado
    /// desde fuera, alternar lo pondría en marcha.
    public func pause() {
        guard canControl else { return }
        // El botón cambia en el acto; si Apple dice otra cosa, se corrige con su aviso.
        if phase.isRunning { show(.paused) }
        actions.pause()
    }

    public func seek(toSeconds seconds: Double) {
        guard canSeek, let duration = clock.duration else { return }
        let seconds = min(max(seconds, 0), duration)
        clock.position = seconds
        clock.date = .now
        actions.seek(seconds)
    }

    func seek(toFraction fraction: Double) {
        if let duration = clock.duration { seek(toSeconds: fraction * duration) }
    }

    func skip(_ seconds: Double) { seek(toSeconds: position + seconds) }

    /// Con VoiceOver: los mismos pasos que en las canciones.
    func step(by steps: Double) {
        if let length = clock.stepLength { skip(steps * length) }
    }

    func setVolume(_ value: Double) {
        let value = min(max(value, 0), 1)
        guard value != volume else { return }
        volume = value
        actions.setVolume(value)
    }

    func changeVolume(steps: Double) { setVolume(volume + steps * Self.volumeStep) }

    /// - Parameter open: el `openURL` del entorno.
    func openInMusic(with open: OpenURLAction) {
        if let address = actions.openInMusic() { open(address) }
    }

    private func show(_ phase: VideoPhase) {
        let now = Date.now
        clock = PlaybackClock(position: clock.elapsed(at: now), date: now, duration: clock.duration, isRunning: phase == .playing)
        self.phase = phase
    }
}
