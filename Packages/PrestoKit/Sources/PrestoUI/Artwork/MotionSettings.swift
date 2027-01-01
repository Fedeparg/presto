import Foundation
import Metrics
import Observation

/// Lo que comparten todas las carátulas animadas: el interruptor, el ahorro de energía, los avisos
/// de memoria y cuántas se mueven a la vez.
@MainActor
@Observable
public final class MotionSettings {
    public static let shared = MotionSettings(gathering: .milliseconds(250))

    /// Cuántas se mueven a la vez en cada ventana: las que se ven en Música, que en una página pocas veces pasan de
    /// cinco o seis. Las demás se quedan con la carátula fija y esperan: ver `arrange`.
    nonisolated static let defaultMaximumVideos = 6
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
    /// Quienes no tienen sitio, por orden de llegada. Dejar de verse los saca de la cola.
    @ObservationIgnored private var waiting: [Waiting] = []
    /// Lo que se espera a que lleguen todas las de una página antes de repartir, para que los sitios no sean de las
    /// que antes supieron si tenían vídeo. Cero: según llegan.
    @ObservationIgnored private let gathering: Duration
    @ObservationIgnored private var arranging: Task<Void, Never>?

    @ObservationIgnored private var lastScroll: ContinuousClock.Instant?
    @ObservationIgnored private var lastStart: ContinuousClock.Instant?

    private struct Waiting { weak var player: MotionPlayer? }

    /// El aviso de energía se escucha aquí, y no en las carátulas, para que valga también el que
    /// llega cuando no hay ninguna en pantalla.
    init(
        environment: [String: String] = ProcessInfo.processInfo.environment, memoryPause: Duration = .seconds(300), gathering: Duration = .zero,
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
        self.gathering = gathering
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
        if gathering == .zero, holders(in: player.spot.window).count < maximumVideos {
            players.append(player)
            return true
        }
        // Quien ya esperaba conserva su puesto.
        if !waiting.contains(where: { $0.player === player }) { waiting.append(Waiting(player: player)) }
        rearrange()
        return false
    }

    /// Devuelve el sitio o deja la cola. El hueco pasa a otra, que lo tiene desde ese momento: nadie se le puede
    /// adelantar mientras carga.
    func leave(_ player: MotionPlayer) {
        waiting.removeAll { $0.player == nil || $0.player === player }
        guard let index = players.firstIndex(where: { $0 === player }) else { return }
        players.remove(at: index)
        rearrange()
    }

    /// Una carátula se ve más o menos que antes, o está en otro sitio de la página.
    func spotChanged() { rearrange() }

    private func holders(in window: ObjectIdentifier?) -> [MotionPlayer] { players.filter { $0.spot.window == window } }

    /// Reparte cuando la página lleve un momento quieta: mientras se desplaza, cada paso cambia lo que se ve.
    private func rearrange() {
        guard !waiting.isEmpty, arranging == nil else { return }
        guard gathering > .zero else { return arrange() }
        arranging = Task { [weak self, gathering] in
            try? await Task.sleep(for: gathering)
            await self?.settled()
            self?.arranging = nil
            self?.arrange()
        }
    }

    /// Los sitios libres de cada ventana son para las que más se ven, empezando por arriba.
    ///
    /// Quien ya se mueve y se sigue viendo casi entera conserva el suyo aunque lleguen otras por encima: si no, con
    /// cada desplazamiento se pararían unas y arrancarían otras. Una que se ha quedado asomando, o fuera, lo deja solo
    /// si hay a quién dárselo.
    private func arrange() {
        waiting.removeAll { $0.player == nil }
        for window in Set(waiting.map { $0.player?.spot.window }) {
            let holders = holders(in: window)
            let next = waiting.compactMap(\.player).filter { $0.spot.window == window }.enumerated()
                .sorted { $0.element.spot == $1.element.spot ? $0.offset < $1.offset : $0.element.spot.comes(before: $1.element.spot) }.map(\.element)
            let chosen = next.prefix(max(0, maximumVideos - holders.count))
            let better = next.dropFirst(chosen.count).count { $0.spot.visibility == .mostly } - holders.count(where: \.isYielding)
            let worst = holders.filter { !$0.isYielding && $0.spot.visibility < .mostly }.sorted { $1.spot.comes(before: $0.spot) }.prefix(max(0, better))
            waiting.removeAll { waiting in chosen.contains { $0 === waiting.player } }
            players += chosen
            chosen.forEach { $0.gotPlace() }
            worst.forEach { $0.yieldPlace() }
        }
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

/// Dónde está una carátula que se puede mover, para saber a cuáles les toca.
struct MotionSpot: Equatable {
    enum Visibility: Int, Comparable {
        case hidden, peeking, mostly
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    var window: ObjectIdentifier?
    var isOnScreen = true
    /// Se ve al menos la mitad.
    var isMostlyOnScreen = true
    /// En la página, no en la pantalla: no cambia al desplazarla.
    var origin = CGPoint.zero

    /// La de una vista que aún no sabe si se ve.
    static let unseen = MotionSpot(isOnScreen: false, isMostlyOnScreen: false)

    var visibility: Visibility { !isOnScreen ? .hidden : isMostlyOnScreen ? .mostly : .peeking }

    /// Primero las que se ven más, y después de arriba abajo y de izquierda a derecha.
    func comes(before other: MotionSpot) -> Bool {
        if visibility != other.visibility { return visibility > other.visibility }
        return origin.y == other.origin.y ? origin.x < other.origin.x : origin.y < other.origin.y
    }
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
