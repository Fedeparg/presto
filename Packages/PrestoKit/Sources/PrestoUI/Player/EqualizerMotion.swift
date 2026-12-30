import CoreGraphics
import Foundation

/// Altura de las tres barras de «sonando» en cada instante, de 0 a 1.
///
/// Es una cuenta, sin capas ni relojes: `EqualizerView` se la da ya calculada a Core Animation, y
/// así se sabe siempre por dónde van las barras aunque se las interrumpa a mitad de algo.
struct EqualizerMotion: Equatable {
    /// Lo que tardan en frenar del todo, o en coger su velocidad.
    static let rampDuration: TimeInterval = 1

    /// Altura de cada barra a lo largo de un ciclo. El primer valor es el que se ve en reposo.
    static let heights: [[CGFloat]] = [
        [0.45, 0.9, 0.3, 0.7, 0.45], [0.9, 0.4, 0.75, 0.25, 0.9], [0.6, 0.95, 0.35, 1, 0.6],
    ]
    static func period(of bar: Int) -> TimeInterval { 1.1 + Double(bar) * 0.17 }

    enum State: Equatable {
        case resting
        /// Desde `date`. Si `from` no es `nil`, arrancando poco a poco desde esas alturas.
        case moving(since: TimeInterval, from: [CGFloat]?)
        /// Desde `date`, hacia el reposo. `slopes` es con qué ímpetu iba cada barra hacia él.
        case braking(since: TimeInterval, from: [CGFloat], slopes: [CGFloat])
    }

    private(set) var state = State.resting

    var isMoving: Bool { if case .moving = state { true } else { false } }

    // MARK: Órdenes

    /// A toda velocidad desde el principio: para barras que aparecen con la canción ya empezada.
    mutating func appear(at date: TimeInterval) { state = .moving(since: date, from: nil) }

    mutating func start(at date: TimeInterval) {
        guard !isMoving else { return }
        state = .moving(since: date, from: Self.heights.indices.map { height(of: $0, at: date) })
    }

    /// Cada barra va desde donde esté hasta su reposo sin volver atrás ni pasarse. Si ya iba hacia
    /// él, sale con la velocidad que llevaba; si iba en contra, desde parada.
    mutating func brake(at date: TimeInterval) {
        guard isMoving else { return }
        let from = Self.heights.indices.map { height(of: $0, at: date) }
        let moment = 0.005
        let slopes: [CGFloat] = from.indices.map { bar in
            let distance = Self.heights[bar][0] - from[bar]
            guard abs(distance) > 0.001 else { return 0 }
            let speed = (from[bar] - height(of: bar, at: date - moment)) / moment
            // Con más de 3 la curva se pasaría de largo.
            return min(max(speed * Self.rampDuration / distance, 0), 3)
        }
        state = .braking(since: date, from: from, slopes: slopes)
    }

    mutating func stop() { state = .resting }

    // MARK: Alturas

    func height(of bar: Int, at date: TimeInterval) -> CGFloat {
        let rest = Self.heights[bar][0]
        switch state {
        case .resting:
            return rest
        case .moving(let start, nil):
            return Self.dance(bar, cycles: (date - start) / Self.period(of: bar))
        case .moving(let start, let from?):
            // La velocidad crece por igual durante la rampa, y la distancia al reposo se va borrando.
            let ramp = Self.rampDuration, x = min(max((date - start) / ramp, 0), 1)
            let seconds = x < 1 ? ramp * x * x / 2 : date - start - ramp / 2
            return Self.dance(bar, cycles: seconds / Self.period(of: bar)) + (from[bar] - rest) * (1 - x) * (1 - x) * (1 + 2 * x)
        case .braking(let start, let from, let slopes):
            let x = min(max((date - start) / Self.rampDuration, 0), 1)
            let part = slopes[bar] * x * (1 - x) * (1 - x) + x * x * (3 - 2 * x)
            return from[bar] + (rest - from[bar]) * part
        }
    }

    private static func dance(_ bar: Int, cycles: Double) -> CGFloat {
        let values = heights[bar], position = (cycles - cycles.rounded(.down)) * Double(values.count - 1)
        let index = min(Int(position), values.count - 2)
        return values[index] + (values[index + 1] - values[index]) * (position - Double(index))
    }
}
