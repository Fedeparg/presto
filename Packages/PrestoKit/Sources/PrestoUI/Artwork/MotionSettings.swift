import Foundation
import Metrics
import Observation

/// Lo que comparten todas las carátulas animadas: el interruptor, el ahorro de energía, los avisos
/// de memoria y cuántas se mueven a la vez.
@MainActor
@Observable
public final class MotionSettings {
    public static let shared = MotionSettings()

    /// Salvaguarda contra una página con decenas de vídeos: en Inicio se ven cuatro o cinco mezclas.
    /// Las que no caben se quedan con la carátula fija hasta que haya sitio.
    static let maximumVideos = 8

    /// `PRESTO_ANIMATED_ARTWORK=0` las apaga del todo: ni se pregunta a Apple si existen.
    public let isEnabled: Bool
    private(set) var isLowPower: Bool
    private(set) var isMemoryShort = false
    /// Cambia cuando queda sitio y alguna carátula se había quedado sin él.
    private(set) var turn = 0
    /// Para pruebas y mediciones: como si la app estuviera siempre delante.
    public var treatsAppAsActive = false
    /// Para pruebas: de dónde se lee el modo de bajo consumo al recibir el aviso del sistema.
    @ObservationIgnored public var readLowPower: @MainActor () -> Bool

    /// Tras un aviso de memoria no se vuelve a mover nada en este tiempo.
    @ObservationIgnored private let memoryPause: Duration
    @ObservationIgnored private var memoryTask: Task<Void, Never>?
    @ObservationIgnored private var powerObserver: NotificationToken?
    @ObservationIgnored private var players: [MotionPlayer] = []
    @ObservationIgnored private var hasRefused = false

    /// El aviso de energía se escucha aquí, y no en las carátulas, para que valga también el que
    /// llega cuando no hay ninguna en pantalla.
    init(
        environment: [String: String] = ProcessInfo.processInfo.environment, memoryPause: Duration = .seconds(300),
        notifications: NotificationCenter = .default, readLowPower: @escaping @MainActor () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled }
    ) {
        isEnabled = Self.isEnabled(environment)
        self.memoryPause = memoryPause
        self.readLowPower = readLowPower
        isLowPower = readLowPower()
        powerObserver = NotificationToken(.NSProcessInfoPowerStateDidChange, in: notifications) { [weak self] in
            guard let self else { return }
            let isLowPower = self.readLowPower()
            if isLowPower != self.isLowPower { self.isLowPower = isLowPower }
        }
    }

    nonisolated static func isEnabled(_ environment: [String: String]) -> Bool { environment["PRESTO_ANIMATED_ARTWORK"] != "0" }

    // MARK: Sitio

    /// Pide sitio para un vídeo. Quien lo recibe tiene que devolverlo con `leave`.
    func claim(_ player: MotionPlayer) -> Bool {
        if players.contains(where: { $0 === player }) { return true }
        guard players.count < Self.maximumVideos else {
            hasRefused = true
            return false
        }
        players.append(player)
        return true
    }

    func leave(_ player: MotionPlayer) {
        guard let index = players.firstIndex(where: { $0 === player }) else { return }
        players.remove(at: index)
        guard hasRefused else { return }
        hasRefused = false
        turn += 1
    }

    // MARK: Memoria

    /// Para avisos de presión de memoria: suelta los vídeos que haya y no pone otros en unos minutos.
    public func relieveMemory() {
        isMemoryShort = true
        for player in players { player.release() }
        memoryTask?.cancel()
        memoryTask = Task { [weak self, memoryPause] in
            try? await Task.sleep(for: memoryPause)
            if !Task.isCancelled { self?.isMemoryShort = false }
        }
    }

    // MARK: Pruebas y mediciones

    public struct Video: Sendable {
        public var size: CGSize
        /// Por dónde va.
        public var seconds: Double
        /// 1 es la velocidad normal, y 0, parado.
        public var rate: Double
        public var isPlaying: Bool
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
