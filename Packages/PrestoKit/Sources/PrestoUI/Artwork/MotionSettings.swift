import Foundation
import Metrics
import Observation

/// Lo que comparten todas las carátulas animadas: el interruptor, el ahorro de energía, los avisos
/// de memoria y cuál es la que se mueve ahora.
@MainActor
@Observable
public final class MotionSettings {
    public static let shared = MotionSettings()

    /// `PRESTO_ANIMATED_ARTWORK=0` las apaga del todo: ni se pregunta a Apple si existen.
    public let isEnabled: Bool
    private(set) var isLowPower: Bool
    private(set) var isMemoryShort = false
    /// Para pruebas y mediciones: como si la app estuviera siempre delante.
    public var treatsAppAsActive = false

    /// Tras un aviso de memoria no se vuelve a mover nada en este tiempo.
    @ObservationIgnored private let memoryPause: Duration
    @ObservationIgnored private var memoryTask: Task<Void, Never>?
    @ObservationIgnored private weak var active: MotionPlayer?

    init(environment: [String: String] = ProcessInfo.processInfo.environment, isLowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled, memoryPause: Duration = .seconds(300)) {
        isEnabled = Self.isEnabled(environment)
        self.isLowPower = isLowPower
        self.memoryPause = memoryPause
    }

    nonisolated static func isEnabled(_ environment: [String: String]) -> Bool { environment["PRESTO_ANIMATED_ARTWORK"] != "0" }

    /// Solo hay un vídeo a la vez: el que empieza suelta al anterior.
    func activate(_ player: MotionPlayer) {
        if let active, active !== player { active.release() }
        active = player
    }

    /// Para avisos de presión de memoria: suelta el vídeo que haya y no pone otro en unos minutos.
    public func relieveMemory() {
        isMemoryShort = true
        active?.release()
        memoryTask?.cancel()
        memoryTask = Task { [weak self, memoryPause] in
            try? await Task.sleep(for: memoryPause)
            if !Task.isCancelled { self?.isMemoryShort = false }
        }
    }

    public func powerStateChanged(isLowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled) {
        if isLowPower != self.isLowPower { self.isLowPower = isLowPower }
    }

    /// Para pruebas y mediciones: tamaño y segundo por el que va el vídeo que se ve.
    public var activeVideo: (size: CGSize, seconds: Double, isPlaying: Bool)? { active?.status }
}
