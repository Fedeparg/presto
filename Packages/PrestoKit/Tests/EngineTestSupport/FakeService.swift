import Foundation
@testable import Engine

/// Reproductor de mentira con el `PositionReader` y las órdenes de verdad: como el de Apple, borra la posición con cada
/// orden y tarda en mandar otra. `FakeBackend` la sabe siempre, y no ve los fallos que dependen de eso.
///
/// Los tiempos, y qué borra la posición y qué no, son lo medido con MediaPlayer (docs/fases/fase-9-prueba-real.md).
@MainActor
final class FakeService: PositionedPlayer {
    var onChange: (() -> Void)?
    private var reader: PositionReader!
    var position: PositionReader { reader }
    private let clock: ManualClock

    /// Las órdenes que le llegan.
    private(set) var log: [String] = []
    /// Lo que habría parado el hilo principal esperando al servicio, que ni callado ni mientras carga una cola contesta.
    /// Tiene que estar siempre vacío.
    private(set) var hangs: [String] = []

    /// El servicio recibe y no contesta. Lo que manda sin que se le pida tampoco llega.
    var isSilent = false
    var loadTime = Duration.milliseconds(1300)
    /// Lo que tarda la posición tras sonar o pausar.
    var pushTime = Duration.milliseconds(10)
    /// Lo que tarda al cambiar de canción.
    var changeTime = Duration.milliseconds(88)
    /// Lo que tarda en volver la orden de pasar a la siguiente.
    var nextTime = Duration.zero
    /// Lo que tarda en arrancar una canción ya cargada.
    var playTime = Duration.zero
    /// Lo que tarda en volver la orden de sonar cuando ya suena.
    var returnTime = Duration.zero
    /// Recién movida la canción, lo que sigue diciendo que va por el principio (medido: 150 ms tras cambiar de canción).
    var staleTime = Duration.zero
    /// El salto deja el reproductor en pausa: sin otro «sonar» detrás, no suena.
    var pausesOnNext = false
    /// Averías, para comprobar que las pruebas las ven.
    var ignoresSeeks = false, ignoresPauses = false
    /// Con la cola sin cargar no hay dónde mover la posición: no hace caso, y no lo dice.
    var ignoresSeeksWhileLoading = false
    /// Al ponerle una cola, arranca con la siguiente a la pedida (con la de antes, si es la última).
    var startsAtNext = false

    private(set) var entries: [PlayableTrack] = []
    private(set) var currentIndex: Int?
    private var snapshot: (position: TimeInterval, at: ContinuousClock.Instant, isRunning: Bool)?
    private var offset: TimeInterval = 0
    private var startedAt: ContinuousClock.Instant?
    private var isLoaded = false
    private var queueCount = 0
    private var changesUntil: ContinuousClock.Instant?
    /// Cambia cuando llega la posición, como `playbackStatus`.
    private(set) var isPlaying = false
    var hasLostQueue = false

    init(clock: ManualClock) {
        self.clock = clock
        reader = PositionReader(
            isSaved: { [unowned self] in snapshot != nil }, isPlaying: { [unowned self] in isPlaying },
            read: { [unowned self] in
                guard let snapshot else {
                    hangs.append("preguntar la posición")
                    return .nan
                }
                return snapshot.position + (snapshot.isRunning ? (clock.now - snapshot.at).seconds : 0)
            }, clock: clock.engineClock)
    }

    /// Lo que suena de verdad, sin preguntárselo a nadie.
    var isSounding: Bool { startedAt != nil }
    var elapsed: TimeInterval { offset + (startedAt.map { (clock.now - $0).seconds } ?? 0) }
    var isPositionKnown: Bool { snapshot != nil }
    var currentTitle: (title: String, subtitle: String?)? { currentIndex.map { (entries[$0].title, nil) } }
    var entryCount: Int { entries.count }
    var entryNames: [(id: String?, title: String)] { entries.map { ($0.id, $0.title) } }
    /// Las canciones que han llegado a sonar, por orden.
    private(set) var heard: [String] = []
    func clearLog() { (log, heard) = ([], []) }

    private func set(_ seconds: TimeInterval, playing: Bool) {
        (offset, startedAt) = (seconds, playing ? clock.now : nil)
        if playing, let title = currentTitle?.title, heard.last != title { heard.append(title) }
    }

    private func push(after delay: Duration) {
        // Al cambiar de canción no la manda hasta que la tiene, aunque entretanto le llegue otra orden.
        let delay = max(delay, changesUntil.map { $0 - clock.now } ?? .zero)
        Task {
            try? await clock.sleep(for: delay)
            guard !isSilent, !entries.isEmpty else { return }
            snapshot = (elapsed, clock.now, isSounding)
            isPlaying = isSounding
            onChange?()
        }
    }

    /// Lo empezado acaba aunque se cancele la orden.
    private func load() async throws {
        let queue = queueCount
        await Task { try? await clock.sleep(for: isSilent ? .seconds(9) : loadTime) }.value
        if isSilent { throw NSError(domain: PlayerError.playerDomain, code: 6) }
        guard queue == queueCount else { return }
        isLoaded = true
        // La de antes ya no suena, y lo dice (visto: a los 80 ms de poner la cola nueva, sin esperar a que cargue).
        guard isPlaying != isSounding else { return }
        isPlaying = isSounding
        onChange?()
    }

    private func go(to index: Int) {
        guard entries.indices.contains(index), !isSilent else { return }
        currentIndex = index
        set(0, playing: isSounding)
        changesUntil = clock.now + changeTime
        push(after: changeTime)
    }

    // MARK: Órdenes

    // Ni cambiar la cola, ni prepararla, ni elegir una entrada borran la posición guardada.
    func sendQueue(_ tracks: [PlayableTrack], startingAt index: Int) throws {
        log.append("cola " + tracks.map(\.id).joined())
        let index = startsAtNext ? (index + 1 < tracks.count ? index + 1 : index - 1) : index
        (entries, currentIndex, isLoaded, hasLostQueue) = (tracks, index, false, false)
        queueCount += 1
        set(0, playing: false)
        onChange?()
    }
    func apply(_ edits: [QueueWindow.Edit]) throws {
        for edit in edits {
            entries.replaceSubrange(edit.range, with: edit.slots.map(\.track))
            if let i = currentIndex, edit.range.upperBound <= i { currentIndex = i + edit.slots.count - edit.range.count }
        }
    }
    func sendPrepare() async throws {
        log.append("preparar")
        try await load()
    }
    func sendPlay() async throws {
        log.append("sonar")
        snapshot = nil
        if !isLoaded { try await load() }
        if playTime > .zero { await Task { try? await clock.sleep(for: playTime) }.value }
        guard !isSilent, !isSounding else { return push(after: pushTime) }
        set(offset, playing: true)
        push(after: pushTime)
        if returnTime > .zero { await Task { try? await clock.sleep(for: returnTime) }.value }
    }
    func sendPause() {
        log.append("pausa")
        snapshot = nil
        guard !ignoresPauses, !isSilent else { return push(after: pushTime) }
        // Pausar lo pausado no cambia nada, y no avisa.
        guard isSounding else { return }
        set(elapsed, playing: false)
        push(after: pushTime)
    }
    func sendStop() { sendPause() }
    func sendNext() async throws {
        log.append("siguiente")
        snapshot = nil
        let queue = queueCount
        if nextTime > .zero { await Task { try? await clock.sleep(for: nextTime) }.value }
        // El salto era en la cola de antes.
        guard queue == queueCount else { return }
        if pausesOnNext { set(elapsed, playing: false) }
        go(to: currentIndex! + 1)
    }
    func sendPrevious() async throws {
        log.append("anterior")
        snapshot = nil
        go(to: currentIndex! - 1)
    }
    func sendEntry(_ index: Int) {
        log.append("elegir \(entries[index].id)")
        if isSilent || !isLoaded { hangs.append("elegir") }
        go(to: index)
    }
    func sendPosition(_ seconds: TimeInterval) {
        log.append("mover \(currentTitle?.title ?? "-") \(Int(seconds))")
        if isSilent || !isLoaded { hangs.append("mover") }
        snapshot = nil
        if !ignoresSeeks, isLoaded || !ignoresSeeksWhileLoading { set(seconds, playing: isSounding) }
        if staleTime > .zero { snapshot = (0, clock.now, false) }
        push(after: max(staleTime, .milliseconds(2)))
    }

    // MARK: Desde fuera

    /// La canción se acaba y el sistema pasa solo a la siguiente. Con fundido, cuando lo dice ya va por el segundo 3.
    func endSong(nextAt seconds: TimeInterval = 0) { changeOutside(by: 1, at: seconds) }
    /// «Siguiente» o «anterior» del Centro de Control, ya hechos.
    func changeOutside(by step: Int, at seconds: TimeInterval = 0) {
        currentIndex! += step
        set(seconds, playing: isSounding)
        snapshot = (seconds, clock.now, isSounding)
        onChange?()
    }
    /// Le han pedido sonar y lo dice, aunque esté cargando.
    func showPlaying() {
        isPlaying = true
        onChange?()
    }
    /// Si ha llegado al final, pasa a la siguiente.
    func endSongIfDue() {
        guard isSounding, let currentIndex, elapsed >= entries[currentIndex].duration ?? .infinity else { return }
        if currentIndex + 1 < entries.count { endSong() }
    }
    /// El servicio se cierra y pierde la cola.
    func crash() {
        (entries, currentIndex, snapshot, isPlaying, hasLostQueue) = ([], nil, nil, false, true)
        set(0, playing: false)
        onChange?()
    }

    var repeatsCurrent = false
    var isVolumeControlAvailable: Bool { true }
    func setVolume(_ volume: Double) {}
    var isCrossfadeAvailable: Bool { false }
    func setCrossfade(_ seconds: Double?) {}
    func accountProblem() async -> PlayerError? { nil }
}
