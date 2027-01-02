import Foundation
@testable import Engine

func track(_ id: String, duration: TimeInterval? = 200) -> PlayableTrack {
    PlayableTrack(id: id, kind: .song, playParams: .init(id: id, kind: "song"), title: id, artist: "Artista", duration: duration)
}

func tracks(_ ids: String) -> [PlayableTrack] { ids.map { track(String($0)) } }

extension [QueueItem] {
    var ids: String { map(\.track.id).joined() }
}

extension PlaybackQueue {
    /// «anteriores|actual|siguientes»
    var text: String { "\(previous.ids)|\(current?.track.id ?? "-")|\(upcoming.ids)" }
}

struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

struct Refused: Error {}

/// Una emisora inventada, con sus canciones.
func radio(_ id: String = "ra.1", isLive: Bool? = false) -> PlayableTrack {
    PlayableTrack(id: id, kind: .station, playParams: .init(id: id, kind: "radioStation"), title: "Emisora", artworkTemplate: "emisora", isLive: isLive)
}

func radioSongs(_ ids: String) -> [StationEntry] {
    ids.map { id in
        var song = track(String(id))
        song.artworkTemplate = "carátula \(id)"
        return StationEntry(id: "entrada \(id)", title: song.title, subtitle: song.artist, song: song)
    }
}

/// Reproductor de mentira que imita lo observado en el de verdad: avisa de los cambios, tarda
/// en cargar y, al acabarse la cola, vuelve a la primera entrada y se queda en pausa.
@MainActor
final class FakeBackend: PlayerBackend {
    var onChange: (() -> Void)?
    var entries: [PlayableTrack] = []
    var currentIndex: Int?
    var repeatsCurrent = false
    var hasConfirmedQueue = true
    var loadDelay = Duration.milliseconds(20)
    var playError: (any Error)?
    /// Cuántas colas más no reconocerá el sistema al prepararlas, como el de verdad: contesta con un error, pero se queda con la
    /// canción cargada.
    var mismatches = 0
    /// Se queja, y aun así empieza a sonar.
    var startsAfterMismatch = false
    static let mismatch = NSError(domain: "MPMusicPlayerControllerErrorDomain", code: 6, userInfo: [NSDebugDescriptionErrorKey: "Prepare queue failed with unexpected start item"])
    /// Pistas que fallan al ponerlas a sonar.
    var refused: Set<String> = []
    var problem: PlayerError?
    /// Simula un salto que el servicio ignora.
    var ignoresJumps = false
    /// Una carga empezada llega a sonar aunque se cancele la orden.
    var ignoresCancellation = false
    /// Acepta la orden de sonar, pero no arranca.
    var neverSounds = false
    /// Cambios de posición a los que el servicio no hará caso.
    var ignoredSeeks = 0
    var isVolumeControlAvailable = true
    private(set) var volumes: [Double] = []
    /// El sistema tiene la función del fundido entre canciones.
    var isCrossfadeAvailable = true
    /// Lo que se le ha pedido, por orden. `nil`, sin fundido.
    private(set) var crossfades: [Double?] = []
    private(set) var log: [String] = []
    /// Lo primero de las órdenes asíncronas: lo que en el de verdad hace MusicKit.
    var onOrder: (@MainActor (String) async -> Void)?

    /// Las canciones que irá poniendo la emisora. Como la de Apple, enseña la que suena y la siguiente.
    var radioSongs: [StationEntry] = []
    private(set) var radioIndex = 0
    private var radioChangedAt: ContinuousClock.Instant?
    /// Lo que tarda en enseñar la siguiente, y en decir cómo se llama la que suena, después de cada cambio.
    var radioNextDelay = Duration.zero, radioNameDelay = Duration.zero
    /// Lo que contesta al pedirle otra.
    var radioRefusal: (any Error)?
    /// El salto deja la emisora en pausa.
    var radioPausesOnSkip = false
    private var isRadio: Bool { currentIndex.map { entries[$0].kind == .station } ?? false }

    var stationEntries: StationEntries {
        guard isRadio, radioSongs.indices.contains(radioIndex) else {
            return StationEntries(current: currentTitle.map { StationEntry(id: $0.title, title: $0.title, subtitle: $0.subtitle) })
        }
        let age = radioChangedAt.map { clock.now - $0 } ?? .seconds(60)
        let now = radioSongs[radioIndex]
        let next = radioSongs.indices.contains(radioIndex + 1) && age >= radioNextDelay ? radioSongs[radioIndex + 1] : nil
        return StationEntries(current: age >= radioNameDelay ? now : StationEntry(id: now.id, title: "Emisora"), next: next, hasPrevious: radioIndex > 0)
    }

    /// La emisora pasa a otra, pedida o no: con las teclas multimedia llega igual.
    func moveRadio(by step: Int) {
        radioIndex += step
        radioChangedAt = clock.now
        offset = 0
        startedAt = startedAt == nil || radioPausesOnSkip ? nil : clock.now
        onChange?()
        for delay in [radioNextDelay, radioNameDelay] where delay > .zero {
            Task {
                try? await clock.sleep(for: delay)
                onChange?()
            }
        }
    }

    private func skipRadio(by step: Int) throws {
        if let radioRefusal { throw radioRefusal }
        // Le han puesto otra cola entretanto.
        guard !ignoresJumps, isRadio else { return }
        // Desde la última, el de Apple acaba la reproducción.
        guard step < 0 || stationEntries.next != nil else { return pause() }
        moveRadio(by: step)
    }

    private var startedAt: ContinuousClock.Instant?
    private var offset: TimeInterval = 0
    private let clock: EngineClock

    /// - Parameter clock: el mismo que use el motor. Sin él, tiempo real.
    init(clock: ManualClock? = nil) { self.clock = clock?.engineClock ?? EngineClock() }

    /// Lo que sigue diciendo que suena, por la canción de antes, después de ponerle una cola nueva.
    var staleTime = Duration.zero
    private var staleUntil: ContinuousClock.Instant?
    /// Lo que tarda en contestar por la cuenta.
    var problemDelay = Duration.zero
    /// Lo que tarda en enseñar las de alrededor de una cola nueva. Solo vale empezando por la primera.
    var neighborsDelay = Duration.zero
    /// How many songs of a new queue it shows until then.
    var shownAtFirst = 1
    /// How long it takes to show the songs of a change to the queue. Only for adding at the end.
    var editDelay = Duration.zero
    /// It shows only the first ones, and until when.
    private var hidden: (shown: Int, until: ContinuousClock.Instant)?

    var isPlaying: Bool { startedAt != nil || staleUntil.map { clock.now < $0 } ?? false }
    var entryCount: Int { entryNames.count }
    var entryNames: [(id: String?, title: String)] {
        let shown = hidden.map { clock.now < $0.until ? entries.prefix($0.shown) : entries[...] } ?? entries[...]
        return shown.map { replacements[$0.id] ?? ($0.id, $0.title) }
    }
    /// Pistas que el sistema enseña con otro número y otro título: Apple cambia unas versiones por otras.
    var replacements: [String: (id: String?, title: String)] = [:]
    /// Pistas que el servicio no reconoce: las quita de su cola al poco de recibirlas.
    var unknown: Set<String> = []
    var time: TimeInterval {
        blockingReads += 1
        return elapsed
    }
    /// Veces que se ha preguntado la posición desde el hilo principal: en el de verdad, justo después de
    /// un cambio lo bloquea.
    private(set) var blockingReads = 0
    private var elapsed: TimeInterval { offset + (startedAt.map { (clock.now - $0).seconds } ?? 0) }
    func sampleTime() async -> (position: TimeInterval, at: ContinuousClock.Instant) { (elapsed, clock.now) }
    /// Este contesta siempre: para lo demás está `FakeService`.
    func waitForService() async throws {}
    func seek(to seconds: TimeInterval) {
        log.append("posición \(Int(seconds))")
        if ignoredSeeks > 0 { return ignoredSeeks -= 1 }
        setTime(seconds)
    }
    func setTime(_ seconds: TimeInterval) {
        offset = seconds
        if startedAt != nil { startedAt = clock.now }
    }

    var hasLostQueue = false
    /// El servicio de audio se cierra y pierde la cola.
    func crash() {
        entries = []
        currentIndex = nil
        startedAt = nil
        hasLostQueue = true
        onChange?()
    }
    var currentTitle: (title: String, subtitle: String?)? { currentIndex.map { (entries[$0].title, nil) } }
    var text: String { entries.enumerated().map { $0 == currentIndex ? "[\($1.id)]" : $1.id }.joined() }

    private func move(to index: Int, playing: Bool) {
        currentIndex = index
        offset = 0
        startedAt = playing ? clock.now : nil
        onChange?()
    }

    func setQueue(_ tracks: [PlayableTrack], startingAt index: Int) throws {
        log.append("cola " + tracks.map(\.id).joined())
        entries = tracks
        radioIndex = 0
        hasLostQueue = false
        staleUntil = startedAt != nil && staleTime > .zero ? clock.now + staleTime : nil
        hidden = neighborsDelay > .zero ? (shownAtFirst, clock.now + neighborsDelay) : nil
        move(to: index, playing: false)
        rejectUnknown()
    }

    func apply(_ edits: [QueueWindow.Edit]) throws {
        log.append("editar")
        if editDelay > .zero { hidden = (entries.count, clock.now + editDelay) }
        for edit in edits {
            precondition(edit.range.lowerBound > 0 || edit.slots.isEmpty, "insertar en cabeza tumba el servicio real")
            entries.replaceSubrange(edit.range, with: edit.slots.map(\.track))
            if let i = currentIndex, edit.range.upperBound <= i { currentIndex = i + edit.slots.count - edit.range.count }
        }
        onChange?()
        rejectUnknown()
    }

    private func rejectUnknown() {
        guard entries.contains(where: { unknown.contains($0.id) }) else { return }
        Task {
            try? await clock.sleep(for: .milliseconds(100))
            for i in entries.indices.reversed() where unknown.contains(entries[i].id) {
                entries.remove(at: i)
                if let current = currentIndex, i < current { currentIndex = current - 1 }
            }
            onChange?()
        }
    }

    /// Este espera a que cargue: lo otro lo prueba `FakeService`.
    var canPlayWhileLoading: Bool { false }
    func prepareAndPlay() async throws { try await play() }
    func playLoaded() {}
    func prepare() async throws {
        log.append("preparar")
        await onOrder?("preparar")
        if ignoresCancellation { await Task { try? await clock.sleep(for: loadDelay) }.value } else { try await clock.sleep(for: loadDelay) }
        try failIfMismatched()
        if let playError { throw playError }
        if let currentIndex, refused.contains(entries[currentIndex].id) { throw Refused() }
    }

    private func failIfMismatched() throws {
        guard mismatches > 0 else { return }
        mismatches -= 1
        if startsAfterMismatch { startedAt = clock.now }
        throw Self.mismatch
    }

    func play() async throws {
        log.append("play")
        try failIfMismatched()
        if let playError { throw playError }
        if let currentIndex, refused.contains(entries[currentIndex].id) { throw Refused() }
        guard startedAt == nil, !neverSounds else { return }
        // El servicio puede acabar de arrancar aunque a quien lo pidió ya no le interese.
        if ignoresCancellation { await Task { try? await clock.sleep(for: loadDelay) }.value } else { try await clock.sleep(for: loadDelay) }
        startedAt = clock.now
        onChange?()
    }

    func pause() {
        log.append("pausa")
        offset = elapsed
        startedAt = nil
        staleUntil = nil
        onChange?()
    }

    func stop() { log.append("parar"); pause() }
    func skipToNext() async throws { log.append("siguiente"); let wasRadio = isRadio; await onOrder?("siguiente"); if wasRadio { return try skipRadio(by: 1) }; if !ignoresJumps { move(to: currentIndex! + 1, playing: isPlaying) } }
    func skipToPrevious() async throws { log.append("anterior"); let wasRadio = isRadio; await onOrder?("anterior"); if wasRadio { return try skipRadio(by: -1) }; if !ignoresJumps { move(to: currentIndex! - 1, playing: isPlaying) } }
    func select(_ index: Int) { log.append("elegir \(index)"); if !ignoresJumps { move(to: index, playing: isPlaying) } }
    func setVolume(_ volume: Double) { volumes.append(volume) }
    func setCrossfade(_ seconds: Double?) {
        log.append("fundido " + (seconds.map { $0 == $0.rounded() ? "\(Int($0))" : "\($0)" } ?? "no"))
        crossfades.append(seconds)
    }
    func accountProblem() async -> PlayerError? {
        if problemDelay > .zero { try? await clock.sleep(for: problemDelay) }
        return problem
    }

    /// La pista llega sola a su final.
    func reachEnd() {
        if repeatsCurrent { return move(to: currentIndex!, playing: true) }
        if currentIndex! + 1 < entries.count { move(to: currentIndex! + 1, playing: true) } else { move(to: 0, playing: false) }
    }

    /// Orden desde fuera de la app (teclas multimedia, Centro de Control).
    func externalMove(to index: Int) { move(to: index, playing: isPlaying) }
    func externalPlay() {
        guard currentIndex != nil, startedAt == nil else { return }
        startedAt = clock.now
        onChange?()
    }
    func clearLog() { log = [] }
}
