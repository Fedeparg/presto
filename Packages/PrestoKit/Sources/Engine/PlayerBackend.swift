import Combine
import Foundation
@preconcurrency import MusicKit

/// Lo que `PlayerEngine` necesita del reproductor del sistema. Está separado para poder
/// probar el motor con uno de mentira.
@MainActor
protocol PlayerBackend: AnyObject {
    /// Algo ha cambiado en la cola o en el estado. Puede llegar varias veces por cambio.
    var onChange: (() -> Void)? { get set }

    var isPlaying: Bool { get }
    /// Posición extrapolada por el sistema. 0 en una emisora en directo.
    var time: TimeInterval { get }
    /// Lo mismo sin bloquear el hilo principal: justo después de un cambio, leer la posición
    /// espera al servicio de audio (medido: 30–50 ms).
    func sampleTime() async -> (position: TimeInterval, at: ContinuousClock.Instant)
    /// Cambia la posición sin bloquear el hilo principal (medido: 60–70 ms).
    func seek(to seconds: TimeInterval) async
    /// El servicio de audio se ha cerrado y ha perdido la cola.
    var hasLostQueue: Bool { get }
    var entryCount: Int { get }
    /// Identificador (del catálogo, aunque se diera uno de biblioteca) y título de cada entrada.
    var entryNames: [(id: String?, title: String)] { get }
    var currentIndex: Int? { get }
    /// Título y subtítulo de lo que suena según el sistema. En una emisora es lo único que hay.
    var currentTitle: (title: String, subtitle: String?)? { get }
    var repeatsCurrent: Bool { get set }

    func setQueue(_ tracks: [PlayableTrack], startingAt index: Int) throws
    /// Aplica todos los cambios de una vez, en orden, sin interrumpir lo que suena.
    func apply(_ edits: [QueueWindow.Edit]) throws
    func prepare() async throws
    func play() async throws
    func pause()
    func stop()
    func skipToNext() async throws
    func skipToPrevious() async throws
    func select(_ index: Int)

    var isVolumeControlAvailable: Bool { get }
    func setVolume(_ volume: Double)

    /// El reproductor del sistema sabe fundir una canción con la siguiente.
    var isCrossfadeAvailable: Bool { get }
    /// Segundos de fundido entre canciones, de 1 a 12; `nil`, sin fundido. El sistema lo lee al
    /// asignarle una cola: hay que pedirlo antes de `setQueue`.
    func setCrossfade(_ seconds: Double?)

    /// Motivo por el que no se puede reproducir nada, si lo hay.
    func accountProblem() async -> PlayerError?
}

/// Token de app para MusicKit. Sin cuenta de desarrollador el framework no puede pedir el
/// suyo, así que se le da el mismo que usa nuestro cliente de la API.
///
/// `@unchecked`: solo guarda un cierre `@Sendable` que no cambia, y el compilador no lo da por bueno porque
/// hereda de una clase de Apple que no está marcada como `Sendable`.
private final class ExternalTokenProvider: MusicUserTokenProvider, MusicDeveloperTokenProvider, @unchecked Sendable {
    private let token: @Sendable () async throws -> String

    init(_ token: @escaping @Sendable () async throws -> String) {
        self.token = token
        super.init()
    }

    func developerToken(options: MusicTokenRequestOptions) async throws -> String { try await token() }
}

@MainActor
final class MusicKitBackend: PlayerBackend {
    var onChange: (() -> Void)?

    // MusicKit no marca su reproductor como `Sendable`, pero sus métodos asíncronos no están
    // atados al hilo principal. Aquí se toca desde el principal, menos `playbackTime`: `sampleTime()`
    // lo lee y `seek(to:)` lo escribe desde otro hilo, para no bloquear la interfaz. Que eso se
    // pueda hacer no consta en la documentación de Apple: es una suposición, sostenida solo en que
    // se hace así desde la primera versión del motor sin que se haya visto un fallo.
    private nonisolated(unsafe) let player = ApplicationMusicPlayer.shared
    private let volumeControl = RelativeVolumeControl()
    private let crossfadeControl = CrossfadeControl()
    private var stateObserver: AnyCancellable?
    private var queueObserver: AnyCancellable?
    private let decoder = JSONDecoder()

    init(developerToken: @escaping @Sendable () async throws -> String) {
        MusicDataRequest.tokenProvider = ExternalTokenProvider(developerToken)
        stateObserver = player.state.objectWillChange.sink { [weak self] in self?.notify() }
    }

    /// Los avisos llegan antes del cambio y sin hilo garantizado.
    private nonisolated func notify() {
        Task { @MainActor [weak self] in self?.onChange?() }
    }

    var isPlaying: Bool { player.state.playbackStatus == .playing }

    // En las emisoras en directo la posición es NaN.
    var time: TimeInterval {
        let time = player.playbackTime
        return time.isFinite ? time : 0
    }

    func sampleTime() async -> (position: TimeInterval, at: ContinuousClock.Instant) {
        await Task.detached(priority: .userInitiated) { [player] in (player.playbackTime, .now) }.value
    }

    func seek(to seconds: TimeInterval) async {
        await Task.detached(priority: .userInitiated) { [player] in player.playbackTime = seconds }.value
    }

    // Comprobado provocando el cierre: queda en `stopped` y sin entrada actual. En uso normal
    // no pasa: ni `stop()` ni el final de la cola dejan ese estado.
    var hasLostQueue: Bool { player.state.playbackStatus == .stopped && player.queue.currentEntry == nil }

    var entryCount: Int { player.queue.entries.count }

    var entryNames: [(id: String?, title: String)] {
        player.queue.entries.map { (($0.item?.id ?? $0.transientItem?.id)?.rawValue, $0.title) }
    }

    var currentIndex: Int? {
        guard let id = player.queue.currentEntry?.id else { return nil }
        return player.queue.entries.firstIndex { $0.id == id }
    }

    var currentTitle: (title: String, subtitle: String?)? {
        player.queue.currentEntry.map { ($0.title, $0.subtitle) }
    }

    var repeatsCurrent: Bool {
        get { player.state.repeatMode == .one }
        set { player.state.repeatMode = newValue ? .one : MusicPlayer.RepeatMode.none }
    }

    func setQueue(_ tracks: [PlayableTrack], startingAt index: Int) throws {
        let entries = try tracks.map { try entry(for: $0) }
        player.queue = ApplicationMusicPlayer.Queue(entries, startingAt: entries[index])
        // `queue` es un objeto nuevo en cada cambio: hay que volver a suscribirse.
        queueObserver = player.queue.objectWillChange.sink { [weak self] in self?.notify() }
    }

    func apply(_ edits: [QueueWindow.Edit]) throws {
        var entries = player.queue.entries
        for edit in edits {
            entries.replaceSubrange(edit.range, with: try edit.slots.map { try entry(for: $0.track) })
        }
        player.queue.entries = entries
    }

    func prepare() async throws { try await player.prepareToPlay() }
    func play() async throws { try await player.play() }
    func pause() { player.pause() }
    func stop() { player.stop() }
    func skipToNext() async throws { try await player.skipToNextEntry() }
    func skipToPrevious() async throws { try await player.skipToPreviousEntry() }

    func select(_ index: Int) {
        let entries = player.queue.entries
        guard entries.indices.contains(index) else { return }
        player.queue.currentEntry = entries[index]
    }

    var isVolumeControlAvailable: Bool { volumeControl.isAvailable }
    func setVolume(_ volume: Double) { volumeControl.set(volume) }

    var isCrossfadeAvailable: Bool { crossfadeControl.isAvailable }
    func setCrossfade(_ seconds: Double?) { crossfadeControl.set(seconds) }

    func accountProblem() async -> PlayerError? {
        guard MusicAuthorization.currentStatus == .authorized else { return .notAuthorized }
        guard let subscription = try? await MusicSubscription.current else { return nil }
        return subscription.canPlayCatalogContent ? nil : .noSubscription
    }

    private func entry(for track: PlayableTrack) throws -> MusicPlayer.Queue.Entry {
        let json = try track.resourceJSON()
        do {
            switch track.kind {
            case .song, .librarySong:
                return .init(try decoder.decode(Song.self, from: json))
            case .musicVideo, .libraryMusicVideo:
                throw PlayerError.notPlayable(title: track.title)
            case .station:
                return .init(try decoder.decode(Station.self, from: json))
            }
        } catch {
            throw PlayerError.notPlayable(title: track.title)
        }
    }
}
