import Foundation
import Synchronization

/// «No pedir antes de»: cuando Apple contesta 429 a una petición, las demás del mismo cliente tampoco salen
/// hasta que pase la espera. Si cada una esperara por su cuenta, el resto seguiría insistiendo.
final class RateLimitGate: Sendable {
    /// Una cabecera absurda no puede dejar la app sin pedir nada durante días.
    static let longestHold: TimeInterval = 3600

    private let opening = Mutex<ContinuousClock.Instant?>(nil)

    /// No acorta una espera que ya estuviera puesta.
    func hold(for delay: TimeInterval, now: ContinuousClock.Instant = .now) {
        let until = now + .seconds(min(max(delay, 0), Self.longestHold))
        opening.withLock { $0 = max($0 ?? until, until) }
    }

    /// Segundos que faltan, o `nil` si ya se puede pedir.
    func remaining(now: ContinuousClock.Instant = .now) -> TimeInterval? {
        opening.withLock { opening in
            guard let until = opening else { return nil }
            guard until > now else {
                opening = nil
                return nil
            }
            return now.duration(to: until) / .seconds(1)
        }
    }
}
