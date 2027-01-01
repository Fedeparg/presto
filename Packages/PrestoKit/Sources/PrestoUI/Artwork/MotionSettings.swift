import Foundation
import Metrics
import Observation

/// Lo que comparten todas las carátulas animadas: el interruptor, el ahorro de energía, los avisos
/// de memoria y cuántas se mueven a la vez.
@MainActor
@Observable
public final class MotionSettings {
    public static let shared = MotionSettings()

    /// Tope de seguridad, no de diseño: se mueven todas las carátulas a la vista. En una cuadrícula a
    /// pantalla completa se ven 24 en un portátil de 14 pulgadas y 66 en un monitor de 2560×1440.
    /// Las que no caben se quedan con la carátula fija y hacen cola hasta que haya sitio.
    nonisolated static let defaultMaximumVideos = 72
    /// Para medir con otro: `PRESTO_MOTION_MAXIMUM=8`.
    let maximumVideos: Int

    /// Desplazándose no arranca ninguna hasta que lleva este tiempo quieto.
    static let settling: Duration = .milliseconds(200)
    /// Entre el arranque de una y el de la siguiente, para que no aparezcan todas de golpe.
    static let stagger: Duration = .milliseconds(60)

    /// El interruptor de Ajustes. Apagado, ni se pregunta a Apple si existen. `PRESTO_ANIMATED_ARTWORK`
    /// lo fija en esa ejecución: `0`, apagadas; `1`, encendidas.
    @ObservationIgnored public let animated: SwitchSetting
    public var isEnabled: Bool { animated.isOn }
    /// Cómo se paran con otra app delante. No se observa: vale para la próxima vez.
    @ObservationIgnored public var brake: MotionBrake
    private(set) var isLowPower: Bool
    private(set) var isMemoryShort = false
    /// Para pruebas y mediciones: como si la app estuviera siempre delante.
    public var treatsAppAsActive = false
    /// Para medir con la ventana detrás de otra que la tapa entera. Solo lo usa `MotionCheck`.
    public var treatsWindowAsVisible = false
    /// Para pruebas: como si el Mac estuviera en bajo consumo, o como si no. `nil`, lo que diga el sistema.
    /// Es la única forma de fijarlo: sin ella, lo que se prueba depende de cómo esté el Mac.
    @ObservationIgnored public var lowPowerOverride: Bool? { didSet { updateLowPower() } }
    @ObservationIgnored private let readLowPower: @MainActor () -> Bool

    /// Tras un aviso de memoria no se vuelve a mover nada en este tiempo.
    @ObservationIgnored private let memoryPause: Duration
    @ObservationIgnored private var memoryTask: Task<Void, Never>?
    @ObservationIgnored private var powerObserver: NotificationToken?
    @ObservationIgnored private var players: [MotionPlayer] = []
    /// Quienes se han quedado sin sitio, por orden de llegada. Dejar de verse los saca de la cola.
    @ObservationIgnored private var waiting: [Waiting] = []

    @ObservationIgnored private var lastScroll: ContinuousClock.Instant?
    @ObservationIgnored private var lastStart: ContinuousClock.Instant?

    private struct Waiting { weak var player: MotionPlayer? }

    /// El aviso de energía se escucha aquí, y no en las carátulas, para que valga también el que
    /// llega cuando no hay ninguna en pantalla.
    init(
        environment: [String: String] = ProcessInfo.processInfo.environment, memoryPause: Duration = .seconds(300),
        notifications: NotificationCenter = .default, defaults: UserDefaults = .standard, readLowPower: @escaping @MainActor () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled }
    ) {
        animated = SwitchSetting(key: SwitchSetting.animatedArtworkKey, lock: Self.lock(environment), defaults: defaults)
        brake = MotionBrake(environment)
#if PRESTO_PUBLICA
        maximumVideos = Self.defaultMaximumVideos
#else
        maximumVideos = environment["PRESTO_MOTION_MAXIMUM"].flatMap(Int.init) ?? Self.defaultMaximumVideos
#endif
        self.memoryPause = memoryPause
        self.readLowPower = readLowPower
        isLowPower = readLowPower()
        powerObserver = NotificationToken(.NSProcessInfoPowerStateDidChange, in: notifications) { [weak self] in
            self?.updateLowPower()
        }
    }

    private func updateLowPower() {
        let isLowPower = lowPowerOverride ?? readLowPower()
        if isLowPower != self.isLowPower { self.isLowPower = isLowPower }
    }

    nonisolated static func lock(_ environment: [String: String]) -> SwitchSetting.Lock? {
#if PRESTO_PUBLICA
        return nil
#else
        let variable = "PRESTO_ANIMATED_ARTWORK"
        return switch environment[variable] {
        case "0": .variable(variable, isOn: false)
        case "1": .variable(variable, isOn: true)
        default: nil
        }
#endif
    }

    // MARK: Sitio

    /// Pide sitio para un vídeo. Si no lo hay, queda en la cola y se le avisará con `gotPlace`.
    /// Tanto quien lo recibe como quien espera tiene que irse con `leave`.
    func claim(_ player: MotionPlayer) -> Bool {
        if players.contains(where: { $0 === player }) { return true }
        guard players.count < maximumVideos else {
            // Quien ya esperaba conserva su puesto.
            if !waiting.contains(where: { $0.player === player }) { waiting.append(Waiting(player: player)) }
            return false
        }
        players.append(player)
        return true
    }

    /// Devuelve el sitio o deja la cola. El hueco pasa en el acto a quien más tiempo lleva
    /// esperando, así que nadie se le puede adelantar mientras carga.
    func leave(_ player: MotionPlayer) {
        waiting.removeAll { $0.player == nil || $0.player === player }
        guard let index = players.firstIndex(where: { $0 === player }) else { return }
        players.remove(at: index)
        guard !waiting.isEmpty, let next = waiting.removeFirst().player else { return }
        players.append(next)
        next.gotPlace()
    }

    // MARK: Ritmo

    /// La página o una de sus filas se ha movido.
    func scrolled(at time: ContinuousClock.Instant = .now) { lastScroll = time }

    func hasScrolled(within pause: Duration) -> Bool { lastScroll.map { $0 + pause > .now } ?? false }

    /// Espera a que el desplazamiento se calme.
    func settled(for pause: Duration = MotionSettings.settling) async {
        while let lastScroll, !Task.isCancelled {
            let end = lastScroll + pause
            guard end > .now else { return }
            try? await Task.sleep(until: end)
        }
    }

    /// Espera su turno para arrancar: el primero no espera y cada uno sale un poco después del anterior.
    func turnToStart() async {
        try? await Task.sleep(until: nextTurn(after: .now))
    }

    func nextTurn(after now: ContinuousClock.Instant) -> ContinuousClock.Instant {
        let turn = max(now, lastStart.map { $0 + Self.stagger } ?? now)
        lastStart = turn
        return turn
    }

    // MARK: Memoria

    /// Para avisos de presión de memoria: suelta los vídeos que haya y no pone otros en unos minutos.
    public func relieveMemory() {
        isMemoryShort = true
        // Sin cola: los huecos que dejan no son para nadie.
        waiting = []
        for player in players { player.release() }
        memoryTask?.cancel()
        memoryTask = Task { [weak self, memoryPause] in
            try? await Task.sleep(for: memoryPause)
            if !Task.isCancelled { self?.isMemoryShort = false }
        }
    }

    // MARK: Pruebas y mediciones

    /// Da por terminada la espera de `relieveMemory`, para que una prueba no dependa de la anterior.
    public func endMemoryPause() {
        memoryTask?.cancel()
        isMemoryShort = false
    }

    public struct Video: Sendable {
        public var size: CGSize
        /// Por dónde va.
        public var seconds: Double
        /// 1 es la velocidad normal, y 0, parado.
        public var rate: Double
        public var isPlaying: Bool
        /// Lo que se ha bajado de la red para él.
        public var bytes: Int64
    }

    /// Los vídeos que hay ahora mismo, se muevan o no.
    public var videos: [Video] { players.compactMap(\.status) }
    /// Sitios ocupados: los de los vídeos que hay y los de quienes aún lo están cargando.
    var places: Int { players.count }
}

/// Deja de escuchar al desaparecer.
private final class NotificationToken {
    private let center: NotificationCenter
    private let token: any NSObjectProtocol

    init(_ name: Notification.Name, in center: NotificationCenter, action: @escaping @MainActor () -> Void) {
        self.center = center
        token = center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { action() } }
    }

    deinit { center.removeObserver(token) }
}
