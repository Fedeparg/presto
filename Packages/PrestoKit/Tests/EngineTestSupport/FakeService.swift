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

    /// Saltos dados con un cambio de la cola sin asimilar: el de verdad vuelve a empezar la canción o se queda en pausa.
    private(set) var earlyJumps: [String] = []
    private(set) var editCount = 0
    /// Lo que al de verdad lo cierra: un cambio de la cola apoyado en algo que ya no tiene o que aún no ha aceptado, o con un
    /// salto o una carga sin contestar. Tiene que estar siempre vacío.
    private(set) var aborts: [String] = []
    /// Lo que tarda en asimilar un cambio de la cola, y en decir cuál tiene después de cargarla.
    var editTime = Duration.milliseconds(45), echoTime = Duration.milliseconds(60)
    private var editsOut = 0, skipsOut = 0, confirmedQueue = -1
    var hasConfirmedQueue: Bool { editsOut == 0 && confirmedQueue == queueCount }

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
    /// Otra preparación de la misma cola acaba cuando la primera.
    var sharesLoad = false
    /// A los cuánto de ponerle una cola dice que ya no suena la de antes (visto: 80 ms). Sin valor, al acabar de cargar.
    var oldStopsAfter: Duration? = .milliseconds(80)
    /// Lo que tarda una cola puesta con otra a medio cargar.
    var slowLoad: Duration?
    /// La preparación de una cola que se ha cambiado da el código 2, en el acto.
    var interrupts = false
    /// Cuántas preparaciones dan el código 6, «unexpected start item», a los 37 ms; la canción sigue cargando.
    var mismatches = 0
    /// Lo que pasa después diciendo que no tiene ninguna cola (visto: 1 ms).
    var blankTime = Duration.zero
    private var complainedQueue = -1
    /// Lo que tarda «suena» en cambiar después de llegar la posición (visto al pausar justo después de un salto: 200 ms).
    var playingLag = Duration.zero
    private var playingChange = 0
    /// Lo que tarda en volver «preparar» después de haber cargado: con el hilo principal ocupado, de 32 a 414 ms.
    var prepareReturnTime = Duration.zero
    /// Admite la orden de sonar mientras carga. El servicio las cumple de una en una, así que espera a que la cola esté.
    var canPlayWhileLoading = true
    /// Las colas que tienen esa orden esperando.
    private var playsOnLoad: [Int: String] = [:]
    private var loadingUntil: ContinuousClock.Instant?
    private var isLoadingSlow = false
    private var busyUntil: ContinuousClock.Instant?, loadedQueue = -1
    /// Las veces que le han pedido sonar o callar: lo que esté arrancando solo cuenta si sigue siendo lo último.
    private var startCount = 0
    private(set) var soundedAt: [(title: String, at: TimeInterval)] = []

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
        if playing, let title = currentTitle?.title { soundedAt.append((title, seconds)) }
    }

    private func push(after delay: Duration) {
        // Al cambiar de canción no la manda hasta que la tiene, aunque entretanto le llegue otra orden.
        let delay = max(delay, changesUntil.map { $0 - clock.now } ?? .zero)
        Task {
            try? await clock.sleep(for: delay)
            guard !isSilent, !entries.isEmpty else { return }
            snapshot = (elapsed, clock.now, isSounding)
            playingChange += 1
            let change = playingChange
            if playingLag > .zero, isPlaying != isSounding {
                onChange?()
                try? await clock.sleep(for: playingLag)
                guard change == playingChange else { return }
            }
            isPlaying = isSounding
            onChange?()
        }
    }

    /// Lo empezado acaba aunque se cancele la orden.
    private func load() async throws {
        let queue = queueCount
        if mismatches > 0 {
            mismatches -= 1
            complainedQueue = queue
            Task { try? await self.load() }
            await Task { try? await clock.sleep(for: .milliseconds(37)) }.value
            if blankTime > .zero, queue == queueCount {
                hasLostQueue = true
                Task { try? await clock.sleep(for: blankTime); if queue == queueCount { hasLostQueue = false; onChange?() } }
            }
            throw FakeBackend.mismatch
        }
        let time = isSilent ? .seconds(9) : isLoadingSlow ? slowLoad ?? loadTime : loadTime
        // Atiende las colas de una en una: la nueva no empieza a cargar hasta que acaba la que estuviera cargando.
        let begins = loadedQueue == queue || isSilent || interrupts ? clock.now : max(clock.now, busyUntil ?? clock.now)
        let end = sharesLoad ? loadingUntil ?? begins + time : begins + time
        loadingUntil = end
        (loadedQueue, busyUntil) = (queue, isSilent ? busyUntil : end)
        if interrupts {
            while clock.now < end, queue == queueCount { await Task { try? await clock.sleep(for: min(.milliseconds(5), end - clock.now)) }.value }
            if queue != queueCount { throw NSError(domain: PlayerError.playerDomain, code: 2) }
        } else {
            await Task { try? await clock.sleep(for: max(end - clock.now, .zero)) }.value
        }
        if isSilent { throw NSError(domain: PlayerError.playerDomain, code: 6) }
        let title = playsOnLoad.removeValue(forKey: queue)
        guard queue == queueCount else {
            // Le han puesto otra cola sin pausarla antes: se cumple igual, y se oye un momento.
            if let title { heard.append(title) }
            return
        }
        let isFirst = !isLoaded
        if isFirst {
            Task {
                try? await clock.sleep(for: echoTime)
                if queue == queueCount { confirmedQueue = queue; onChange?() }
            }
        }
        isLoaded = true
        sayOldStopped()
        if title != nil { start() } else if isFirst, !isSounding { push(after: pushTime) }
    }

    private func start() {
        guard !isSilent, !isSounding else { return }
        let queue = queueCount
        func sound() {
            set(offset, playing: true)
            push(after: pushTime)
        }
        guard playTime > .zero else { return sound() }
        startCount += 1
        let count = startCount
        Task {
            try? await clock.sleep(for: playTime)
            if queue == queueCount, count == startCount, !isSounding { sound() }
        }
    }

    private func sayOldStopped() {
        guard isPlaying != isSounding else { return }
        isPlaying = isSounding
        onChange?()
    }

    private func go(to index: Int) {
        if editsOut > 0 { earlyJumps.append("a la \(index + 1)") }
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
        isLoadingSlow = slowLoad != nil && entryCount > 0 && !isLoaded
        loadingUntil = nil
        (entries, currentIndex, isLoaded, hasLostQueue) = (tracks, index, false, false)
        queueCount += 1
        if let oldStopsAfter {
            let queue = queueCount
            Task { try? await clock.sleep(for: oldStopsAfter); if queue == queueCount { sayOldStopped() } }
        }
        set(0, playing: false)
        onChange?()
    }
    func apply(_ edits: [QueueWindow.Edit]) throws {
        editCount += 1
        if !hasConfirmedQueue { aborts.append("cambio con la cola sin confirmar") }
        if skipsOut > 0 { aborts.append("cambio con un salto sin contestar") }
        editsOut += 1
        let queue = queueCount
        Task {
            // Se apoya en la cola en cuanto le llega; lo que tarde después es lo que pide a Apple.
            try? await clock.sleep(for: min(editTime, .milliseconds(45)))
            if queue != queueCount { aborts.append("el cambio llega con otra cola") }
            try? await clock.sleep(for: max(editTime - .milliseconds(45), .zero))
            while isSilent { try? await clock.sleep(for: .milliseconds(50)) }
            editsOut -= 1
            onChange?()
        }
        for edit in edits {
            entries.replaceSubrange(edit.range, with: edit.slots.map(\.track))
            if let i = currentIndex, edit.range.upperBound <= i { currentIndex = i + edit.slots.count - edit.range.count }
        }
    }
    func sendPrepare() async throws {
        log.append("preparar")
        try await load()
        if prepareReturnTime > .zero { await Task { try? await clock.sleep(for: prepareReturnTime) }.value }
    }
    func sendPrepareAndPlay() async throws {
        log.append("preparar y sonar")
        let queue = queueCount
        if !isSilent { playsOnLoad[queue] = currentTitle?.title }
        try await load()
        if prepareReturnTime > .zero { await Task { try? await clock.sleep(for: prepareReturnTime) }.value }
    }
    func sendPlayLoaded() {
        guard !isSilent else { return }
        if isLoaded {
            if !isSounding { log.append("sonar ya"); start() }
        } else {
            log.append("sonar al cargar")
            playsOnLoad[queueCount] = currentTitle?.title
        }
    }
    func sendPlay() async throws {
        log.append("sonar")
        // Una cola de la que se ha quejado la manda entera otra vez, y se corta lo que suene.
        if complainedQueue == queueCount { log.append("cola otra vez"); set(0, playing: false) }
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
        playsOnLoad[queueCount] = nil
        startCount += 1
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
        skipsOut += 1
        defer { skipsOut -= 1 }
        if nextTime > .zero { await Task { try? await clock.sleep(for: nextTime) }.value }
        // El salto era en la cola de antes.
        guard queue == queueCount else { return }
        if pausesOnNext { set(elapsed, playing: false) }
        if isRadio { return try skipRadio() }
        go(to: currentIndex! + 1)
    }
    /// Las canciones que pone la emisora. En cuanto carga, la primera ocupa el sitio de la entrada que se le dio.
    var radioSongs: [StationEntry] = []
    private(set) var radioIndex = 0
    /// No deja pasar. La posición la borra igual, y no manda otra.
    var refusesRadioSkips = false
    private var isRadio: Bool { currentIndex.map { entries[$0].kind == .station } ?? false }
    var stationEntries: StationEntries {
        let song = isRadio && isLoaded && radioSongs.indices.contains(radioIndex) ? radioSongs[radioIndex] : nil
        let given = currentIndex.map { StationEntry(id: entries[$0].id, title: entries[$0].title, song: entries[$0].kind == .station ? nil : entries[$0]) }
        return StationEntries(current: song ?? given, next: song != nil && radioSongs.indices.contains(radioIndex + 1) ? radioSongs[radioIndex + 1] : nil, hasPrevious: radioIndex > 0)
    }
    private func skipRadio() throws {
        if refusesRadioSkips { throw Refused() }
        radioIndex += 1
        set(0, playing: isSounding)
        changesUntil = clock.now + changeTime
        push(after: changeTime)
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
        if repeatsCurrent { return changeOutside(by: 0) }
        if currentIndex + 1 < entries.count { endSong() } else { finishList() }
    }
    func finishList() {
        currentIndex = 0
        set(0, playing: false)
        snapshot = (0, clock.now, false)
        isPlaying = false
        onChange?()
    }
    /// Se reinicia mientras carga: MediaPlayer le vuelve a mandar la cola, pero no la orden de sonar.
    func forgetPlay() { playsOnLoad = [:] }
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
