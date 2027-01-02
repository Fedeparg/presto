import Foundation
import Metrics
import Observation

/// Única puerta al reproductor. La cola de verdad es `queue`; al reproductor del sistema solo
/// se le da una ventana de ella (ver `QueueWindow`).
///
/// Las órdenes vuelven al momento y el resultado se ve en `status` y `lastError`. Una orden
/// nueva anula la anterior.
@MainActor
@Observable
public final class PlayerEngine {
    public enum Status: Sendable, Hashable {
        /// No hay nada cargado, o se ha acabado la lista.
        case stopped
        /// Se ha pedido una pista y todavía no suena.
        case loading
        case playing
        case paused
    }

    // MARK: Estado observable

    public private(set) var status: Status = .stopped
    public private(set) var queue = PlaybackQueue()
    public private(set) var lastError: PlayerError?
    /// Cuántos fallos ha habido: distingue uno nuevo, aunque sea igual, del que ya se ha contado.
    public private(set) var failureCount = 0
    /// Qué suena según el sistema cuando es una emisora (en directo, el programa o la canción).
    public private(set) var stationNowPlaying: String?

    /// Lo que suena en una emisora que no es en directo, en cuanto se sabe.
    public var stationEntry: StationEntry? { station.entry }
    /// Suena una emisora de canciones: se puede pasar a otra y moverse por la que suena.
    public var stationHasSongs: Bool { station.hasSongs }
    /// Cuántas veces no se ha podido pasar de canción en una emisora, y por qué la última. La música sigue sonando.
    public var stationSkipFailures: Int { station.skipFailures }
    public var stationSkipError: PlayerError? { station.skipError }

    public var currentTrack: PlayableTrack? { queue.current?.track }
    public var isShuffled: Bool { queue.isShuffled }
    public var repeatMode: RepeatMode { queue.repeatMode }

    /// Volumen propio, de 0 a 1. No hace nada si `isVolumeControlAvailable` es `false`.
    public var volume: Double = 1 {
        didSet {
            let clamped = min(max(volume, 0), 1)
            if clamped != volume { volume = clamped }
            backend.setVolume(clamped)
        }
    }

    public var isVolumeControlAvailable: Bool { backend.isVolumeControlAvailable }

    /// Deja hecho lo que solo pasa una vez por sesión, para que no lo espere la primera canción: conectar con el servicio de
    /// audio y cargar la biblioteca del sistema. No suena nada. Para el hilo principal mientras conecta.
    public func warmUp() {
        backend.setVolume(volume)
        backend.loadLibrary()
    }

    /// Segundos de fundido entre una canción y la siguiente, de 1 a 12. `nil`, sin fundido, que es
    /// como nace. No hace nada si el reproductor del sistema no tiene la función.
    ///
    /// Al sistema se le dice justo antes de darle una cola nueva, que es cuando lo lee. Por eso
    /// cambiarlo con música sonando no toca lo que suena: vale desde la siguiente cola, y la
    /// siguiente orden que cambie de canción (elegir una, siguiente, anterior) lleva cola nueva. No
    /// cuentan las teclas multimedia ni que la lista avance sola: eso lo hace el sistema con la cola
    /// que ya tiene, y rehacerla en ese momento cortaría la canción que empieza.
    @ObservationIgnored public var crossfade: Double? {
        didSet {
            let normalized = CrossfadeControl.normalized(crossfade)
            if normalized != crossfade { crossfade = normalized }
        }
    }

    /// El reproductor del sistema tiene fundido entre canciones. Se puede preguntar sin crear el
    /// motor, que arrancaría el servicio de audio.
    public static var isCrossfadeAvailable: Bool { CrossfadeControl.isAvailable() }
    /// Los segundos que admite el sistema.
    public nonisolated static let crossfadeRange = CrossfadeControl.range

    /// Sube cada vez que se ha leído la posición de verdad: al darse por buena una orden, al dar la
    /// vuelta con «repetir», tras un salto desde fuera… Quien la extrapole tiene que volver a mirarla.
    public private(set) var readingCount = 0

    /// Segundo actual. No es observable a propósito: la interfaz lo consulta mientras se vea.
    /// Leerlo no sale del proceso (el reproductor lo extrapola).
    public var position: TimeInterval {
        // Con una orden a medias el sistema puede no saber aún la posición: se usa la última muestra.
        if order != nil { return orderPosition }
        guard status != .stopped, !isStation || station.entry?.song != nil && !station.isAhead else { return 0 }
        if let heldPosition { return heldPosition }
        if status == .paused, let askedPlace { return askedPlace.position }
        // Justo después de un cambio el sistema puede no saberla, y es cuando ya se acaba de leer.
        if let reading, reading.isRunning == (status == .playing), clock.now - reading.at < Self.readingLifetime {
            return reading.position(at: clock.now)
        }
        return max(backend.time, 0)
    }

    public var duration: TimeInterval? { isStation ? station.entry?.song?.duration : currentTrack?.duration }

    /// Reanudar pone una cola nueva, así que hay que cargar otra vez la canción aunque ya hubiera empezado: se ha acabado la
    /// lista, ha fallado, se ha caído el servicio de audio o el sistema no está donde se ha pedido. Sonando, `false`.
    ///
    /// No es observable, pero cuando pasa a `true` en pausa cambia también `readingCount`, `status`, `failureCount`
    /// o la canción.
    public var needsNewQueue: Bool {
        switch status {
        case .playing, .loading: return false
        case .stopped: return !queue.isEmpty
        case .paused:
            // Un salto en pausa que aún no ha salido es en la misma cola.
            if let order, order.isSeek { return false }
            return hasUnsentJump || !isWindowSent || lastError != nil || heldPosition != nil || order.map { $0.base != 0 } ?? false
        }
    }

    // MARK: Interno

    /// Una orden de «que suene esto» hasta que se confirma que suena.
    private struct Order {
        let id: Int
        let name: String
        /// Posición esperada en la ventana del sistema. Cambia si hay que esperar para meterla (`bring`).
        var index: Int
        /// Segundo en el que tiene que arrancar. Cambia si se mueve la barra mientras carga (`isLoading`).
        var base: Double
        /// Es un salto dentro de la ventana, no una cola nueva.
        let isJump: Bool
        /// Lleva una cola nueva, o mueve la posición de una que no se sabe si ha acabado de cargar.
        let isFresh: Bool
        /// Lo que se puede volver a intentar si no sale bien.
        let retries: Retries
        /// Mueve la posición dentro de la canción cargada.
        let isSeek: Bool
        /// Por dónde iba la canción antes de moverla, y antes de los saltos anteriores que no se sabe si han llegado.
        let origins: [Reading]
        /// Cuándo se ha pedido.
        let at: ContinuousClock.Instant
        /// Ya se le ha dicho al sistema.
        var isSent = false
        /// Lo que se ha esperado para decírselo.
        var wait = 0.0
        /// Espera a que cargue la cola para mover la posición y sonar: todavía se le puede pedir otro sitio.
        var isLoading = false
    }

    /// Qué se puede intentar otra vez con una cola nueva: una vez por cada motivo, así que como mucho son tres colas.
    private struct Retries {
        /// El servicio de audio se ha cerrado o no contesta.
        var service = true
        /// El sistema no ha reconocido la canción que acababa de poner (`PlayerError.isTransient`).
        var preparation = true
    }

    /// La posición, leída cuando el sistema ya la sabía.
    private struct Reading {
        var position: TimeInterval
        var at: ContinuousClock.Instant
        var isRunning: Bool

        func position(at now: ContinuousClock.Instant) -> TimeInterval {
            max(position + (isRunning ? (now - at).seconds : 0), 0)
        }
    }

    /// Dónde tiene que estar la canción en pausa, recién movida o cambiada: el sistema puede decir aún el segundo de antes.
    private struct AskedPlace {
        let position: TimeInterval
        /// Lo que ha podido avanzar antes de pausarla.
        var slack: TimeInterval = 0
        let at: ContinuousClock.Instant

        func isMet(by reading: Reading?) -> Bool {
            reading.map { $0.position - position > -0.25 && $0.position - position < slack + 0.5 } ?? false
        }
    }

    /// Dos saltos dentro de la canción más seguidos que esto son parte de uno, como con una flecha pulsada, que se
    /// repite cada 30–180 ms: el primero sale en el acto y de los demás solo el último, cuando deja de haber más. Cada
    /// uno para el hilo principal 54–73 ms.
    static let seekGap = Duration.milliseconds(250)

    /// Lo que se espera, como mucho, a que el servicio de audio asimile un cambio de cola (visto: de 30 a 46 ms, y de 277 a
    /// 400 si le pide la ficha a Apple). Saltar antes no funciona: vuelve a empezar la actual o se queda en pausa. Y una cola
    /// nueva con el cambio de camino es peor que esperar: la música se corta, el sistema da «entrada inesperada» y hay que
    /// pedirla otra vez (visto: 1,4 s).
    static let queueSettleTime = Duration.milliseconds(1500)
    /// Lo que se le da al servicio para que quite de su cola las pistas que no reconoce.
    static let rejectionTime = Duration.seconds(1)
    /// The same while it does not show the last song that it was sent: a slow system looks just like that, and taking what is missing for
    /// rejected would lose it from the user's queue, or stop a song that plays.
    static let slowTime = Duration.seconds(5)
    static let preparationDelay = Duration.milliseconds(120)
    /// Lo mismo para cambiar la que ya hay preparada sin nada sonando: cada una es una cola nueva.
    static let replacementDelay = Duration.milliseconds(300)
    /// Lo que puede seguir cargando el servicio una canción de la que el sistema se ha quejado (visto: 31
    /// veces de 36, menos de esto).
    static let complaintTime = Duration.milliseconds(700)
    static let preparationLifetime = Duration.seconds(12)
    /// Lo que se espera para volver a pedir una canción que el sistema no ha reconocido. Lo más pronto que se ha visto
    /// funcionar son 0,42 s; para entonces ya la tiene cargada.
    static let retryDelay = Duration.milliseconds(500)
    /// Lo mismo con la orden de sonar ya dada, que el servicio cumple en cuanto carga aunque se haya quejado (visto 10
    /// veces, entre 0,45 y 0,68 s después). Pedirla otra vez justo entonces la corta nada más empezar.
    static let queuedRetryDelay = Duration.milliseconds(1500)
    /// En una emisora de canciones, la queja es lo normal: la entrada que se le da deja de estar en cuanto Apple pone la
    /// primera canción. Pedirla otra vez sería empezar con otra, así que se le da más tiempo.
    static let stationRetryDelay = Duration.seconds(3)
    /// Recién puesta una cola, el sistema dice un momento que no tiene ninguna. Si dura más, es que se ha perdido.
    static let lostTime = 0.3
    /// How long a load may go without an answer before it is given up for lost. On a bad network the system answers by itself, with the
    /// song or with an error, and its own requests give up after 60 s: this is twice that, so as never to cut off one that is coming.
    static let loadLimit = Duration.seconds(120)
    static let orderTimeout = 12.0
    /// Lo mismo aunque el reloj vaya y venga: la que empieza a sonar justo antes de `orderTimeout` tiene tiempo de
    /// confirmarse, y la que no acaba de arrancar no se queda así para siempre.
    static let startLimit = 15.0
    /// Pasado este tiempo sin que el salto surta efecto, se carga la pista con una cola nueva.
    static let jumpTimeout = 1.5
    /// Lo que vale una lectura de la posición sin volver a preguntar.
    static let readingLifetime = Duration.milliseconds(250)
    /// Al entrar una pista el sistema puede adelantar su reloj y rebobinarlo cuando arranca el audio
    /// (ver `StartDetector`): pasado este rato ya dice la verdad.
    static let rereadingDelay = Duration.seconds(1)
    /// Lo que puede tardar el sistema en callarse.
    nonisolated static let silenceTime = Duration.seconds(1)
    /// Lo que puede seguir el sistema en la canción de antes después de volver un salto.
    static let landingTime = Duration.milliseconds(500)
    /// Lo que puede seguir diciendo el segundo de antes tras mover la canción en pausa (medido: 150 ms).
    static let askedPlaceLifetime = Duration.seconds(1)
    /// Lo que tiene que durar una pausa a mitad de una orden para creérsela.
    static let leavingTime = 0.5
    /// Segundos sin los que no da tiempo a comprobar que una pista suena: se acaba antes.
    static let unconfirmableTail = StartDetector.settleTime + 0.7

    @ObservationIgnored private let backend: any PlayerBackend
    @ObservationIgnored private let clock: EngineClock
    @ObservationIgnored private var window = QueueWindow()
    /// `window` ya está en el sistema. Es `false` desde que se decide una cola nueva hasta que se envía.
    @ObservationIgnored private var isWindowSent = false
    /// Por dónde seguir cuando no vale lo que tenga el sistema: se le ha caído la cola, la orden ha
    /// fallado o se ha pausado antes de mandársela. Con valor, lo siguiente que suene va con cola nueva.
    @ObservationIgnored private var heldPosition: TimeInterval?
    @ObservationIgnored private var order: Order?
    @ObservationIgnored private var orderTask: Task<Void, Never>?
    @ObservationIgnored private var orderCount = 0
    @ObservationIgnored private var orderPosition: TimeInterval = 0
    /// La orden que puso la cola que el sistema está cargando, aunque ya se haya cancelado. Hasta que acabe no hay dónde
    /// mover la posición, y el sistema puede no hacer caso sin decirlo. `nil`, cargada.
    @ObservationIgnored private var loadingOrder: Int?
    /// La orden que se está dando ahora mismo, antes de que `begin` vuelva; y la última que ha salido así.
    @ObservationIgnored private var startingOrder: Int?
    @ObservationIgnored private var sentOrder: Int?
    /// Segundos desde que se pulsó hasta ahora, si se sabe. Solo para las medidas.
    @ObservationIgnored public var inputDelay: (@MainActor () -> Double)?
    /// Esa carga, mientras dura. Quien quiera sonar después espera a la misma: pedir otra haría empezar de nuevo al servicio.
    @ObservationIgnored private var loadTask: (id: Int, answer: LoadAnswer)?
    @ObservationIgnored private var loadCount = 0
    @ObservationIgnored private var endedLoad = 0
    /// El servicio tiene ya la orden de sonar y la cumplirá al acabar de cargar. Para que no suene hay que pausar.
    @ObservationIgnored private var isPlayQueued = false
    @ObservationIgnored private var askedPlace: AskedPlace?
    /// El último salto a otra canción mandado al sistema, aunque su orden ya se haya cancelado, y cuándo ha vuelto.
    @ObservationIgnored private var landing: (order: Int, returnedAt: ContinuousClock.Instant?)?
    /// Los saltos que el servicio no ha contestado, por orden y con su hora. `landing` solo sabe del último.
    @ObservationIgnored private var jumpsOut: [Int: ContinuousClock.Instant] = [:]
    /// La última posición leída de la pista actual.
    @ObservationIgnored private var reading: Reading?
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var recheckTask: Task<Void, Never>?
    @ObservationIgnored private var reconcileTask: Task<Void, Never>?
    @ObservationIgnored private var lastEdit: ContinuousClock.Instant?
    /// The last song of the last change to what comes next in the system's queue. Once it shows it, it is not going to show any more.
    @ObservationIgnored private var lastSent: QueueWindow.Slot?
    /// The songs that the system does not show, and since when it has been exactly those.
    @ObservationIgnored private var missing: (slots: [QueueWindow.Slot], since: ContinuousClock.Instant)?
    /// Se ha retocado la cola y aún no se sabe que el servicio lo tenga.
    @ObservationIgnored private var hasEditOut = false
    /// Lo que hay que llevar sin cambiar de canción para retocar la cola, si no corre prisa: quien pasa canciones pulsaría
    /// dentro de `queueSettleTime`.
    @ObservationIgnored var quietTime = Duration.milliseconds(1500)
    /// Una canción que no está en la cola del sistema se mete en ella (`bring`). Si no, va con cola nueva.
    @ObservationIgnored var keepsQueue = true
    /// Las canciones que se dejan detrás entonces.
    @ObservationIgnored var refill = QueueWindow.refill
    /// La última vez que se ha cambiado de canción, o que el ratón ha dejado una preparada: puede que vaya a «siguiente».
    @ObservationIgnored private var lastMove: ContinuousClock.Instant?
    /// El usuario quiere que suene algo, aunque ahora mismo no suene por un error.
    @ObservationIgnored private var wantsToPlay = false
    /// Se ha mandado sonar con la pista a punto de acabar: que se pare es que ha acabado.
    @ObservationIgnored private var isEnding = false
    /// El último salto dentro de una canción pedido con `seek(to:)`: en cuál y cuándo.
    @ObservationIgnored private var lastSeek: (item: QueueItem.ID, at: ContinuousClock.Instant)?
    /// Cuándo se ha parado lo que sonaba sin que se haya pedido desde aquí.
    @ObservationIgnored private var stoppedAt: ContinuousClock.Instant?
    /// Cuándo se ha pausado el sistema desde aquí por última vez.
    @ObservationIgnored private var silencedAt: ContinuousClock.Instant?
    /// Las órdenes que se le han dado al sistema y no han vuelto, también las canceladas: pueden sonar al acabar.
    @ObservationIgnored private var ordersOut = 0
    /// Se ha callado con alguna sin volver, y todavía no vale que el sistema diga que suena.
    @ObservationIgnored private var pauseWatch: PauseWatch?
    @ObservationIgnored private var rng = SystemRandomNumberGenerator()

    /// Canción preparada, por si se pulsa. Vive en la ventana, nunca en `queue`.
    @ObservationIgnored private var prepared: PlayableTrack?
    /// La preparada es lo único que hay en el reproductor (no había nada cargado).
    @ObservationIgnored private var isPreparedAlone = false
    /// Lo que ha dicho el sistema al prepararla, si se ha quejado.
    @ObservationIgnored private var loneComplaint: (any Error)?
    /// Cuándo se ha quejado el sistema de la última cola.
    @ObservationIgnored private var complainedAt: ContinuousClock.Instant?
    @ObservationIgnored private var preparationTask: Task<Void, Never>?
    /// Tiene el ratón encima desde hace menos de `preparationDelay`.
    @ObservationIgnored private var waiting: PlayableTrack?
    @ObservationIgnored private var loneLoadTask: Task<Void, Never>?
    @ObservationIgnored private var isStation = false
    @ObservationIgnored private let station: StationPlayback
    /// El fundido que tiene el sistema porque se le ha pedido. `nil`, ninguno, que es como arranca.
    @ObservationIgnored private var systemCrossfade: Double?
    /// El sistema aún no tiene el fundido que se quiere: hace falta una cola nueva para decírselo.
    private var isCrossfadePending: Bool { backend.isCrossfadeAvailable && crossfade != systemCrossfade }

    /// - Parameter developerToken: el token de app que usa el cliente de la API.
    public convenience init(developerToken: @escaping @Sendable () async throws -> String) {
        self.init(backend: MusicKitBackend(developerToken: developerToken))
        #if !PRESTO_PUBLICA
        // Para comparar con una cola nueva en cada clic.
        keepsQueue = ProcessInfo.processInfo.environment["PRESTO_NEW_QUEUES"] != "1"
        #endif
    }

    init(backend: any PlayerBackend, clock: EngineClock = EngineClock()) {
        self.backend = backend
        self.clock = clock
        station = StationPlayback(backend: backend, clock: clock)
        backend.onChange = { [weak self] in self?.scheduleSync() }
        connectStation()
    }

    // MARK: Reproducir

    /// Reproduce una lista empezando por `index`.
    public func play(_ tracks: [PlayableTrack], startingAt index: Int = 0) {
        guard tracks.indices.contains(index) else { return }
        let target = tracks[index]
        guard target.isPlayable else { return fail(.notPlayable(title: target.title), step: "sin pedirla") }
        // Hay un salto sin mandar: el sistema sigue en la canción de antes y no valen los atajos.
        let isBehind = hasUnsentJump
        let playable = tracks.filter(\.isPlayable)
        let start = tracks[..<index].count { $0.isPlayable }
        queue.load(playable, startingAt: start, using: &rng)
        if target.kind == .station { return startFresh("emisora") }

        // Con un cambio de fundido pendiente no valen los atajos: tiene que ser una cola nueva.
        let canReuse = !isCrossfadePending
        if canReuse, isPreparedAlone, prepared?.isSameRecording(as: target) == true {
            window.slots = [slot(for: queue.current!)]
            window.index = 0
            isWindowSent = true
            forgetPreparation()
            // Puede que todavía se esté preparando.
            if loneLoadTask != nil { return finishLoadingAndPlay("preparada", at: 0) }
            loadingOrder = nil
            let complaint = loneComplaint
            return begin("preparada", at: 0, isFresh: true) { [weak self] backend in
                guard let complaint else { return try await backend.play() }
                // El servicio la cumple en cuanto cargue. Si no llega a sonar, se pide otra vez, como con cualquier otra.
                self?.isPlayQueued = true
                backend.playLoaded()
                throw complaint
            }
        }
        // Es la misma que ya está sonando o en pausa: basta con volver al principio.
        if canReuse, !isBehind, canJump, window.slots[window.index].track.isSameRecording(as: target) {
            window.slots[window.index] = slot(for: queue.current!)
            forgetPreparation()
            return move(to: 0, "desde el principio", metric: "player.timeToSound", playing: true)
        }
        // Si es justo la que el sistema tiene como siguiente, ya está cargada (o a medias). Sale a
        // cuenta aunque haya que esperar a que se asimile: una cola nueva competiría con esa carga
        // (medido: 925 ms con el ratón encima 0,3 s, peor que sin preparar).
        let next = window.index + 1
        if canReuse, order == nil, loadingOrder == nil, timeUntilJump != nil, window.slots.indices.contains(next), window.slots[next].track.isSameRecording(as: target) {
            window.slots[next] = slot(for: queue.current!)
            forgetPreparation()
            return jump(to: next, "preparada")
        }
        if canReuse { goToCurrent("clic", forcePlay: true) } else { startFresh("clic") }
    }

    /// Baraja la lista y reproduce empezando por una al azar.
    public func playShuffled(_ tracks: [PlayableTrack]) {
        let playable = tracks.filter(\.isPlayable)
        guard let first = playable.indices.randomElement(using: &rng) else { return }
        queue.setShuffled(true, using: &rng)
        play(playable, startingAt: first)
    }

    public func pause() {
        guard status == .playing || status == .loading else { return }
        var target: TimeInterval?
        // Ha cambiado de canción y el sistema aún no lo sabe: se le dice igual, sin que suene.
        let jump = hasUnsentJump && isWindowSent ? order?.name : nil
        if jump != nil {
            heldPosition = nil
        } else if let order, !order.isSent, order.isSeek {
            // La canción es la misma, pero no se ha llegado a mover: que se quede donde se ha pedido.
            target = order.base
        } else if let order, !order.isSent {
            // El sistema sigue en la canción de antes: ni la ventana ni su posición son las de esta.
            isWindowSent = false
            heldPosition = order.base
        } else if let order, !isWindowSent || order.isFresh && order.base > 0 && status == .loading {
            // La cola nueva está cargando y puede que aún no se haya movido hasta ahí. O el sistema se ha quejado de la
            // canción y aún no se sabe si suena: al reanudar irá con otra cola, y ha de ser desde el mismo sitio.
            heldPosition = order.base
        } else if let order {
            askedPlace = AskedPlace(position: orderPosition, slack: (clock.now - order.at).seconds, at: clock.now)
        }
        let isMidOrder = order != nil || landing != nil
        cancelOrder()
        wantsToPlay = false
        isEnding = false
        reading = nil
        // Con el sistema ya en pausa no hay nada que callar, y el servicio no manda la posición que borra esa orden: el salto
        // se quedaría esperándola.
        if jump == nil || backend.isPlaying || ordersOut > 0 { silence(isMidOrder: isMidOrder) }
        status = .paused
        Metrics.event("player.pause")
        if let target {
            move(to: target, "salto", playing: false)
        } else if let jump {
            goToCurrent(jump)
        } else {
            scheduleReconcile()
        }
    }

    /// Sigue donde estaba. Si la lista se había acabado, vuelve a empezarla.
    public func resume() {
        switch status {
        case .playing, .loading: return
        case .paused:
            // Un salto en pausa que aún no ha salido.
            if let order, order.isSeek { return move(to: order.base, "salto", playing: true) }
            if let order, hasUnsentJump, isWindowSent { return goToCurrent(order.name, forcePlay: true) }
            // Tras un error, con la cola nueva sin enviar o aún sin mover, no hay nada que reanudar en el sistema. Con un
            // salto a otra canción sin salir, tampoco: sigue en la de antes.
            if needsNewQueue { return startFresh("reanudar", from: heldPosition ?? order?.base ?? 0) }
            // Mientras carga, lo que diga el sistema es de la canción de antes.
            if loadingOrder != nil { return finishLoadingAndPlay("reanudar", at: window.index) }
            // Preguntada ahora, salvo recién movida: el sistema dice aún el segundo de antes, y desde él se reharía la cola.
            begin("reanudar", at: window.index, base: askedPlace?.position ?? max(backend.time, 0)) { try await $0.play() }
        case .stopped:
            // Si se ha añadido algo después de acabar, se sigue por ahí.
            if queue.advance() || queue.restart() { startFresh("reiniciar") }
        }
    }

    public func togglePlayPause() {
        if status == .playing || status == .loading { pause() } else { resume() }
    }

    /// Se calla y vuelve al principio de la canción. La cola se queda como estaba, y al reanudar sigue por ahí. Una
    /// emisora en directo no tiene principio: solo se calla.
    public func stopAtStart() {
        pause()
        if status == .paused { seek(to: 0, after: .zero) }
    }

    /// Para y vacía la cola. El historial se conserva.
    public func stop() {
        cancelOrder()
        forgetPreparation()
        backend.stop()
        silencedAt = clock.now
        isPlayQueued = false
        queue.clear()
        window = QueueWindow()
        isWindowSent = false
        heldPosition = nil
        (askedPlace, landing, loadingOrder) = (nil, nil, nil)
        lastError = nil
        wantsToPlay = false
        status = .stopped
        stationNowPlaying = nil
        isStation = false
        station.reset(to: nil)
    }

    /// Vuelve a leer la posición, por si se ha movido desde fuera sin que el sistema avise. No
    /// bloquea: cuando la tenga, sube `readingCount`.
    public func refreshPosition() {
        guard order == nil, !isStation || station.hasSongs, status == .playing || status == .paused else { return }
        scheduleSync()
    }

    // MARK: Moverse por la cola

    public func skipToNext() {
        if isStation { return skipStation(1) }
        if queue.current == nil {
            // Con la lista acabada se enseña la primera, así que la siguiente es la segunda.
            var next = queue
            next.rewind()
            guard next.advance(), next.advance() else { return }
            queue = next
        } else {
            guard queue.advance() else { return }
        }
        goToCurrent("siguiente")
    }

    /// Vuelve al principio de la pista si lleva más de 3 segundos; si no, va a la anterior.
    public func skipToPrevious() {
        if isStation { return skipStation(-1) }
        guard queue.current != nil else { return }
        // Recién acabada la canción, el segundo que da el sistema es ya de la siguiente: se vuelve al principio de esta.
        let hasJustEnded = order == nil && timeUntilJump != nil && systemIndex.map { $0 > window.index } ?? false
        guard position <= 3, !hasJustEnded, queue.goBack() else { return seek(to: 0, after: .zero) }
        goToCurrent("anterior")
    }

    /// Va a una pista de la cola, pendiente o ya pasada, y la reproduce.
    public func skip(to id: QueueItem.ID) {
        guard queue.current?.id != id, queue.jump(to: id) else { return }
        goToCurrent("fila de la cola", forcePlay: true)
    }

    public func seek(to seconds: TimeInterval) {
        guard let item = queue.current?.id else { return }
        let isRepeated = lastSeek.map { $0.item == item && clock.now - $0.at < Self.seekGap } ?? false
        lastSeek = (item, clock.now)
        seek(to: seconds, after: isRepeated ? Self.seekGap : .zero)
    }

    private func seek(to seconds: TimeInterval, after wait: Duration) {
        if isStation { return seekStation(to: seconds, after: wait) }
        guard !window.isEmpty, queue.current != nil else { return }
        let target = min(max(seconds, 0), max((duration ?? .infinity) - 0.5, 0))
        if hasUnsentJump { isWindowSent = false }
        guard isWindowSent, lastError == nil, heldPosition == nil else {
            // Sin la canción en el sistema no hay dónde saltar: si tiene que sonar, con cola nueva
            // desde ahí; si no, se recuerda para cuando se reanude.
            if status == .playing || status == .loading { return startFresh("salto", from: target) }
            cancelOrder()
            heldPosition = target
            return
        }
        cancelPreparation()
        // Cerca del final, la preparada podría entrar sola antes de que se recoloque la ventana.
        if order == nil, window.preparedIndex != nil, isPreparationRisky(at: target), canJump, canEdit {
            apply(window.edits(for: queue, prepared: nil))
        }
        move(to: target, "salto", playing: status == .playing || status == .loading, after: wait)
    }

    /// Mueve la posición dentro de la canción que ya tiene el sistema. Con la cola cargando no se le dice nada: el servicio
    /// no contesta hasta que acaba, y el hilo principal se quedaría esperándolo (medido: de 0,6 a 1 s). Sonando, va desde
    /// ahí en cuanto cargue; en pausa, se recuerda el sitio para cuando se reanude.
    private func move(to target: TimeInterval, _ name: String, metric: String = "player.seek", playing: Bool, after wait: Duration = .zero) {
        if isStation { return seekStation(to: target, after: wait) }
        if loadingOrder != nil {
            if playing {
                guard order?.isLoading == true else { return finishLoadingAndPlay(name, at: window.index, from: target) }
                // Arrancaría por el principio. Va detrás de la orden de sonar, así que la canción no llega a oírse.
                if isPlayQueued, target > 0 {
                    isPlayQueued = false
                    backend.pause()
                }
                order?.base = target
                orderPosition = target
            } else {
                cancelOrder()
                heldPosition = target
            }
            // Ha cambiado el sitio o `needsNewQueue`, y nada más lo diría.
            readingCount += 1
            return
        }
        let index = window.index, asked = clock.now
        let isFresh = order?.isFresh ?? false
        begin(name, metric: metric, at: index, base: target, after: wait, isSeek: true, waitsForService: { true }, isFresh: isFresh, playing: playing) { [weak self, clock, duration = duration] backend in
            // La canción ha podido acabar entretanto: el sistema ya está en la siguiente.
            if let self, let now = systemIndex, now != index {
                return startFresh(name, playing: playing, from: target)
            }
            // Mientras se esperaba a que no hubiera más saltos, la barra ha seguido: si no, daría un paso atrás. Al
            // principio no, que se comería el arranque de la canción.
            let hasRun = playing && wait > .zero && target > 0
            backend.seek(to: hasRun ? min(target + (clock.now - asked).seconds, max(target, (duration ?? .infinity) - 0.5)) : target)
            if playing { try await backend.play() }
        }
    }

    // MARK: Emisoras

    private func connectStation() {
        station.links = .init(
            isBusy: { [weak self] in self?.order != nil },
            shouldSound: { [weak self] in self?.shouldSound ?? false },
            skipLeaves: { [weak self] in
                // Mientras no conteste no se cambia la cola, tampoco la que se ponga después.
                guard let self else { return {} }
                orderCount += 1
                let id = orderCount
                jumpsOut[id] = clock.now
                return { [weak self] in self?.jumpsOut[id] = nil }
            },
            settled: { [weak self] in
                self?.readingCount += 1
                self?.scheduleSync()
            }
        )
    }

    /// Pasa de canción en una emisora. La cola es del sistema: ni se pone otra ni se le cambia nada.
    private func skipStation(_ step: Int) {
        guard station.hasSongs else { return }
        // Tras un fallo el sistema ya no la tiene, o no se sabe.
        guard !needsNewQueue, isWindowSent else { return startFresh("emisora") }
        guard step > 0 || position <= 3 && backend.stationEntries.hasPrevious else { return seek(to: 0, after: .zero) }
        (reading, askedPlace) = (nil, nil)
        station.skip(step)
        readingCount += 1
    }

    /// Mueve la posición de la canción que suena en una emisora.
    private func seekStation(to seconds: TimeInterval, after wait: Duration) {
        guard let duration, !station.isSkipping, isWindowSent, loadingOrder == nil, lastError == nil, heldPosition == nil else {
            // Quien lo ha pedido ya lo enseña movido.
            return readingCount += 1
        }
        let target = min(max(seconds, 0), max(duration - 0.5, 0)), playing = status == .playing || status == .loading
        begin("salto", metric: "player.seek", at: window.index, base: target, after: wait, isSeek: true, waitsForService: { true }, playing: playing) { backend in
            backend.seek(to: target)
            if playing { try await backend.play() }
        }
    }

    private func syncStation(isPlaying: Bool, reading: Reading?) {
        let (hasChanged, isPending) = station.read()
        if isPending { scheduleRecheck(after: .milliseconds(500)) }
        // Entre una canción y otra puede callarse un momento. Al acabar el salto se vuelve a mirar.
        guard !station.isSkipping else { return }
        status = isPlaying ? .playing : .paused
        guard station.hasSongs else { return }
        if hasChanged {
            askedPlace = nil
            scheduleRecheck(after: Self.rereadingDelay)
        } else if !isPlaying, let askedPlace, !askedPlace.isMet(by: reading), clock.now - askedPlace.at < Self.askedPlaceLifetime {
            return scheduleRecheck(after: Self.askedPlaceLifetime - (clock.now - askedPlace.at))
        }
        askedPlace = nil
        // Recién cambiada, la posición leída puede ser todavía de la de antes.
        self.reading = hasChanged ? nil : reading
        readingCount += 1
    }

    // MARK: Editar la cola

    public func playNext(_ tracks: [PlayableTrack]) { edit { $0.playNext(tracks.filter(\.isPlayable)) } }
    public func append(_ tracks: [PlayableTrack]) { edit { $0.append(tracks.filter(\.isPlayable)) } }
    /// Lo que faltaba por llegar de la lista que suena. Con el aleatorio puesto se mezcla con lo pendiente.
    public func appendRest(_ tracks: [PlayableTrack]) { edit { $0.appendRest(tracks.filter(\.isPlayable), using: &rng) } }
    /// Lo mismo si la lista suena en otro orden que el de llegada: `list` es toda ella, en ese orden.
    public func appendRest(of list: [PlaybackQueue.Arrival]) { edit { $0.appendRest(of: list.filter(\.track.isPlayable), using: &rng) } }
    /// Canciones de la reproducción automática, detrás de todo lo demás. Una emisora no: desde ella no se puede ir adelante ni
    /// atrás, así que nunca se sigue con una.
    public func appendAutoplay(_ tracks: [PlayableTrack]) { edit { $0.appendAutoplay(tracks.filter { $0.isPlayable && $0.kind != .station }) } }
    /// Quita las que aún no han sonado, y las devuelve.
    @discardableResult
    public func removeAutoplay() -> [PlayableTrack] {
        var gone: [PlayableTrack] = []
        edit { gone = $0.removeAutoplay() }
        return gone
    }
    public func remove(_ id: QueueItem.ID) { edit { $0.remove(id) } }
    /// `index` es la posición final dentro de lo pendiente.
    public func moveUpcoming(_ id: QueueItem.ID, to index: Int) { edit { $0.moveUpcoming(id, to: index) } }
    public func clearUpcoming() { edit { $0.clearUpcoming() } }
    public func clearHistory() { queue.clearHistory() }

    public func setShuffled(_ on: Bool) {
        queue.setShuffled(on, using: &rng)
        scheduleReconcile()
    }

    public func setRepeatMode(_ mode: RepeatMode) {
        queue.repeatMode = mode
        backend.repeatsCurrent = mode == .one
        scheduleReconcile()
    }

    private func edit(_ change: (inout PlaybackQueue) -> Void) {
        change(&queue)
        scheduleReconcile()
    }

    // MARK: Preparar por adelantado

    /// Prepara la canción que probablemente se pulse (ratón encima). No cambia `queue` ni lo que
    /// suena. Si llegan varias seguidas solo se prepara la última, y caduca sola a los 12 s.
    public func prepare(_ track: PlayableTrack) {
        guard track.isPlayable, track.kind != .station, !isStation, prepared != track else { return }
        prepare(track, after: isPreparedAlone ? Self.replacementDelay : Self.preparationDelay)
    }

    private func prepare(_ track: PlayableTrack, after delay: Duration) {
        preparationTask?.cancel()
        waiting = delay > .zero ? track : nil
        preparationTask = Task { [weak self, clock] in
            if delay > .zero { try? await clock.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            self?.waiting = nil
            await self?.runPreparation(track)
        }
    }

    /// Han apretado el botón del ratón: lo que tiene debajo se prepara ya, sin esperar a ver si se para ahí. Hasta que lo
    /// sueltan pasan de 60 a 120 ms.
    public func prepareNow() {
        if let waiting { prepare(waiting, after: .zero) }
    }

    /// Descarta la preparada (el ratón ha salido de la lista).
    public func cancelPreparation() {
        preparationTask?.cancel()
        preparationTask = nil
        waiting = nil
        guard prepared != nil else { return }
        // Estando parado se deja cargada: no estorba a nada y puede que vuelva el ratón.
        if isPreparedAlone { return }
        prepared = nil
        lastMove = clock.now
        scheduleReconcile()
    }

    private func runPreparation(_ track: PlayableTrack) async {
        if queue.current == nil {
            // De una en una: cambiar la cola a media preparación hace que la siguiente tarde
            // mucho más (medido: 2,3 s frente a 0,7).
            while let running = loneLoadTask { await running.value }
            while !Task.isCancelled, timeToLoad > .zero { try? await clock.sleep(for: min(timeToLoad, .milliseconds(20))) }
            guard !Task.isCancelled, queue.current == nil, loneLoadTask == nil else { return }
            loneLoadTask = Task { [weak self] in
                await self?.loadAlone(track)
                self?.loneLoadTask = nil
            }
            return
        }
        // Con una orden en marcha, primero que suene lo que se ha pedido.
        await waitForPendingOrder()
        guard !Task.isCancelled else { return }
        // Pegada al final de la actual podría llegar a sonar sin que nadie la pulse.
        let isNearEnd = isPreparationRisky(at: backend.time)
        // La actual y la siguiente de verdad ya están cargadas: no hay nada que hacer.
        let isLoaded = ([queue.current] + queue.next(1)).contains { $0?.track.isSameRecording(as: track) == true }
        prepared = isNearEnd || isLoaded ? nil : track
        reconcile()
        guard prepared != nil else { return }
        try? await clock.sleep(for: Self.preparationLifetime)
        guard !Task.isCancelled, prepared == track else { return }
        prepared = nil
        reconcile()
    }

    /// Desde `seconds` hasta el final hay menos de lo que vive una preparada. Con fundido, la siguiente entra esos
    /// segundos antes.
    private func isPreparationRisky(at seconds: Double) -> Bool {
        duration.map { $0 - seconds < Self.preparationLifetime.seconds + 5 + (systemCrossfade ?? 0) } ?? false
    }

    private func loadAlone(_ track: PlayableTrack) async {
        guard queue.current == nil else { return }
        let interval = Metrics.begin("player.prepare", track.title)
        do {
            sendCrossfade()
            try backend.setQueue([track], startingAt: 0)
            lastEdit = clock.now
            prepared = track
            isPreparedAlone = true
            loneComplaint = nil
            complainedAt = nil
            backend.setVolume(volume)
            // A station turns it off. Here, and not in the click, which puts no queue and would wait for it.
            backend.repeatsCurrent = queue.repeatMode == .one
            loadTask = nil
            try await waitForLoad(backend, playing: false)
            interval.end()
        } catch {
            noteComplaint(error)
            interval.end("no se pudo")
            // El sistema se ha quejado, pero la está cargando igual: sirve para el clic.
            if PlayerError(error, title: track.title).isTransient, backend.canPlayWhileLoading, isPreparedAlone, prepared == track {
                loneComplaint = error
                return
            }
            // Una preparación fallida no es un error para el usuario: ya fallará el clic.
            if isPreparedAlone, prepared == track { forgetPreparation() }
        }
    }

    private func forgetPreparation() {
        preparationTask?.cancel()
        preparationTask = nil
        waiting = nil
        prepared = nil
        isPreparedAlone = false
    }

    // MARK: Órdenes

    private func slot(for item: QueueItem) -> QueueWindow.Slot { .init(item: item.id, track: item.track) }

    /// Lo que hay que esperar para poder saltar dentro de la ventana. `nil` si no hay ventana
    /// con la que contar.
    private var timeUntilJump: Duration? {
        // Tras un error, esa misma cola podría volver a fallar.
        guard isWindowSent, lastError == nil, heldPosition == nil, !window.isEmpty, !isPreparedAlone, !isStation else { return nil }
        let wait = isSettled ? .zero : timeToSettle
        // Mientras asimila un cambio, la cola que enseña va y viene: se mira al ir a saltar.
        guard wait > .zero || backend.entryCount == window.slots.count else { return nil }
        return wait
    }

    /// El servicio tiene la cola tal como está en la ventana.
    private var isSettled: Bool { backend.hasConfirmedQueue && backend.entryCount == window.slots.count }

    private var timeToSettle: Duration { lastEdit.map { max(Self.queueSettleTime - (clock.now - $0), .zero) } ?? .zero }

    /// Lo que puede quedarle al servicio de cargar la cola que se le ha mandado, como mucho. Con el servicio caído, nada.
    private var timeToLoad: Duration {
        if backend.hasLostQueue { return .zero }
        if loadTask != nil { return Self.queueSettleTime }
        return complainedAt.map { max(Self.complaintTime - (clock.now - $0), .zero) } ?? .zero
    }

    /// La orden ha vuelto antes de que la cola cargue.
    private func noteComplaint(_ error: any Error) {
        if PlayerError(error, title: "").isTransient { complainedAt = clock.now }
    }

    /// Se puede cambiar la cola del servicio. Con una orden suya sin contestar, o con la copia del sistema sin confirmar, el
    /// cambio se apoyaría en una entrada que puede no tener ya, y se cerraría.
    private var canEdit: Bool {
        // Una respuesta que se pierde, porque el servicio se ha reiniciado, no puede dejar la cola quieta para siempre.
        loadTask == nil && !jumpsOut.values.contains { clock.now - $0 < .seconds(5) }
            && (landing == nil || landing?.returnedAt != nil) && isSettled && !isLanding && backend.currentIndex == window.index
    }

    /// Hay un salto que aún no ha salido hacia el sistema, así que `window.index` se le adelanta.
    private var hasUnsentJump: Bool { order.map { $0.isJump && !$0.isSent } ?? false }

    /// Se puede saltar ya mismo.
    private var canJump: Bool { timeUntilJump == .zero }

    /// Lleva el reproductor a `queue.current`, por el camino más corto.
    private func goToCurrent(_ name: String, forcePlay: Bool = false) {
        guard let item = queue.current else { return }
        let shouldPlay = forcePlay || wantsToPlay
        forgetPreparation()
        // Mientras carga una cola, nombrar otra entrada pararía el hilo principal hasta que acabe.
        // Con un cambio de la cola a medio asimilar sale a cuenta esperarlo (casi siempre, menos de 400 ms): una cola nueva tarda de 0,6
        // a 1,3 s en sonar.
        let hasLiveQueue = timeUntilJump != nil && loadingOrder == nil && !isCrossfadePending && item.track.kind != .station
        if hasLiveQueue, let i = window.position(of: item.id, near: window.index) {
            jump(to: i, name, playing: shouldPlay)
        } else if hasLiveQueue, keepsQueue {
            bring(item, name, playing: shouldPlay)
        } else {
            startFresh(name, playing: shouldPlay)
        }
    }

    /// Por dónde va el sistema en la ventana. `nil` mientras asimila un cambio de cola.
    private var systemIndex: Int? { backend.entryCount == window.slots.count ? backend.currentIndex : nil }

    /// El sistema sigue en la canción de antes porque aún no ha acabado el salto. No es que la hayan cambiado desde fuera.
    private var isLanding: Bool {
        guard let landing, let systemIndex, systemIndex != window.index else { return false }
        return landing.returnedAt.map { clock.now - $0 < Self.landingTime } ?? true
    }

    private func jump(to index: Int, _ name: String, playing: Bool = true) {
        // «Siguiente» y «anterior» parten de donde esté el sistema. Con otra orden a medias
        // no se sabe dónde está, y hay que nombrar la entrada.
        // Si solo falta que suene un salto que el servicio ya ha hecho (tarda de 3 a 12 ms), sí: está en la de ese salto,
        // aunque el sistema aún no lo enseñe.
        let hasLanded = order.map { $0.isJump && landing?.order == $0.id && landing?.returnedAt != nil } ?? false
        let start = window.index, step = order == nil || hasLanded ? index - start : 0
        let wait = timeUntilJump ?? .zero
        window.index = index
        lastMove = clock.now
        // La canción ha podido acabarse, o haberla cambiado alguien desde fuera, sin que el motor lo sepa aún: un paso
        // desde ahí se saltaría la pedida.
        let isThere = { [weak self] in abs(step) == 1 && !hasLanded && self?.systemIndex == index }
        let canStep = { [weak self] in abs(step) == 1 && (hasLanded || self?.systemIndex ?? start == start) }
        begin(name, at: index, after: wait, unless: { [weak self] in self?.isSettled ?? true }, isJump: true, waitsForService: { !isThere() && !canStep() }, playing: playing) { [weak self] backend in
            if isThere() {
                if playing { try await self?.join(backend) }
                return
            }
            // No se ha aclarado en ese rato.
            if let self, wait > .zero, systemIndex == nil { return startFresh(name, playing: playing) }
            // Nombrar una entrada que el servicio no tiene no lleva a ningún sitio.
            if let self, !canStep(), !backend.hasConfirmedQueue { return startFresh(name, playing: playing) }
            try await self?.land(playing: playing) {
                if !canStep() {
                    backend.select(index)
                } else if step == 1 {
                    try await backend.skipToNext()
                } else {
                    try await backend.skipToPrevious()
                }
            }
        }
    }

    /// Cambia de canción y la deja sonando, o en pausa.
    private func land(playing: Bool, _ move: () async throws -> Void) async throws {
        let id = order?.id ?? 0
        landing = (id, nil)
        jumpsOut[id] = clock.now
        defer {
            jumpsOut[id] = nil
            finishLanding(id)
        }
        try await move()
        jumpsOut[id] = nil
        // Sin esto, el salto puede dejar el reproductor en pausa. Vale lo que se quiera ahora, no al pedirlo: han podido
        // pausar mientras saltaba, o pausar y reanudar, y ese «sonar» ha salido antes de que el salto acabara.
        finishLanding(id)
        guard shouldSound else { return }
        try await backend.play()
        // De un salto pedido en pausa `begin` no espera que suene nada: si lo han vuelto a pausar, se calla aquí.
        if !playing, status == .paused { silence() }
    }

    /// Mete una canción detrás de la que tiene el sistema y salta a ella. Con una cola nueva, macOS da la música por parada
    /// (`Stopped`) y rehace la tarjeta «Ahora suena» de la barra de menús, que frena todo el Mac; y tarda más en sonar.
    ///
    /// Hasta que el servicio la tiene sigue sonando la de antes. De lo que queda alrededor se encarga `reconcile`.
    private func bring(_ item: QueueItem, _ name: String, playing: Bool) {
        forgetPreparation()
        lastMove = clock.now
        let next = queue.next(QueueWindow.lookahead)
        var isIn = false, hasFailed = false
        let isReady: @MainActor () -> Bool = { [weak self] in
            guard let self, !hasFailed else { return true }
            if isIn { return isSettled }
            // Mientras se esperaba ha podido acabarse la canción, o quedarse un salto sin mandar.
            if isSettled, !isLanding, landing?.returnedAt != nil || landing == nil, let systemIndex { window.index = systemIndex }
            guard canEdit else { return false }
            let place = window.index + 1
            isIn = apply([.init(range: place..<place, slots: ([item] + next).map(slot))])
            hasFailed = !isIn
            order?.index = place
            return hasFailed
        }
        begin(name, at: window.index + 1, after: Self.queueSettleTime, unless: isReady, isJump: true, playing: playing) { [weak self] backend in
            guard let self, let index = order?.index else { return }
            guard isIn, isSettled, let now = systemIndex, now == index || now == index - 1 else { return startFresh(name, playing: playing) }
            window.index = index
            if now == index {
                if playing { try await join(backend) }
                return
            }
            try await land(playing: playing) { try await backend.skipToNext() }
        }
    }

    private func finishLanding(_ id: Int) {
        guard let landing, landing.order == id, landing.returnedAt == nil else { return }
        self.landing?.returnedAt = clock.now
        // Lo que se haya dejado de recoger entretanto.
        scheduleSync()
    }

    /// Tiene que estar sonando lo que hay en el sistema. Con una cola nueva de camino, no: ya lo pide ella cuando carga, y
    /// hasta entonces se puede mover la barra sin que se oiga el principio.
    private var shouldSound: Bool {
        guard status == .playing || status == .loading else { return false }
        return order.map { !$0.isFresh } ?? true
    }

    /// El sistema ha llegado antes a la canción pedida. No se vigila que arranque, porque no empieza ahora: con fundido
    /// ya va por el segundo 3. Por dónde va, y si suena, lo recoge `sync()`.
    private func join(_ backend: any PlayerBackend) async throws {
        try await backend.play()
        guard !Task.isCancelled, let order else { return }
        status = .playing
        queue.markCurrentHeard()
        finishOrder(order)
        scheduleRecheck(after: Self.rereadingDelay)
    }

    /// Cola nueva en el sistema: la anterior, la actual y las dos siguientes.
    /// - Parameter seconds: por dónde empieza la actual.
    private func startFresh(_ name: String, playing: Bool = true, retries: Retries = Retries(), from seconds: TimeInterval = 0) {
        guard let item = queue.current else { return }
        forgetPreparation()
        isStation = item.track.kind == .station
        stationNowPlaying = nil
        station.reset(to: isStation ? item.track : nil)
        lastMove = clock.now
        let before = isStation ? [] : queue.previous.suffix(1)
        let next = isStation ? [] : queue.next(QueueWindow.lookahead)
        window.slots = (before + [item] + next).map(slot)
        window.index = before.count
        let index = window.index
        isWindowSent = false
        let tracks = window.slots.map(\.track), last = next.last.map(slot)
        let seconds = isStation ? 0 : seconds
        // Un cambio que vaya de camino se apoya en la cola de ahora: si al llegar se encuentra otra, el servicio se cierra.
        let editWait = hasEditOut && !backend.hasConfirmedQueue ? timeToSettle : .zero
        // El servicio atiende las colas de una en una: la que se le mande ahora no quita la que esté cargando, se pone detrás,
        // y la siguiente detrás de las dos (visto: 29 de 29). Esperando aquí no se tarda más, y de varias pulsaciones solo sale
        // la última. Un reintento no espera: sale porque esa no acaba de cargar.
        let waitsForLoad = retries.service && retries.preparation
        let wait = max(editWait, waitsForLoad ? timeToLoad : .zero)
        if wait > .zero, isPlayQueued {
            isPlayQueued = false
            backend.pause()
        }
        let isReady: @MainActor () -> Bool = { [weak self] in
            guard let self else { return true }
            return (!waitsForLoad || timeToLoad == .zero) && (editWait == .zero || backend.hasConfirmedQueue)
        }
        begin(name, at: index, base: seconds, after: wait, unless: isReady, retries: retries, isFresh: true, isLoading: playing && !isStation, playing: playing) { [weak self] backend in
            // La de antes tenía ya la orden de sonar, y se oiría un momento mientras carga esta.
            if self?.isPlayQueued == true {
                self?.isPlayQueued = false
                backend.pause()
            }
            self?.sendCrossfade()
            try backend.setQueue(tracks, startingAt: index)
            self?.loadTask = nil
            self?.complainedAt = nil
            self?.lastEdit = self?.clock.now
            self?.lastSent = last
            self?.missing = nil
            self?.hasEditOut = false
            self?.isWindowSent = true
            let id = self?.order?.id
            self?.loadingOrder = id
            // El volumen se conserva entre canciones y colas, pero no si el servicio se reinicia.
            if let self {
                backend.setVolume(volume)
                backend.repeatsCurrent = queue.repeatMode == .one && !isStation
            }
            // Una emisora no tiene dónde moverse, así que no hace falta cargarla aparte.
            if self?.isStation == true, playing, !backend.canPlayWhileLoading {
                try await backend.play()
                self?.finishLoading(id)
            } else {
                try await self?.load(backend, playing: playing)
            }
        }
    }

    /// Suena la cola que ya tiene el sistema, y que aún está cargando.
    private func finishLoadingAndPlay(_ name: String, at index: Int, from seconds: TimeInterval = 0) {
        // La preparada con el ratón encima no la ha puesto ninguna orden.
        loadingOrder = loadingOrder ?? orderCount + 1
        begin(name, at: index, base: seconds, isFresh: true, isLoading: true) { [weak self] in try await self?.load($0, playing: true) }
    }

    /// Carga la cola, la lleva al sitio pedido y la pone a sonar. Desde el principio, la orden de sonar se da ya: el servicio
    /// la cumple en cuanto carga, sin esperar a que Presto se entere. Con un sitio, después de moverla, que si no se oiría
    /// el principio.
    private func load(_ backend: any PlayerBackend, playing: Bool) async throws {
        // Ha podido acabar entre que se ha pedido y que se manda.
        if let id = loadingOrder {
            try await waitForLoad(backend, playing: playing && order?.base == 0)
            finishLoading(id)
        }
        // Cargar acaba aunque entretanto se haya pedido otra cosa.
        try Task.checkCancellation()
        order?.isLoading = false
        if isPlayQueued {
            isPlayQueued = false
            // Si el servicio se ha reiniciado por el camino, MediaPlayer vuelve a mandar la cola, pero no esto.
            return backend.playLoaded()
        }
        // El sitio, el último que se haya pedido. Y sin `waitForService()`: ha contestado.
        if let order, order.base > 0 {
            if let now = systemIndex, now != order.index {
                // Han pasado a otra desde fuera mientras cargaba, y se movería esa. Una sola vez: a la segunda, manda el sistema.
                if order.retries.service {
                    return startFresh(order.name + " (rehecha)", playing: playing, retries: Retries(service: false, preparation: order.retries.preparation), from: order.base)
                }
                // La que suena empieza por el principio.
                self.order?.base = 0
                orderPosition = 0
            } else {
                backend.seek(to: order.base)
            }
        }
        if playing { try await backend.play() }
    }

    /// Espera a que cargue la cola que tiene el sistema: la pide, o se une a quien ya la haya pedido.
    /// - Parameter playing: con la orden de sonar dada desde ya, si el sistema lo admite.
    private func waitForLoad(_ backend: any PlayerBackend, playing: Bool) async throws {
        if playing, backend.canPlayWhileLoading { isPlayQueued = true }
        if let loadTask {
            if isPlayQueued { backend.playLoaded() }
            return try await loadTask.answer.value()
        }
        loadCount += 1
        let id = loadCount, answer = LoadAnswer()
        // En el acto: la cola tiene que salir con el clic.
        Task.immediate { [weak self] in
            let result: Result<Void, any Error>
            do {
                // Mirado ahora: han podido pausar entre que se ha pedido y que se manda.
                if self?.isPlayQueued == true { try await backend.prepareAndPlay() } else { try await backend.prepare() }
                result = .success(())
            } catch {
                result = .failure(error)
            }
            self?.endLoad(id)
            answer.give(result)
        }
        guard endedLoad != id else { return try await answer.value() }
        loadTask = (id, answer)
        let limit = Task { [weak self, clock] in
            try await clock.sleep(for: Self.loadLimit)
            self?.giveUpLoad(id, answer)
        }
        defer { limit.cancel() }
        try await answer.value()
    }

    private func endLoad(_ id: Int) {
        endedLoad = id
        if loadTask?.id == id { loadTask = nil }
    }

    /// The system has not answered, and is not going to.
    private func giveUpLoad(_ id: Int, _ answer: LoadAnswer) {
        // It may be heard all the same, if only the news that it has loaded was lost: then it is left alone.
        let isHeard = isPlayQueued && backend.isPlaying
        PlayerLog.recovery("load · no answer in \(Int(Self.loadLimit.seconds)) s, \(isHeard ? "but it plays" : "given up for lost")", cause: nil)
        endLoad(id)
        answer.give(isHeard ? .success(()) : .failure(PlayerError.serviceInterrupted))
    }

    /// Ha cargado la cola que puso esa orden. Si entretanto se ha puesto otra, no dice nada de ella.
    private func finishLoading(_ id: Int?) {
        if loadingOrder == id { loadingOrder = nil }
    }

    /// Antes de cada cola nueva. Encendido se repite en todas, porque el servicio puede haberse
    /// reiniciado; apagado y sin haberlo encendido antes, no se llama a la función interna.
    private func sendCrossfade() {
        guard backend.isCrossfadeAvailable, crossfade != nil || systemCrossfade != nil else { return }
        backend.setCrossfade(crossfade)
        systemCrossfade = crossfade
    }

    private func cancelOrder() {
        orderTask?.cancel()
        orderTask = nil
        order = nil
    }

    /// La orden sale antes de que `begin` vuelva, en la misma vuelta que el clic, si no tiene que esperar a nada: cada vuelta
    /// del hilo principal puede traer un pintado de 65 a 190 ms (medido: «siguiente» tardaba hasta 543 en salir).
    /// - Parameters:
    ///   - waitsForService: `action` empieza por algo que para el hilo principal hasta que conteste el servicio. Se pregunta
    ///     al ir a mandarla.
    ///   - isLoading: pone una cola, y hasta que cargue no hay dónde mover la posición.
    private func begin(
        _ name: String, metric: String = "player.timeToSound", at index: Int, base: Double = 0, after wait: Duration = .zero, unless isReady: @escaping @MainActor () -> Bool = { false },
        isJump: Bool = false, isSeek: Bool = false, waitsForService: @escaping @MainActor () -> Bool = { false },
        retries: Retries = Retries(), isFresh: Bool = false, isLoading: Bool = false, playing: Bool = true, _ action: @escaping @MainActor (any PlayerBackend) async throws -> Void
    ) {
        // Una cola nueva empieza por el principio.
        let now = isSeek ? max(backend.time, 0) : 0
        let origins = (isSeek && order?.isSeek == true ? order!.origins.suffix(4) : []) + [Reading(position: now, at: clock.now, isRunning: true)]
        cancelOrder()
        reconcileTask?.cancel()
        orderCount += 1
        let start = clock.now
        var order = Order(id: orderCount, name: name, index: index, base: base, isJump: isJump, isFresh: isFresh, retries: retries, isSeek: isSeek, origins: origins, at: start)
        order.isLoading = isLoading
        self.order = order
        orderPosition = base
        reading = nil
        heldPosition = nil
        askedPlace = nil
        // Con otra cola, lo que quede de un salto en la de antes no cuenta.
        if isFresh, !isSeek { landing = nil }
        lastError = nil
        wantsToPlay = playing
        if playing { pauseWatch = nil }
        isEnding = false
        status = playing ? .loading : .paused
        let title = currentTrack?.title ?? "", id = order.id, inputDelay = inputDelay?() ?? 0
        startingOrder = id
        let task = Task.immediate { [weak self, backend, clock, order] in
            var doubt: StartDoubt?
            while !Task.isCancelled, clock.now - start < wait, !isReady() {
                try? await clock.sleep(for: min(.milliseconds(5), wait - (clock.now - start)))
            }
            // Pulsando «siguiente» muchas veces seguidas, solo llega al sistema la última.
            guard self?.order?.id == order.id else { return }
            do {
                if waitsForService() { try await backend.waitForService() }
                guard self?.order?.id == order.id else { return }
                self?.order?.isSent = true
                self?.order?.wait = (clock.now - start).seconds
                if self?.startingOrder == id { self?.sentOrder = id } else { self?.recordSending(of: order, inputDelay: inputDelay) }
                let watch = playing && !isSeek && base == 0 ? self?.watchClock(of: self?.order ?? order) : nil
                self?.ordersOut += 1
                defer {
                    watch?.cancel()
                    self?.ordersOut -= 1
                }
                try await action(backend)
            } catch {
                guard let self else { return }
                // Que falle no quita que la canción siga cargando.
                guard self.order?.id == order.id else { return self.silenceLeftover(isSounding: playing) }
                // La ha interrumpido otra cola que no es de una orden posterior: se suelta, que si no
                // se quedaría «cargando» para siempre, y se recoge lo que haya hecho el sistema.
                if PlayerError.isInterruption(error) {
                    Metrics.event("player.interrupted", order.name)
                    self.cancelOrder()
                    self.status = .paused
                    return self.scheduleSync()
                }
                if error as? PlayerError == .serviceInterrupted {
                    // The place may have changed while it loaded.
                    if playing { return self.rebuild(self.order ?? order) }
                    // No hay nada que se tenga que oír: se recuerda el sitio y, al reanudar, va con cola nueva.
                    self.heldPosition = order.base
                    self.readingCount += 1
                    return self.cancelOrder()
                }
                let failure = PlayerError(error, title: title)
                self.noteComplaint(error)
                // A la segunda, solo si parece que suena.
                if failure.isTransient, order.retries.preparation || playing && backend.isPlaying {
                    // Puede estar sonando, o empezar mientras se espera para pedirla otra vez: se vigila como las demás.
                    doubt = StartDoubt(failure, cause: error, since: (clock.now - start).seconds)
                    // Hasta que suene no se cuenta con esa cola: lo que se pida entretanto lleva una nueva.
                    self.isWindowSent = false
                    if !playing { return await self.prepareAgainInPause(order, after: doubt!) }
                } else {
                    let problem = await AccountInquiry(backend, clock: clock).answer()
                    guard self.order?.id == order.id else { return }
                    return self.fail(problem ?? failure, cause: error, step: "al pedirla")
                }
            }
            // El sitio ha podido cambiar mientras cargaba.
            guard let self, let order = self.order, order.id == id else {
                self?.silenceLeftover(isSounding: playing)
                return
            }
            let base = order.base
            // Con fundido, la siguiente entra esos segundos antes.
            if playing, doubt == nil, base > 0, let duration = self.duration, duration - base < Self.unconfirmableTail + (self.systemCrossfade ?? 0) {
                // Se da por buena: lo que venga ahora (la siguiente, o el final de la lista) lo
                // recoge `sync()` como cualquier otro final de pista.
                self.isEnding = duration - base < Self.unconfirmableTail
                self.status = .playing
                self.queue.markCurrentHeard()
                self.finishOrder(order)
            } else if playing {
                await self.confirm(order, metric: metric, since: start, title: title, doubt: doubt)
            } else {
                self.reading = Reading(position: base, at: clock.now, isRunning: false)
                self.askedPlace = AskedPlace(position: base, at: clock.now)
                self.finishOrder(order)
            }
        }
        startingOrder = nil
        // Lo que haya hecho ya ha podido acabar con ella, o dar paso a otra.
        if self.order?.id == id { orderTask = task } else { task.cancel() }
        if sentOrder == id { recordSending(of: order, inputDelay: inputDelay) }
    }

    /// Cuánto ha tardado en salir hacia el sistema, desde que se pulsó.
    private func recordSending(of order: Order, inputDelay: Double) {
        Metrics.record(name: "player.clickToOrder", detail: order.name, milliseconds: (inputDelay + (clock.now - order.at).seconds) * 1000)
    }

    /// Ha vuelto una orden que ya no es la que está en marcha, y el sistema puede haber empezado a sonar por ella.
    /// - Parameter isSounding: era de las que tienen que sonar.
    private func silenceLeftover(isSounding: Bool) {
        // La han pausado mientras arrancaba. También si detrás espera otra orden en pausa (mover la barra, «siguiente»), que
        // no lo callaría. Si esta no iba a sonar, a esa otra no se la toca: callar borra la noticia del servicio que está
        // esperando.
        if status == .paused, isSounding || order == nil { silence() }
        // O se ha cerrado la sesión: no puede quedar sonando algo que ya no se ve.
        if order == nil, status == .stopped { backend.stop() }
    }

    /// Pasando varias canciones seguidas, la última orden puede tardar en volver una carga entera con la pedida ya sonando
    /// por las anteriores. Solo deja de decir que carga: que suena de verdad lo confirma `confirm` cuando vuelva.
    private func watchClock(of order: Order) -> Task<Void, Never> {
        Task { [weak self, clock, backend] in
            var song = OwnClock()
            while (try? await clock.sleep(for: .milliseconds(30))) != nil {
                guard let self, self.order?.id == order.id, status == .loading else { return }
                // Hasta que cargue, lo que diga es de la canción de antes.
                guard self.order?.isLoading != true, backend.isPlaying, systemIndex == order.index else {
                    song.stop()
                    continue
                }
                // `time` no espera a que la posición llegue, y no le quita el sitio a quien sí lo hace.
                let position = backend.time
                song.feed(elapsed: (clock.now - order.at).seconds, position: position, base: order.base)
                guard song.runTime > OwnClock.provingTime else { continue }
                orderPosition = position
                status = .playing
                return
            }
        }
    }

    /// Vigila el reloj hasta estar seguro de que la pista pedida suena.
    /// - Parameter doubt: el sistema se ha quejado de ella. Si no suena enseguida, se pide otra vez.
    private func confirm(_ order: Order, metric: String, since start: ContinuousClock.Instant, title: String, doubt: StartDoubt?) async {
        var doubt = doubt
        // Se pregunta a la vez que se vigila: puede tardar, y mientras tanto puede empezar a sonar, o pararla alguien.
        var inquiry = doubt.map { _ in AccountInquiry(backend, clock: clock) }
        // Al reanudar no se ha pedido ningún sitio: suena por donde vaya el sistema, sea el que se creía o no.
        let isResume = !order.isFresh && !order.isJump && !order.isSeek
        var detector = StartDetector(base: order.base, isAnywhere: isResume)
        // Ha llegado a sonar en esta orden, y desde cuándo ha dejado de hacerlo.
        var soundsSince: Double?, hasSounded = false, leftSince: Double?, lostSince: Double?
        // Since when it plays something without a known name that may still turn out to be the song.
        var unknownSince: Double?
        // Desde cuándo se espera a que suene: lo que haya tardado el sistema en aceptar la orden, cargando con una red
        // lenta, no cuenta, y mientras el reloj avance tampoco.
        let accepted = (clock.now - start).seconds
        var waitingSince = accepted
        // Una cola nueva que tenía que empezar a mitad y ha empezado desde el principio, o un salto que el sistema ha perdido.
        var elsewhere = order.isSeek || order.isFresh && order.base > 1 ? StartDetector(base: order.base, isAnywhere: true) : nil
        var hasMovedAgain = false
        while self.order?.id == order.id, !Task.isCancelled {
            let sample = await backend.sampleTime()
            guard self.order?.id == order.id else { return }
            let elapsed = (sample.at - start).seconds
            if backend.hasLostQueue {
                lostSince = lostSince ?? elapsed
                if !order.isFresh || elapsed - lostSince! > Self.lostTime { return rebuild(order) }
            } else {
                lostSince = nil
            }
            doubt?.feed(elapsed: elapsed, position: sample.position, base: order.base, isPlaying: backend.isPlaying)
            if doubt?.hasSounded == true {
                hasSounded = true
                trustWindow(after: order)
            }
            // Lo que se ve y se oye es de esta orden, y no de la canción de antes.
            let isOurs = doubt?.hasSounded ?? true
            if isStation {
                // Una emisora no tiene posición fiable: basta con que el sistema diga que suena.
                let isOld = doubt.map { !$0.wasSilent && elapsed - $0.since < Self.retryDelay.seconds } ?? false
                if !isOld || station.hasTuned, backend.isPlaying, backend.currentIndex != nil || backend.currentTitle != nil { return finish(order, metric, elapsed, after: doubt) }
            } else if isLanding {
                // Reanudada antes de que acabe el salto: lo que suena es todavía la de antes.
                waitingSince = elapsed
            } else if hasSounded, hasLeft(order) {
                // Pausa o «siguiente» desde fuera (tecla multimedia, auriculares): manda quien lo ha
                // pedido. Se espera un poco por si es el sistema, que aún está cargando.
                leftSince = leftSince ?? elapsed
                if elapsed - leftSince! > Self.leavingTime { return release(order, at: sample.position) }
            } else if let index = backend.currentIndex, index == order.index || !order.isJump {
                leftSince = nil
                if isOurs, backend.isPlaying, index == order.index, backend.entryCount == window.slots.count {
                    soundsSince = soundsSince ?? elapsed
                    hasSounded = hasSounded || detector.hasAdvanced || elapsed - soundsSince! > 0.25
                } else {
                    soundsSince = nil
                }
                // En una cola nueva el sistema tarda en enseñar las entradas de alrededor, y
                // mientras tanto la actual aparece en la posición 0.
                if let sound = detector.feed(elapsed: elapsed, position: sample.position, isPlaying: backend.isPlaying) {
                    if isAsked(at: index, of: order) {
                        reading = Reading(position: sample.position, at: sample.at, isRunning: true)
                        return finish(order, metric, sound, after: doubt)
                    }
                    // Si no reconoce la pedida, el sistema puede haber arrancado con la de al lado. Recién puesta la cola
                    // puede no enseñarla entera todavía: entonces se sigue mirando.
                    if isResume, isNeighbor(at: index) {
                        // No es que no se pueda reproducir: el sistema no estaba en la que se ve.
                        PlayerLog.recovery("otra · al reanudar sonaba otra de la cola, se rehace", cause: nil)
                        return startFresh(order.name + " (rehecha)", retries: Retries(service: false, preparation: order.retries.preparation), from: order.base)
                    }
                    // Están todas, así que Apple no ha quitado ninguna: han pasado a otra desde fuera mientras cargaba.
                    if systemIndex == index, index != order.index { return release(order, at: sample.position, wasHeard: false) }
                    let isNeighbor = isNeighbor(at: index)
                    if !isNeighbor, isMostlyHidden { unknownSince = unknownSince ?? elapsed } else { unknownSince = nil }
                    let isLate = unknownSince.map { elapsed - $0 > Self.slowTime.seconds }
                        ?? lastEdit.map { clock.now - max($0, start + .seconds(accepted)) > Self.rejectionTime } ?? true
                    if isNeighbor || isLate {
                        return fail(.notPlayable(title: title), step: "suena otra")
                    }
                }
                let isAway = sample.position - order.base <= -0.25 || sample.position - order.base >= elapsed + 0.5
                if let sound = elsewhere?.feed(elapsed: elapsed, position: sample.position, isPlaying: backend.isPlaying), isAway, index == order.index, isOurs {
                    // Si no va por donde iba, no se ha perdido: la han movido desde fuera después.
                    let isLost = order.origins.contains { sample.position - $0.position > -0.5 && sample.position - $0.position(at: sample.at) < 0.5 }
                    if hasMovedAgain || !isLost {
                        // Dos veces perdido: la música suena, y vale más por donde va que callarla con un error.
                        if isLost { PlayerLog.recovery("lost · el sistema no ha movido la canción, se sigue por donde va", cause: nil) }
                        reading = Reading(position: sample.position, at: sample.at, isRunning: true)
                        return finish(order, metric, sound, after: doubt)
                    }
                    hasMovedAgain = true
                    elsewhere = StartDetector(base: order.base, isAnywhere: true)
                    // Sin `waitForService()`: la posición se acaba de leer, así que contesta.
                    backend.seek(to: order.base)
                    continue
                }
                if let advancedAt = detector.advancedAt { waitingSince = max(waitingSince, advancedAt) }
                if isOurs, detector.hasAdvanced { orderPosition = sample.position }
                if isOurs, detector.hasAdvanced, status == .loading { status = .playing }
            }
            if doubt == nil, order.isJump, !hasSounded, !detector.hasAdvanced, elapsed - order.wait > Self.jumpTimeout,
               backend.currentIndex != order.index || !backend.isPlaying {
                Metrics.event("player.jumpFailed", order.name)
                return startFresh(order.name + " (rehecha)", retries: Retries(service: false, preparation: order.retries.preparation), from: order.base)
            }
            if let now = doubt, !now.hasSounded {
                let isHopeless = inquiry?.problem != nil && !backend.isPlaying
                if isStation, station.hasTuned, now.isSettled(at: elapsed, after: Self.retryDelay.seconds) {
                    // No es una queja: la emisora ya está cargada, con otra sería otra canción. Solo falta que suene.
                    (doubt, inquiry) = (nil, nil)
                    PlayerLog.recovery(describe(now.failure, cause: now.cause, step: "la emisora ya tiene canción"), cause: now.cause)
                    trustWindow(after: order)
                    try? await backend.play()
                    continue
                }
                if isHopeless || inquiry?.isDone == true && now.isSettled(at: elapsed, after: retryDelay.seconds) {
                    return prepareAgain(order, playing: true, after: now, problem: inquiry?.problem)
                }
            }
            if elapsed - waitingSince > Self.orderTimeout || elapsed - accepted > Self.startLimit {
                // No se repite sola: así se ve también, sin ningún código, la cuenta sonando en otro dispositivo. Mientras
                // se pregunta se sigue vigilando: si empieza a sonar, no ha fallado.
                if inquiry == nil || doubt != nil { (inquiry, doubt) = (AccountInquiry(backend, clock: clock), nil) }
                if let inquiry, inquiry.isDone { return fail(inquiry.problem ?? .timedOut(title: title), step: "esperando a que suene") }
            } else if doubt == nil {
                inquiry = nil
            }
            try? await clock.sleep(for: .milliseconds(15))
        }
    }

    /// Cuánto se espera, tras una queja, para pedirla otra vez.
    private var retryDelay: Duration {
        if isStation, currentTrack?.isLive == false { return Self.stationRetryDelay }
        return isPlayQueued ? Self.queuedRetryDelay : Self.retryDelay
    }

    /// Lo que suena es lo pedido: se le parece, o el sistema tiene toda la ventana y va por su sitio. Esto último porque
    /// Apple cambia unas versiones por otras, y entonces ni el número ni el título son los que se le dieron. Si falta
    /// alguna no vale: puede ser la pedida, y sonar en su lugar la siguiente con otro nombre. Unless the one after it is the one that goes
    /// after the song: then it can only be the song.
    private func isAsked(at index: Int, of order: Order) -> Bool {
        let entries = backend.entryNames
        guard entries.indices.contains(index), let currentTrack else { return false }
        if currentTrack.matches(id: entries[index].id, title: entries[index].title) || index == order.index && entries.count == window.slots.count { return true }
        guard !isNeighbor(at: index), entries.indices.contains(index + 1), window.slots.indices.contains(order.index + 1) else { return false }
        return window.slots[order.index + 1].track.matches(id: entries[index + 1].id, title: entries[index + 1].title)
    }

    /// It shows only what plays, or several songs less than it was given: a slow system, and not one song that Apple has rejected.
    private var isMostlyHidden: Bool { backend.entryCount < window.slots.count && (backend.entryCount == 1 || backend.entryCount < window.slots.count - 1) }

    /// Lo que suena es otra de la ventana.
    private func isNeighbor(at index: Int) -> Bool {
        let entries = backend.entryNames
        return entries.indices.contains(index) && window.slots.contains { $0.track.matches(id: entries[index].id, title: entries[index].title) }
    }

    /// El servicio de audio se ha cerrado o no contesta: lo mismo con una cola nueva, una vez.
    private func rebuild(_ order: Order) {
        Metrics.event("player.serviceLost", order.name)
        isWindowSent = false
        guard order.retries.service else { return fail(.serviceInterrupted, step: "el servicio no contesta") }
        startFresh(order.name + " (rehecha)", retries: Retries(service: false, preparation: order.retries.preparation), from: order.base)
    }

    /// El sistema no ha reconocido la canción que acababa de poner, pero la está cargando: se le pide otra vez, una sola.
    private func prepareAgain(_ order: Order, playing: Bool, after doubt: StartDoubt, problem: PlayerError?) {
        guard problem == nil, order.retries.preparation else { return fail(problem ?? doubt.failure, cause: doubt.cause, step: "al pedirla") }
        PlayerLog.recovery(describe(doubt.failure, cause: doubt.cause, step: "se pide otra vez"), cause: doubt.cause)
        startFresh(order.name + " (repetida)", playing: playing, retries: Retries(service: order.retries.service, preparation: false), from: order.base)
    }

    /// Lo mismo con una que se carga sin que suene. Si entretanto la ponen a sonar desde fuera, se recoge.
    private func prepareAgainInPause(_ order: Order, after doubt: StartDoubt) async {
        let inquiry = AccountInquiry(backend, clock: clock), failedAt = clock.now
        var wasSilent = false
        while clock.now - failedAt < Self.retryDelay || !inquiry.isDone {
            if !backend.isPlaying {
                wasSilent = true
            } else if wasSilent {
                isWindowSent = true
                finishLoading(order.id)
                if order.base > 0 { heldPosition = order.base }
                return finishOrder(order)
            }
            try? await clock.sleep(for: .milliseconds(15))
            guard self.order?.id == order.id else { return }
        }
        prepareAgain(order, playing: false, after: doubt, problem: inquiry.problem)
    }

    /// Lo pedido ya no suena, o el sistema está en otra pista de la misma ventana.
    private func hasLeft(_ order: Order) -> Bool {
        !backend.isPlaying || backend.entryCount == window.slots.count && backend.currentIndex != order.index
    }

    /// La orden se cumplió, pero antes de darla por buena alguien ha pausado o cambiado de pista
    /// desde fuera. No es un error: se recoge como cualquier otro cambio.
    /// - Parameter wasHeard: la pedida ha llegado a sonar.
    private func release(_ order: Order, at position: TimeInterval, wasHeard: Bool = true) {
        trustWindow(after: order)
        Metrics.event("player.released", order.name)
        // De vuelta al segundo 0 y en pausa: la última pista, muy corta, ha acabado.
        let hasEnded = !backend.isPlaying && orderPosition - position > 0.3 && queue.next(1).isEmpty
        if wasHeard { queue.markCurrentHeard() }
        cancelOrder()
        status = .playing
        if hasEnded { return finishQueue() }
        if !backend.isPlaying, backend.currentIndex == window.index {
            status = .paused
            wantsToPlay = false
        }
        scheduleReconcile()
        scheduleSync()
    }

    /// Ha sonado lo pedido: la cola del sistema es la nuestra, aunque se hubiera quejado de ella y aunque esa duda se dejara
    /// al vencer el plazo. Sin esto, lo que hiciera después el sistema no se recogería.
    private func trustWindow(after order: Order) {
        (isWindowSent, isPlayQueued) = (true, false)
        finishLoading(order.id)
        complainedAt = nil
    }

    private func finish(_ order: Order, _ metric: String, _ seconds: Double, after doubt: StartDoubt? = nil) {
        trustWindow(after: order)
        if let doubt {
            PlayerLog.recovery(describe(doubt.failure, cause: doubt.cause, step: "suena igual"), cause: doubt.cause)
        }
        Metrics.record(name: metric, detail: order.name, milliseconds: seconds * 1000)
        status = .playing
        // El reloj podía ir adelantado cuando se empezó a enseñar que suena.
        readingCount += 1
        queue.markCurrentHeard()
        // Si el servicio se ha reiniciado por el camino, vuelve a estar a 1.
        if !order.isJump { backend.setVolume(volume) }
        finishOrder(order)
    }

    private func finishOrder(_ order: Order) {
        guard self.order?.id == order.id else { return }
        self.order = nil
        orderTask = nil
        scheduleReconcile()
        scheduleSync()
    }

    /// - Parameters:
    ///   - cause: el error del sistema, si ha dado alguno.
    ///   - step: en qué paso, para el registro.
    private func fail(_ error: PlayerError, cause: (any Error)? = nil, step: String) {
        PlayerLog.failure(describe(error, cause: cause, step: step), cause: cause)
        heldPosition = order?.base ?? position
        cancelOrder()
        silence()
        lastError = error
        failureCount += 1
        status = queue.current == nil ? .stopped : .paused
    }

    /// La línea del registro: error, paso, orden, segundos desde que se pidió, tipo de pista y cómo está el sistema. Sin
    /// títulos ni identificadores.
    private func describe(_ error: PlayerError, cause: (any Error)?, step: String) -> String {
        var parts = [PlayerLog.describe(error, cause: cause), step]
        if let order { parts.append("\(order.name), \(String(format: "%.2f", (clock.now - order.at).seconds)) s") }
        if let track = currentTrack { parts.append(track.kind.rawValue + (track.kind.isLibrary && track.playParams?.catalogID == nil ? " sin catálogo" : "")) }
        parts.append("\(backend.isPlaying ? "suena" : "no suena") la \(backend.currentIndex.map { "\($0 + 1)" } ?? "—") de \(backend.entryCount), esperada la \(window.index + 1) de \(window.slots.count)")
        return parts.joined(separator: " · ")
    }

    /// - Parameter isMidOrder: acaba de cambiar de canción, y aunque la orden haya vuelto, el sistema puede decir que suena
    ///   por la de antes, ya en la nueva (visto: 200 ms).
    private func silence(isMidOrder: Bool = false) {
        silencedAt = clock.now
        isPlayQueued = false
        // También al volver la orden: el sistema puede decir aún un momento que suena.
        if ordersOut > 0 || pauseWatch != nil || isMidOrder && backend.isPlaying {
            pauseWatch = PauseWatch(since: clock.now, isPlaying: backend.isPlaying)
            scheduleRecheck(after: Self.silenceTime)
        }
        backend.pause()
    }

    // MARK: Reflejar la cola en el sistema

    /// Junta las ediciones seguidas en un solo cambio.
    private func scheduleReconcile(after delay: Duration = .milliseconds(30)) {
        reconcileTask?.cancel()
        reconcileTask = Task { [weak self, clock] in
            try? await clock.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.reconcile()
        }
    }

    private func reconcile(attempt: Int = 0) {
        // Con una orden en marcha se deja para cuando suene.
        guard order == nil, queue.current != nil, !isStation, !window.isEmpty, !isPreparedAlone else { return }
        // Lo siguiente que suene irá con cola nueva: esta ya no hay que retocarla.
        guard isWindowSent, lastError == nil, heldPosition == nil else { return }
        let edits = window.edits(for: queue, prepared: prepared, lookahead: refill)
        let matches = backend.entryCount == window.slots.count
        if matches { missing = nil } else if let rejected = rejectedSongs() { return drop(rejected) }
        guard !edits.isEmpty || !matches else { return }
        if matches, prepared == nil, let lastMove, clock.now - lastMove < quietTime,
           window.hasRightNext(for: queue, ignoringPrepared: !isPreparationRisky(at: backend.time)) {
            return scheduleReconcile(after: quietTime - (clock.now - lastMove))
        }
        // Mientras el servicio asimila un cambio, la cola que enseña el sistema va y viene.
        guard canJump, canEdit else {
            // Si no se aclara en 5 s, se deja: la siguiente orden empezará con una cola nueva.
            guard attempt < 50 else { return logStuckQueue("no se aclara", edits: edits.count) }
            reconcileTask?.cancel()
            reconcileTask = Task { [weak self, clock] in
                try? await clock.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                // Mientras quede algo por contestar no se está aclarando nada. Nor does it count while songs are missing: that wait has
                // its own end.
                self?.reconcile(attempt: self?.ordersOut == 0 && self?.missing == nil ? attempt + 1 : attempt)
            }
            return
        }
        apply(edits)
    }

    @discardableResult
    private func apply(_ edits: [QueueWindow.Edit]) -> Bool {
        do {
            try backend.apply(edits)
            lastSent = edits.first { $0.range.lowerBound > window.index }?.slots.last
            missing = nil
            for edit in edits { window.apply(edit) }
            lastEdit = clock.now
            hasEditOut = true
            // Una segunda pasada, por si el servicio rechaza alguna pista.
            scheduleReconcile(after: Self.rejectionTime + .milliseconds(100))
            return true
        } catch {
            PlayerLog.failure(describe(PlayerError(error, title: ""), cause: error, step: "al cambiar la cola"), cause: error)
            return false
        }
    }

    /// La cola del sistema no es la nuestra, o no se deja cambiar, y se deja como está. Qué lo impide.
    private func logStuckQueue(_ what: String, edits: Int) {
        var why: [String] = []
        if !backend.hasConfirmedQueue { why.append("sin confirmar") }
        if loadTask != nil { why.append("cargando") }
        if !jumpsOut.isEmpty { why.append("\(jumpsOut.count) saltos sin contestar") }
        if isLanding { why.append("a medio salto") }
        if ordersOut > 0 { why.append("\(ordersOut) órdenes fuera") }
        why.append("\(edits) cambios por hacer")
        if let lastEdit { why.append("el último, hace \(String(format: "%.1f", (clock.now - lastEdit).seconds)) s") }
        let place = "suena la \(backend.currentIndex.map { "\($0 + 1)" } ?? "—") de \(backend.entryCount), esperada la \(window.index + 1) de \(window.slots.count)"
        PlayerLog.failure("cola · \(what) · \(why.joined(separator: ", ")) · \(place)", cause: nil)
    }

    /// The songs that the system has taken out of its queue because Apple does not recognize them. `nil` if there are none, or if it
    /// may still be about to show them.
    private func rejectedSongs() -> [QueueWindow.Slot]? {
        var shown = window
        // Unconfirmed, what it shows is not what the service has; and while it loads, it may not show the ones around yet.
        guard loadTask == nil, backend.hasConfirmedQueue, let slots = shown.dropMissing(comparedTo: backend.entryNames), !slots.isEmpty else {
            missing = nil
            return nil
        }
        if missing?.slots != slots { missing = (slots, clock.now) }
        let hasAnswered = lastSent.map { !slots.contains($0) } ?? false
        return clock.now - missing!.since >= (hasAnswered ? Self.rejectionTime : Self.slowTime) ? slots : nil
    }

    /// Fuera también de la nuestra.
    private func drop(_ rejected: [QueueWindow.Slot]) {
        _ = window.dropMissing(comparedTo: backend.entryNames)
        missing = nil
        for slot in rejected {
            PlayerLog.recovery("rejected · el sistema la ha quitado de la cola · \(slot.track.kind.rawValue)", cause: nil)
            if let id = slot.item { queue.remove(id) }
        }
        scheduleReconcile()
        scheduleSync()
    }

    // MARK: Escuchar al sistema

    /// Los avisos llegan a ráfagas y antes de que el cambio esté hecho.
    private func scheduleSync() {
        guard syncTask == nil else { return }
        syncTask = Task { [weak self, clock, backend] in
            try? await clock.sleep(for: .milliseconds(20))
            // Antes de leer la posición: un aviso que llegue mientras tanto necesita su propia espera.
            self?.syncTask = nil
            let index = backend.currentIndex
            let sample = await backend.sampleTime()
            // Si entretanto ha cambiado de pista, no se sabe de cuál de las dos es.
            let isSame = index != nil && index == backend.currentIndex
            self?.sync(reading: isSame ? Reading(position: sample.position, at: sample.at, isRunning: backend.isPlaying) : nil)
        }
    }

    /// Vuelve a mirar dentro de un rato, aunque el sistema no avise.
    private func scheduleRecheck(after delay: Duration) {
        recheckTask?.cancel()
        recheckTask = Task { [weak self, clock] in
            try? await clock.sleep(for: delay)
            if !Task.isCancelled { self?.scheduleSync() }
        }
    }

    /// Recoge lo que ha pasado sin que lo pidamos: fin de pista, teclas multimedia, Centro de Control.
    private func sync(reading: Reading?) {
        guard order == nil else { return }
        let isPlaying = backend.isPlaying
        switch pauseWatch?.feed(isPlaying: isPlaying, isPending: ordersOut > 0, now: clock.now) {
        case .wait(let time):
            if let time { scheduleRecheck(after: time) }
            return
        case .believe where isPlaying || pauseWatch?.isOver(isPending: ordersOut > 0, now: clock.now) == true: pauseWatch = nil
        case .believe, nil: break
        }
        if isPreparedAlone || queue.current == nil || !isWindowSent || lastError != nil || heldPosition != nil {
            if isPlaying { adoptExternalPlay(reading) }
            return
        }
        if backend.hasLostQueue {
            // No se reanuda solo: el sistema tarda unos segundos en soltar la conexión rota y
            // al hacerlo pausa lo que haya.
            let line = describe(.serviceInterrupted, cause: nil, step: "sin ninguna orden")
            isWindowSent = false
            heldPosition = min(askedPlace?.position ?? self.reading?.position(at: clock.now) ?? 0, duration ?? .infinity)
            // En pausa no se ha cortado nada: macOS cierra el servicio cuando no se usa, y al reanudar va con cola nueva. El
            // sistema puede decir primero que se ha parado, y luego que se ha cerrado.
            let hasJustStopped = stoppedAt.map { clock.now - $0 < Self.silenceTime } ?? false
            guard status == .playing || hasJustStopped else {
                // Ha cambiado `needsNewQueue`, y nada más lo diría.
                readingCount += 1
                return PlayerLog.recovery(line, cause: nil)
            }
            PlayerLog.failure(line, cause: nil)
            lastError = .serviceInterrupted
            failureCount += 1
            status = .paused
            return
        }
        if isPlaying { stoppedAt = nil } else if status == .playing { stoppedAt = clock.now }
        if isStation {
            stationNowPlaying = backend.currentTitle.map { [$0.title, $0.subtitle].compactMap(\.self).joined(separator: " — ") }
            return syncStation(isPlaying: isPlaying, reading: reading)
        }
        // With songs missing, nothing it does can be followed until it is known whether they are coming.
        guard backend.entryCount == window.slots.count else { return reconcile() }
        guard let index = backend.currentIndex else { return }
        if isLanding {
            // Al volver el salto se mira otra vez.
            if let returnedAt = landing?.returnedAt { scheduleRecheck(after: Self.landingTime - (clock.now - returnedAt)) }
            return
        }
        if index == window.index, landing?.returnedAt != nil { landing = nil }
        // Al acabarse la lista, el sistema vuelve a la primera entrada, al segundo 0 y en pausa.
        let wasLast = window.index == window.slots.count - 1 && queue.next(1).isEmpty
        if wasLast, !isPlaying, status == .playing || isEnding, index != window.index || backend.time < 0.1 { return finishQueue() }
        if index != window.index, window.slots.indices.contains(index) {
            isEnding = false
            askedPlace = nil
            scheduleRecheck(after: Self.rereadingDelay)
            guard let id = window.slots[index].item else {
                // Ha entrado sola la preparada: nadie la ha pedido, así que se pasa a la que tocaba.
                window.index = index
                prepared = nil
                if queue.advance() { startFresh("corrección") } else { finishQueue() }
                return
            }
            window.index = index
            // Al dar la vuelta con «repetir todo», la siguiente todavía no está en `upcoming`.
            let isKnown = queue.next(1).first?.id == id ? queue.advance() : queue.jump(to: id)
            // Una entrada de la lista de antes, que se quedó por detrás en la ventana: manda la cola.
            guard isKnown else { return startFresh("corrección", playing: isPlaying) }
            if isPlaying { queue.markCurrentHeard() }
            Metrics.event("player.trackChange")
            scheduleReconcile()
        }
        if !isPlaying, let askedPlace, !askedPlace.isMet(by: reading), clock.now - askedPlace.at < Self.askedPlaceLifetime {
            // Si pasado un rato sigue diciendo otra cosa, es que la han movido desde fuera.
            return scheduleRecheck(after: Self.askedPlaceLifetime - (clock.now - askedPlace.at))
        }
        askedPlace = nil
        status = isPlaying ? .playing : .paused
        if isPlaying { loadingOrder = nil }
        wantsToPlay = isPlaying
        self.reading = reading
        readingCount += 1
    }

    /// La tecla de reproducir (o el Centro de Control) también funciona cuando el sistema no tiene lo que enseña
    /// la interfaz: la lista se ha acabado, la última orden ha fallado o se ha pausado sin llegar a
    /// salir. Se entiende como si se hubiera pulsado aquí, y nunca suena algo que no se vea.
    private func adoptExternalPlay(_ reading: Reading?) {
        // Recién pausado desde aquí, el sistema puede tardar en dejar de decir que suena.
        if let silencedAt, clock.now - silencedAt < Self.silenceTime {
            return scheduleRecheck(after: Self.silenceTime - (clock.now - silencedAt))
        }
        Metrics.event("player.externalPlay")
        if queue.current != nil, isWindowSent, backend.entryCount == window.slots.count {
            // La orden falló, o se movió la barra en pausa antes de que cargara, pero la canción sigue cargada y ha arrancado.
            // El sitio elegido no lo sabe el sistema: hay que llevarla. Si desde fuera han pasado a otra, no es para ella; y
            // tras un error se sigue por donde vaya, que ese salto puede ser lo que ha fallado.
            let chosen = lastError == nil ? heldPosition : nil, item = queue.current?.id
            lastError = nil
            heldPosition = nil
            sync(reading: reading)
            if let chosen, chosen > 0, queue.current?.id == item { seek(to: chosen, after: .zero) }
            return
        }
        // Sin nada en la cola, lo que ha arrancado es la preparada con el ratón encima.
        if queue.isEmpty { silence() } else { resume() }
    }

    private func finishQueue() {
        silence()
        queue.finish()
        window = QueueWindow()
        isWindowSent = false
        wantsToPlay = false
        isEnding = false
        status = .stopped
    }

    /// Espera a que la orden en curso acabe, bien o mal. Para pruebas y mediciones.
    public func waitForPendingOrder() async {
        var awaited: Task<Void, Never>?
        // Esperar otra vez a una tarea acabada no cede el hilo principal: sería un bucle sin fin.
        while order != nil, let task = orderTask, task != awaited {
            await task.value
            awaited = task
        }
    }

    /// Hay una orden de la que todavía no se sabe si ha salido bien.
    package var hasPendingOrder: Bool { order != nil }
}

extension Duration {
    var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
