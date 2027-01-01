import Combine
import Foundation
import Metrics
import MusicKit

/// Lo que `PlayerEngine` necesita del reproductor del sistema. Está separado para poder
/// probar el motor con uno de mentira.
@MainActor
protocol PlayerBackend: AnyObject {
    /// Algo ha cambiado en la cola o en el estado. Puede llegar varias veces por cambio.
    var onChange: (() -> Void)? { get set }

    var isPlaying: Bool { get }
    /// Posición extrapolada por el sistema, sin esperar nunca: justo después de una orden, la que se espera de
    /// ella. 0 en una emisora en directo.
    var time: TimeInterval { get }
    /// La posición de verdad: justo después de una orden espera, sin bloquear, a que el sistema la sepa. Si no llega,
    /// la última que se sabe (`PositionReader`).
    func sampleTime() async -> (position: TimeInterval, at: ContinuousClock.Instant)
    /// Espera, sin bloquear, a saber que el servicio de audio contesta. Hay que llamarla justo antes de `seek(to:)` y de
    /// `select(_:)`, que paran el hilo principal hasta que lo haga. Lanza `serviceInterrupted` si no contesta.
    func waitForService() async throws
    /// Cambia la posición. Para el hilo principal mientras contesta el servicio (medido: 54–73 ms sonando).
    func seek(to seconds: TimeInterval)
    /// El servicio de audio se ha cerrado y ha perdido la cola.
    var hasLostQueue: Bool { get }
    var entryCount: Int { get }
    /// Identificador (del catálogo, aunque se diera uno de biblioteca) y título de cada entrada.
    var entryNames: [(id: String?, title: String)] { get }
    var currentIndex: Int? { get }
    /// Las entradas que enseña el sistema son las que tiene el servicio. Con una cola nueva o un cambio de camino, no: son
    /// las de antes, o las de Presto sin aceptar todavía. Cambiar la cola entonces cierra el servicio, que aborta si se le
    /// pide poner algo detrás de una entrada que no tiene (visto: 380 ms después de una cola nueva).
    var hasConfirmedQueue: Bool { get }
    /// Título y subtítulo de lo que suena según el sistema. En una emisora en directo es lo único que hay.
    var currentTitle: (title: String, subtitle: String?)? { get }
    /// Lo que suena y lo que viene en una emisora, con sus canciones si se saben.
    var stationEntries: StationEntries { get }
    var repeatsCurrent: Bool { get set }

    func setQueue(_ tracks: [PlayableTrack], startingAt index: Int) throws
    /// Aplica todos los cambios de una vez, en orden, sin interrumpir lo que suena.
    func apply(_ edits: [QueueWindow.Edit]) throws
    func prepare() async throws
    /// La orden de sonar se puede dejar dada mientras carga la cola, y se cumple en cuanto está lista.
    var canPlayWhileLoading: Bool { get }
    /// Manda preparar la cola y, detrás, sonar. Vuelve cuando ha cargado. Solo con `canPlayWhileLoading`.
    func prepareAndPlay() async throws
    /// Manda sonar lo que está cargando, o lo que acaba de cargar. No hace nada si ya suena. Solo con `canPlayWhileLoading`.
    func playLoaded()
    func play() async throws
    func pause()
    func stop()
    func skipToNext() async throws
    func skipToPrevious() async throws
    /// El último salto no se ha hecho: la canción sigue por donde iba.
    func skipWasLost()
    /// Pasa a una entrada cualquiera. También para el hilo principal hasta que contesta el servicio.
    func select(_ index: Int)

    var isVolumeControlAvailable: Bool { get }
    /// La primera orden abre la conexión con el servicio de audio y para el hilo principal mientras tanto (medido: de 153 a
    /// 185 ms). Suele ser esta.
    func setVolume(_ volume: Double)
    /// Carga la biblioteca del sistema en su propio hilo, para que no haya que esperarla (`SystemLibrary`).
    func loadLibrary()

    /// El reproductor del sistema sabe fundir una canción con la siguiente.
    var isCrossfadeAvailable: Bool { get }
    /// Segundos de fundido entre canciones, de 1 a 12; `nil`, sin fundido. El sistema lo lee al
    /// asignarle una cola: hay que pedirlo antes de `setQueue`.
    func setCrossfade(_ seconds: Double?)

    /// Motivo por el que ahora no se puede reproducir nada, si lo hay: el permiso, la suscripción o la conexión.
    func accountProblem() async -> PlayerError?
}

extension PlayerBackend {
    func loadLibrary() {}
    func skipWasLost() {}
    var stationEntries: StationEntries {
        StationEntries(current: currentTitle.map { StationEntry(id: $0.title, title: $0.title, subtitle: $0.subtitle) })
    }
}

/// Un reproductor del que solo se sabe la posición cuando el servicio de audio la manda. Pone alrededor de cada orden lo
/// que `PositionReader` necesita saber de ella; las `send…` son las órdenes tal cual, y no las llama nadie más.
/// Está aparte de `MusicKitBackend`, que no se puede crear en una prueba porque arranca el servicio.
@MainActor
protocol PositionedPlayer: PlayerBackend {
    var position: PositionReader { get }
    func sendQueue(_ tracks: [PlayableTrack], startingAt index: Int) throws
    func sendPrepare() async throws
    func sendPrepareAndPlay() async throws
    func sendPlayLoaded()
    func sendPlay() async throws
    func sendPause()
    func sendStop()
    func sendNext() async throws
    func sendPrevious() async throws
    func sendEntry(_ index: Int)
    func sendPosition(_ seconds: TimeInterval)
}

extension PositionedPlayer {
    var time: TimeInterval { position.time }
    func sampleTime() async -> (position: TimeInterval, at: ContinuousClock.Instant) { await position.sample() }
    func waitForService() async throws { try await position.waitForService() }
    func skipWasLost() { position.orderWasLost() }

    func setQueue(_ tracks: [PlayableTrack], startingAt index: Int) throws {
        position.willChangeQueue()
        try sendQueue(tracks, startingAt: index)
    }
    func prepare() async throws {
        let queue = position.queueCount
        try await noting(queue) { try await sendPrepare() }
        position.didLoad(queue)
    }
    func prepareAndPlay() async throws {
        let queue = position.queueCount
        try await noting(queue) { try await sendPrepareAndPlay() }
        position.didLoad(queue, isPlaying: true)
    }
    // No borra la posición guardada, así que no hay nada que esperar.
    func playLoaded() { sendPlayLoaded() }
    private func noting(_ queue: Int, _ load: () async throws -> Void) async throws {
        do { try await load() } catch {
            if queue == position.queueCount, PlayerError(error, title: "").isTransient { position.hasComplaint = true }
            throw error
        }
    }
    func play() async throws {
        // MediaPlayer da por no preparada la cola de la que se ha quejado, y antes de sonar la manda entera otra vez: la
        // música se corta (visto: `Stopped` justo después de un salto bueno). La orden suelta no.
        if position.hasComplaint, canPlayWhileLoading { return playLoaded() }
        position.willOrder()
        try await sendPlay()
    }
    func pause() {
        position.willOrder()
        sendPause()
    }
    func stop() {
        position.willOrder(from: 0)
        sendStop()
    }
    func skipToNext() async throws {
        position.willOrder(from: 0)
        try await sendNext()
    }
    func skipToPrevious() async throws {
        position.willOrder(from: 0)
        try await sendPrevious()
    }
    func select(_ index: Int) {
        position.willOrder(from: 0)
        sendEntry(index)
        // Ha vuelto, así que ha contestado.
        position.serviceAnswered()
    }
    func seek(to seconds: TimeInterval) {
        position.willOrder(from: seconds)
        sendPosition(seconds)
        position.serviceAnswered()
    }
}

@MainActor
final class MusicKitBackend: PositionedPlayer {
    var onChange: (() -> Void)?

    /// Se toca SOLO desde el hilo principal, también sus funciones asíncronas (`onMainThread`).
    ///
    /// Debajo hay un objeto de MediaPlayer que guarda la última posición sin ningún candado: el sistema la cambia desde
    /// el hilo principal cuando le llega un aviso, y cada orden la borra desde el hilo en que se da. Leerla o dar una
    /// orden desde otro hilo es una carrera, y cerró la app (`EXC_BAD_ACCESS` en `_snapshot`). Poner en
    /// fila nuestras lecturas no basta, porque quien escribe es el sistema. Está demostrado y medido en
    /// `docs/fases/fase-9-prueba-real.md`.
    ///
    /// Este archivo importa MusicKit sin `@preconcurrency` a propósito: así el compilador no deja sacarlo de aquí.
    private let player = MainThreadWait.allow(onlyHere) { MainThreadWait.watch(.service, "conectar el reproductor") { ApplicationMusicPlayer.shared } }
    private static let onlyHere: StaticString = "el reproductor solo se toca desde el hilo principal"
    let position: PositionReader
    private let volumeControl = RelativeVolumeControl()
    private let crossfadeControl = CrossfadeControl()
    private let loadingOrders: LoadingOrders
    private var stateObserver: AnyCancellable?
    private var queueObserver: AnyCancellable?
    private let decoder = JSONDecoder()
    private var confirmation = QueueConfirmation()

    init(developerToken: @escaping @Sendable () async throws -> String) {
        ExternalTokenProvider.install(developerToken)
        // `player` ya existe: es el valor inicial de su propiedad.
        let saved = SavedPosition()
        loadingOrders = LoadingOrders()
        position = PositionReader(isSaved: { saved.isKnown }, isPlaying: { [player] in player.state.playbackStatus == .playing }, read: { [player] in player.playbackTime }, mark: { saved.value })
        stateObserver = player.state.objectWillChange.sink { @Sendable [weak self] in self?.notify() }
    }

    /// Los avisos llegan antes del cambio y sin hilo garantizado. Por eso quien se suscribe lleva `@Sendable`: sin él, el
    /// cierre es del actor principal, y un aviso por otro hilo cerraría la app antes de llegar aquí.
    private nonisolated func notify() {
        Task { @MainActor [weak self] in self?.onChange?() }
    }

    // `playbackStatus` y `currentEntry` no preguntan: MusicKit los guarda y los pone al día con cada aviso.
    var isPlaying: Bool { player.state.playbackStatus == .playing }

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

    var hasConfirmedQueue: Bool { confirmation.isConfirmed(player.queue.entries.map(\.id), at: .now) }

    var currentTitle: (title: String, subtitle: String?)? {
        player.queue.currentEntry.map { ($0.title, $0.subtitle) }
    }

    var stationEntries: StationEntries {
        guard let now = player.queue.currentEntry else { return StationEntries() }
        let entries = player.queue.entries, index = entries.firstIndex { $0.id == now.id }
        let next = index.map { entries[($0 + 1)...].first } ?? nil
        return StationEntries(current: StationEntry(now), next: next.map { StationEntry($0) }, hasPrevious: index.map { $0 > 0 } ?? false)
    }

    var repeatsCurrent: Bool {
        get { player.state.repeatMode == .one }
        set { player.state.repeatMode = newValue ? .one : MusicPlayer.RepeatMode.none }
    }

    func sendQueue(_ tracks: [PlayableTrack], startingAt index: Int) throws {
        let entries = try tracks.map { try entry(for: $0) }
        confirmation.set(tracks, startingAt: index, old: player.queue.entries.map(\.id), new: entries.map(\.id), at: .now)
        player.queue = ApplicationMusicPlayer.Queue(entries, startingAt: entries[index])
        // `queue` es un objeto nuevo en cada cambio: hay que volver a suscribirse.
        queueObserver = player.queue.objectWillChange.sink { @Sendable [weak self] in self?.notify() }
        SystemLibrary.load()
    }

    func apply(_ edits: [QueueWindow.Edit]) throws {
        var entries = player.queue.entries
        for edit in edits {
            let new = try edit.slots.map { try entry(for: $0.track) }
            confirmation.edit(removed: entries[edit.range].map(\.id), added: new.map(\.id))
            entries.replaceSubrange(edit.range, with: new)
        }
        player.queue.entries = entries
    }

    func sendPrepare() async throws { try await player.onMainThread { try await $0.prepareToPlay() } }
    #if PRESTO_PUBLICA
    var canPlayWhileLoading: Bool { loadingOrders.isAvailable }
    #else
    /// Con `PRESTO_PLAY_WAITS=1` se espera a que cargue, como sin esa función: para comparar las dos maneras.
    var canPlayWhileLoading: Bool { loadingOrders.isAvailable && !Self.waits }
    private static let waits = ProcessInfo.processInfo.environment["PRESTO_PLAY_WAITS"] == "1"
    #endif
    func sendPrepareAndPlay() async throws { try await loadingOrders.prepareAndPlay() }
    func sendPlayLoaded() { loadingOrders.sendPlay() }
    func sendPlay() async throws { try await player.onMainThread { try await $0.play() } }
    func sendPause() { player.pause() }
    func sendStop() { player.stop() }
    func sendNext() async throws { try await player.onMainThread { try await $0.skipToNextEntry() } }
    func sendPrevious() async throws { try await player.onMainThread { try await $0.skipToPreviousEntry() } }
    func sendPosition(_ seconds: TimeInterval) { player.playbackTime = seconds }
    func sendEntry(_ index: Int) {
        let entries = player.queue.entries
        if entries.indices.contains(index) { player.queue.currentEntry = entries[index] }
    }

    var isVolumeControlAvailable: Bool { volumeControl.isAvailable }
    /// La primera abre la conexión con el servicio de audio (`docs/fases/fase-10-paron.md`).
    func setVolume(_ volume: Double) { MainThreadWait.allow(Self.onlyHere) { MainThreadWait.watch(.service, "volumen") { volumeControl.set(volume) } } }
    func loadLibrary() { SystemLibrary.load() }

    var isCrossfadeAvailable: Bool { crossfadeControl.isAvailable }
    func setCrossfade(_ seconds: Double?) { crossfadeControl.set(seconds) }

    func accountProblem() async -> PlayerError? { await Self.accountProblem { MusicSession().access } }

    /// Fuera del hilo principal: el permiso lo sabe otro proceso, que puede tardar o no contestar. Y con el principal
    /// esperándolo tampoco contaba el plazo de `AccountInquiry`.
    @concurrent
    nonisolated static func accountProblem(access: @Sendable () -> MusicAccess) async -> PlayerError? {
        guard access() == .authorized else { return .notAuthorized }
        // La red, antes: se sabe en el acto, y sin ella preguntar por la suscripción puede tardar mucho.
        if await NetworkPath.isOffline() { return .offline }
        guard let subscription = try? await MusicSubscription.current else { return nil }
        return subscription.canPlayCatalogContent ? nil : .noSubscription
    }

    private func entry(for track: PlayableTrack) throws -> MusicPlayer.Queue.Entry {
        let json = try track.resourceJSON()
        // Si MusicKit no entiende los datos, el fallo es nuestro o suyo: no quiere decir que Apple no ofrezca la canción.
        switch track.kind {
        case .song, .librarySong:
            return .init(try decoder.decode(Song.self, from: json))
        case .musicVideo, .libraryMusicVideo:
            throw PlayerError.notPlayable(title: track.title)
        case .station:
            return .init(try decoder.decode(Station.self, from: json))
        }
    }
}

extension StationEntry {
    init(_ entry: MusicPlayer.Queue.Entry) {
        self.init(id: entry.id, title: entry.title, subtitle: entry.subtitle)
        guard case .song(let song) = entry.item else { return }
        isExplicit = song.contentRating == .explicit
        let id = song.id.rawValue, isLibrary = !id.allSatisfy(\.isNumber)
        self.song = PlayableTrack(
            id: id, kind: isLibrary ? .librarySong : .song, playParams: .init(id: id, kind: "song", isLibrary: isLibrary),
            title: song.title, artist: song.artistName, album: song.albumTitle ?? "", duration: song.duration,
            artworkTemplate: (song.artwork ?? entry.artwork)?.url(width: 600, height: 600).flatMap(Self.template),
            // Un «no» puede ser que la cola no traiga el dato: se averigua al abrir la letra.
            hasLyrics: song.hasLyrics ? true : nil
        )
    }

    /// La plantilla de una carátula a partir de su dirección a un tamaño. `nil` si no es de la web: el sistema tiene otras, que
    /// solo sabe abrir él.
    static func template(_ url: URL) -> String? {
        let text = url.absoluteString
        guard url.scheme == "https", let size = text.range(of: #"/\d+x\d+(?=[^/]*$)"#, options: .regularExpression) else { return nil }
        return text.replacingCharacters(in: size, with: "/{w}x{h}")
    }
}
