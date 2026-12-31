import Foundation
import SwiftUI

/// Calcula por dónde va la canción a partir de la última posición conocida, sin que nadie
/// tenga que ir contando.
struct PlaybackClock: Hashable, Sendable {
    /// Segundos reproducidos en el instante `date`.
    var position: TimeInterval
    var date: Date
    var duration: TimeInterval?
    var isRunning: Bool

    init(position: TimeInterval, date: Date, duration: TimeInterval?, isRunning: Bool) {
        self.position = position
        self.date = date
        self.duration = duration.flatMap { $0 > 0 ? $0 : nil }
        self.isRunning = isRunning
    }

    func elapsed(at now: Date) -> TimeInterval {
        let elapsed = max(0, position + (isRunning ? max(0, now.timeIntervalSince(date)) : 0))
        return duration.map { min(elapsed, $0) } ?? elapsed
    }

    func progress(at now: Date) -> Double {
        duration.map { elapsed(at: now) / $0 } ?? 0
    }

    /// Instante en el que se llegó, o se llegará, a un segundo de la canción.
    func moment(of second: TimeInterval) -> Date { date.addingTimeInterval(second - position) }

    /// Segundos que avanza o retrocede cada paso con VoiceOver: los saltos habituales de los
    /// reproductores, el menor con el que la canción entera se recorre en 60 pasos o menos.
    /// Una canción normal va de 5 en 5; una sesión de una hora, de minuto en minuto.
    var stepLength: TimeInterval? {
        duration.map { duration in [5, 10, 15, 30].first { $0 * 60 >= duration } ?? 60 }
    }

    /// Posición y duración para VoiceOver, en segundos enteros: los mismos que se ven. `PlayerPositionFormat` las
    /// pone en palabras.
    func spokenPosition(at now: Date, fraction: Double? = nil) -> PlayerPositionFormat.Input {
        seconds(at: now, fraction: fraction).map { PlayerPositionFormat.Input(elapsed: $0.elapsed, duration: $0.total) } ?? .init()
    }

    /// Textos de tiempo transcurrido y restante. Los dos cambian a la vez y siempre suman
    /// la duración. `fraction` sustituye a la posición real mientras se arrastra.
    func labels(at now: Date, fraction: Double? = nil) -> (elapsed: String, remaining: String)? {
        seconds(at: now, fraction: fraction).map { (DurationText.format(seconds: $0.elapsed), "\u{2212}" + DurationText.format(seconds: $0.total - $0.elapsed)) }
    }

    private func seconds(at now: Date, fraction: Double?) -> (elapsed: Int, total: Int)? {
        guard let duration else { return nil }
        let total = Int(duration)
        return (min(Int(fraction.map { $0 * duration } ?? elapsed(at: now)), total), total)
    }
}

/// Momentos en los que hay que repintar algo que depende del reloj: cada `step` segundos de
/// canción, contados desde su comienzo, y ninguno más al terminar. Con el reloj parado o la
/// ventana oculta, solo el primero.
struct PlaybackSchedule: TimelineSchedule, Equatable {
    var clock: PlaybackClock
    var step: TimeInterval
    var isVisible: Bool

    func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next: Date? = start
        return AnyIterator {
            guard let current = next else { return nil }
            next = following(current)
            return current
        }
    }

    private func following(_ current: Date) -> Date? {
        guard clock.isRunning, isVisible, let duration = clock.duration else { return nil }
        let elapsed = clock.elapsed(at: current)
        guard elapsed < duration else { return nil }
        // El margen evita repetir el mismo paso por el redondeo de las fechas.
        let second = min((((elapsed + 0.001) / step).rounded(.down) + 1) * step, duration)
        let moment = clock.moment(of: second)
        // El redondeo puede dejar la fecha del final una millonésima antes de la duración. Entonces lo
        // siguiente sería esa misma fecha, sin parar, y `TimelineView` bloquearía la app pidiéndola.
        return moment > current ? moment : nil
    }
}
