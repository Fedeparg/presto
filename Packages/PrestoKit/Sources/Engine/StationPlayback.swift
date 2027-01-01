import Foundation
import Metrics
import Observation

/// Lo que el sistema dice que suena, o que viene, en una emisora.
public struct StationEntry: Sendable, Equatable {
    /// El de la entrada en la cola del sistema.
    public var id: String
    public var title: String
    public var subtitle: String?
    /// La canción, si lo es y ya se sabe cuál.
    public var song: PlayableTrack?
    public var isExplicit = false

    public init(id: String, title: String, subtitle: String? = nil, song: PlayableTrack? = nil, isExplicit: Bool = false) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.song = song
        self.isExplicit = isExplicit
    }

    /// El sistema puede cambiarle el identificador a una entrada sin que cambie la canción.
    func isSame(as other: StationEntry) -> Bool { id == other.id || song != nil && song?.id == other.song?.id }
}

/// Las entradas de una emisora alrededor de la que suena. La cola la rellena Apple, normalmente con una más.
struct StationEntries {
    var current: StationEntry?
    var next: StationEntry?
    var hasPrevious = false
}

/// Una emisora de canciones: cuál suena y cómo se pasa a otra.
///
/// La cola es del sistema y aquí no se cambia nunca: solo se le piden saltos, de uno en uno. Las emisoras en directo no
/// tienen canciones entre las que moverse, y con ellas no hace nada.
@MainActor
@Observable
final class StationPlayback {
    /// Lo que se enseña. Al pasar de canción se adelanta al sistema, si él ya sabe cuál viene.
    private(set) var entry: StationEntry?
    /// Se puede pasar de canción. Una vez que se sabe, vale para toda la emisora: entre canción y canción puede no saberse
    /// cuál suena.
    private(set) var hasSongs = false
    /// Por qué no se ha podido pasar de canción la última vez. La música sigue, así que no es un fallo del motor.
    private(set) var skipError: PlayerError?
    private(set) var skipFailures = 0

    /// Lo que necesita del motor.
    struct Links {
        /// Hay una orden sin acabar: el salto va detrás.
        var isBusy: @MainActor () -> Bool
        /// Tiene que quedar sonando.
        var shouldSound: @MainActor () -> Bool
        /// Sale un salto hacia el sistema, y devuelve con qué avisar de que ha contestado.
        var skipLeaves: @MainActor () -> @MainActor () -> Void
        /// Se ha acabado de saltar, bien o mal.
        var settled: @MainActor () -> Void
    }

    @ObservationIgnored var links: Links?
    @ObservationIgnored private let backend: any PlayerBackend
    @ObservationIgnored private let clock: EngineClock
    @ObservationIgnored private var station: PlayableTrack?
    /// Los saltos pedidos: 1, a la siguiente; -1, a la anterior. El primero es el que está en marcha.
    @ObservationIgnored private var steps: [Int] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    /// La que sonaba al pedir el salto en marcha. Mientras el sistema siga en ella, lo que diga es de antes.
    @ObservationIgnored private var leaving: StationEntry?
    @ObservationIgnored private var namelessSince: ContinuousClock.Instant?
    /// Lo que enseñaba el sistema al poner la emisora, y cuándo: lo sigue enseñando un rato.
    @ObservationIgnored private var previous: (entry: StationEntry, at: ContinuousClock.Instant)?

    /// Lo que se espera a que Apple ponga otra detrás: saltar desde la última entrada acaba la reproducción.
    static let refillTime = Duration.seconds(3)
    /// Lo que puede tardar en cambiar de canción después de aceptar el salto, y en total.
    static let changeTime = Duration.seconds(4), skipTime = Duration.seconds(10)
    /// Lo que puede seguir enseñando el sistema lo que sonaba antes de la emisora (visto: 380 ms).
    static let echoTime = Duration.seconds(2)
    /// Lo que se deja puesta la canción de antes si la nueva llega sin nombre.
    static let namelessTime = Duration.seconds(3)

    init(backend: any PlayerBackend, clock: EngineClock) {
        self.backend = backend
        self.clock = clock
    }

    @ObservationIgnored private(set) var isSkipping = false
    @ObservationIgnored private var sending: Sending?
    /// Se enseña ya la que viene, y el sistema sigue en la de antes.
    var isAhead: Bool { leaving.map { left in entry.map { !$0.isSame(as: left) } ?? false } ?? false }

    /// Empieza otra emisora, o deja de sonar la que había.
    func reset(to station: PlayableTrack?) {
        task?.cancel()
        // Lo que haga al volver sería sobre otra cola.
        sending?.isCurrent = false
        (task, sending, isSkipping) = (nil, nil, false)
        self.station = station
        (steps, leaving, namelessSince) = ([], nil, nil)
        previous = station == nil ? nil : backend.stationEntries.current.map { ($0, clock.now) }
        if entry != nil { entry = nil }
        if hasSongs { hasSongs = false }
    }

    /// El sistema ya ha cambiado la emisora por una canción suya: la ha cargado, diga lo que diga al prepararla. Que la primera
    /// entrada no sea la que se le dio es lo normal en una emisora.
    var hasTuned: Bool {
        guard let station, station.isLive != true, let now = backend.stationEntries.current, now.song != nil else { return false }
        return previous.map { !now.isSame(as: $0.entry) } ?? true
    }

    /// Mira qué suena. Devuelve si ha cambiado la canción, y si hay que volver a mirar pronto.
    @discardableResult
    func read() -> (hasChanged: Bool, isPending: Bool) {
        guard let station, station.isLive != true, let now = backend.stationEntries.current else { return (false, false) }
        if let previous {
            if now.isSame(as: previous.entry), clock.now - previous.at < Self.echoTime { return (false, true) }
            self.previous = nil
        }
        if let leaving {
            guard !now.isSame(as: leaving) else { return (false, false) }
            self.leaving = nil
        }
        let isNameless = now.song == nil && (now.title.isEmpty || now.title == station.title)
        if isNameless, hasSongs {
            // Entre una canción y otra no se vuelve al nombre de la emisora, salvo que no llegue a decir cuál es.
            let since = namelessSince ?? clock.now
            namelessSince = since
            if clock.now - since < Self.namelessTime { return (false, true) }
        } else {
            namelessSince = nil
        }
        let old = entry
        if old != now { entry = now }
        // Si el catálogo no dice que no sea en directo, hace falta ver una canción: el programa que se emite también tiene título.
        if !hasSongs, now.song != nil || station.isLive == false && !isNameless { hasSongs = true }
        return (old.map { !$0.isSame(as: now) } ?? true, false)
    }

    /// Pasa a otra canción. Los saltos seguidos van de uno en uno: cada uno cuenta desde donde ha dejado el anterior.
    func skip(_ step: Int) {
        guard hasSongs else { return }
        steps.append(step)
        guard !isSkipping else { return }
        isSkipping = true
        // Así la orden sale antes de volver, en la misma vuelta que el clic.
        let task = Task.immediate { [weak self] in await self?.run() ?? () }
        if isSkipping { self.task = task }
    }

    private func run() async {
        var problem: (error: PlayerError, cause: (any Error)?)?
        while let step = steps.first, problem == nil {
            problem = await perform(step)
            // La han cambiado por otra cosa.
            guard !Task.isCancelled else { return }
            steps.removeFirst()
        }
        (steps, leaving, task, isSkipping) = ([], nil, nil, false)
        if let problem {
            PlayerLog.failure(PlayerLog.describe(problem.error, cause: problem.cause) + " · al pasar de canción en una emisora", cause: problem.cause)
            skipError = problem.error
            skipFailures += 1
            backend.skipWasLost()
            // Un salto que no sale puede haberla parado.
            if links?.shouldSound() == true { Task.immediate { [backend] in try? await backend.play() } }
        }
        read()
        links?.settled()
    }

    private func perform(_ step: Int) async -> (PlayerError, (any Error)?)? {
        let start = clock.now
        _ = await wait(Self.skipTime) { self.links?.isBusy() != true }
        // Si no aparece se pide igual: puede que el sistema la tenga y no la enseñe.
        if step > 0 { _ = await wait(Self.refillTime) { self.backend.stationEntries.next != nil } }
        guard !Task.isCancelled else { return nil }
        let entries = backend.stationEntries
        leaving = entries.current
        if step > 0, let next = entries.next, next.song != nil { entry = next }

        let sending = Sending(), answered = links?.skipLeaves(), sentAt = clock.now
        self.sending = sending
        Task.immediate { [weak self, backend, clock] in
            do {
                if step > 0 { try await backend.skipToNext() } else { try await backend.skipToPrevious() }
                sending.acceptedAt = clock.now
            } catch {
                sending.error = error
            }
            answered?()
            // El salto puede dejar el reproductor en pausa. Si entretanto lo han pausado, se queda así.
            guard let self, sending.isCurrent, sending.error == nil, let links else { return }
            if links.shouldSound() { try? await backend.play() } else if backend.isPlaying { backend.pause() }
        }
        let hasChanged = await wait(Self.skipTime) {
            sending.error != nil || self.hasLeft || sending.acceptedAt.map { self.clock.now - $0 > Self.changeTime } ?? false
        } && hasLeft
        if Task.isCancelled || !hasChanged { sending.isCurrent = false }
        guard !Task.isCancelled else { return nil }
        if hasChanged {
            Metrics.record(name: "player.stationSkip", detail: step > 0 ? "siguiente" : "anterior", milliseconds: (clock.now - start).seconds * 1000)
            read()
            return nil
        }
        guard let error = sending.error else {
            Metrics.event("player.stationSkipIgnored", "\(Int((clock.now - sentAt).seconds)) s")
            return (.notSkipped, nil)
        }
        // Lo que se entiende se dice; lo demás, que no se ha podido pasar.
        switch PlayerError(error, title: station?.title ?? "") {
        case let known where [.offline, .deviceLimit, .serviceInterrupted].contains(known): return (known, error)
        default: return (.notSkipped, error)
        }
    }

    /// El sistema ya está en otra.
    private var hasLeft: Bool {
        guard let leaving, let now = backend.stationEntries.current else { return leaving == nil }
        return !now.isSame(as: leaving)
    }

    /// Espera a que se cumpla algo. Devuelve si se ha cumplido.
    private func wait(_ limit: Duration, until isDone: @MainActor () -> Bool) async -> Bool {
        let start = clock.now
        while !isDone() {
            guard !Task.isCancelled, clock.now - start < limit else { return false }
            try? await clock.sleep(for: .milliseconds(30))
        }
        return true
    }

    /// Cómo va un salto.
    @MainActor private final class Sending {
        var acceptedAt: ContinuousClock.Instant?
        var error: (any Error)?
        /// Lo que se haga después sigue siendo cosa suya.
        var isCurrent = true
    }
}
