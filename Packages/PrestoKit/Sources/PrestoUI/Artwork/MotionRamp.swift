import Foundation
import SwiftUI

/// Cómo se para una carátula al pasar a otra app. `PRESTO_MOTION_BRAKE`, para compararlos.
public enum MotionBrake: String, Sendable, CaseIterable {
    /// Baja la velocidad del vídeo hasta pararlo, y la sube al volver.
    case rate
    /// Se funde con la carátula fija, y al volver se funde con el vídeo donde se quedó.
    case fade
    /// Se para en seco en el fotograma que haya.
    case cut

    init(_ environment: [String: String]) {
#if PRESTO_PUBLICA
        self = .rate
#else
        self = environment["PRESTO_MOTION_BRAKE"].flatMap(Self.init) ?? .rate
#endif
    }
}

/// Velocidades para frenar y arrancar un vídeo sin que se vea a saltos.
///
/// Un vídeo solo tiene los fotogramas que trae: a un décimo de velocidad, uno de 30 por segundo
/// enseña 3. Por eso la curva cae despacio al principio y rápido al final, y se corta en cuanto el
/// siguiente fotograma tardaría demasiado: seguir bajando no se vería, o se vería como un salto.
struct MotionRamp: Equatable {
    /// Lo que duraría hasta velocidad cero. Lo que se ve es menos, por el corte: unos 0,4 s.
    /// Con más, a 24 fotogramas por segundo, quedan varios por debajo del mínimo; con menos apenas
    /// hay fotogramas en los que notar que frena.
    var duration = 0.6
    var curve = UnitCurve.easeIn
    /// Por debajo de estos fotogramas por segundo el movimiento se ve a saltos.
    var minimumFrameRate = 12.0
    /// Un cambio por fotograma: más no se verían.
    var step = 1.0 / 30

    /// Para lo que no dice a cuántos va: el más lento de los que usa Apple.
    static let assumedFrameRate = 24.0

    struct Step: Equatable {
        var speed: Double
        var seconds: Double
    }

    /// De la velocidad normal a cero, sin cortar.
    private var speeds: [Double] {
        let count = Int((duration / step).rounded())
        return (1...count).map { 1 - curve.value(at: Double($0) / Double(count)) }
    }

    /// Los pasos para parar. Después del último, velocidad cero. Si ya iba frenando o arrancando,
    /// sigue desde la velocidad que lleve.
    func braking(from speed: Double, position: Double, frameRate: Double) -> [Step] {
        let steps = speeds.filter { $0 > 0 && $0 < speed }.map { Step(speed: $0, seconds: step) }
        let shown = Self.frameTimes(steps, position: position, frameRate: frameRate)
        // El último que llega a tiempo. Lo demás ya no se vería moverse.
        var end = 0.0
        for time in shown {
            guard time - end <= 1 / minimumFrameRate else { break }
            end = time
        }
        var left = end, kept: [Step] = []
        for step in steps where left > 0.000_001 {
            kept.append(Step(speed: step.speed, seconds: min(step.seconds, left)))
            left -= step.seconds
        }
        return kept
    }

    /// Los pasos para arrancar, el camino contrario: empieza ya con fotogramas suficientes. Después
    /// del último, velocidad normal.
    func starting(from speed: Double, frameRate: Double) -> [Step] {
        speeds.reversed().filter { $0 < 1 && $0 > speed && $0 * frameRate >= minimumFrameRate }.map { Step(speed: $0, seconds: step) }
    }

    /// En qué momento aparece cada fotograma nuevo, desde que empieza el primer paso.
    static func frameTimes(_ steps: [Step], position: Double, frameRate: Double) -> [Double] {
        // Un margen para que estar justo en un fotograma no lo cuente como nuevo.
        var times: [Double] = [], start = 0.0, frame = position * frameRate + 0.001
        for step in steps {
            let end = frame + step.speed * step.seconds * frameRate
            var next = frame.rounded(.down) + 1
            while next <= end {
                times.append(start + (next - frame) / (step.speed * frameRate))
                next += 1
            }
            frame = end
            start += step.seconds
        }
        return times
    }
}
