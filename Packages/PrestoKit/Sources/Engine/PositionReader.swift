import Foundation
import Metrics

/// Lee la posición del reproductor sin preguntársela nunca al servicio de audio.
///
/// Preguntar es parar el hilo principal hasta que el servicio conteste, y si no contesta la app se queda colgada:
/// MediaPlayer se rinde a los 4 s, pero manda soltar la conexión al hilo principal, que es el que está esperando.
/// Cada orden borra la posición que el sistema tiene guardada y el servicio manda otra enseguida. Hasta que llega se
/// espera sin ocupar el hilo, y si no llega se da la última que se sabe: de lo demás se encargan los plazos del motor.
@MainActor
final class PositionReader {
    /// Lo que se espera a que llegue (medido: de 2 a 37 ms, y 88 al cambiar de canción).
    static let patience = Duration.milliseconds(300)
    /// A partir de aquí, el servicio no contesta. Es lo que espera MediaPlayer.
    static let serviceTimeout = Duration.seconds(4)

    private let isSaved: () -> Bool
    private let isPlaying: () -> Bool
    private let read: () -> TimeInterval
    private let clock: EngineClock

    private var last: TimeInterval = 0
    /// Desde cuándo falta la posición. Las esperas cuentan desde aquí: una emisora que no la mandara, o un servicio
    /// colgado, cuesta una espera por orden y no una por lectura.
    private var missingSince: ContinuousClock.Instant?
    private var hasBeenSaved = false
    /// El servicio ha contestado a algo después de la última orden.
    private var hasAnswered = false
    /// Suena y nunca se ha visto guardada: Apple ha dejado de usar esa propiedad y no sirve para saber nada.
    private(set) var isBlind = false

    /// - Parameters:
    ///   - isSaved: el sistema tiene la posición, y leerla no es preguntarla.
    ///   - read: la posición del sistema. Bloquea si `isSaved` es falso.
    init(isSaved: @escaping () -> Bool, isPlaying: @escaping () -> Bool, read: @escaping () -> TimeInterval, clock: EngineClock = EngineClock()) {
        (self.isSaved, self.isPlaying, self.read, self.clock) = (isSaved, isPlaying, read, clock)
    }

    /// La del sistema si la tiene; si no, la última que se sabe. No espera nunca.
    var time: TimeInterval {
        guard isKnown else { return last }
        let time = read()
        // En las emisoras en directo es NaN.
        last = time.isFinite ? time : 0
        return last
    }

    /// La de verdad: después de una orden, espera a que llegue.
    func sample() async -> (position: TimeInterval, at: ContinuousClock.Instant) {
        await waitUntilKnown(for: Self.patience)
        return (time, clock.now)
    }

    /// Se va a dar una orden, que borra lo que tenga guardado el sistema.
    /// - Parameter position: dónde deja la canción. Sin decirlo, donde esté.
    func willOrder(from position: TimeInterval? = nil) {
        last = position ?? time
        missingSince = nil
        hasAnswered = false
    }

    func serviceAnswered() { hasAnswered = true }

    /// Antes de una orden que para el hilo principal hasta que el servicio conteste: espera a tener noticias suyas
    /// desde la orden anterior. Lanza `serviceInterrupted` si no contesta, y entonces la orden no se puede dar.
    func waitForService() async throws {
        if !hasAnswered { await waitUntilKnown(for: hasBeenSaved ? Self.serviceTimeout : Self.patience) }
        try Task.checkCancellation()
        // Si no se ha visto nunca, que falte no dice nada del servicio.
        guard isKnown || hasAnswered || !hasBeenSaved else { throw PlayerError.serviceInterrupted }
    }

    private var isKnown: Bool {
        if isBlind { return true }
        guard isSaved() else { return false }
        hasBeenSaved = true
        missingSince = nil
        return true
    }

    private func waitUntilKnown(for limit: Duration) async {
        while !isKnown {
            let now = clock.now, since = missingSince ?? now
            missingSince = since
            guard now - since < limit else { break }
            do { try await clock.sleep(for: .milliseconds(3)) } catch { return }
        }
        // MusicKit no dice que suena hasta que le llega la posición: tendría que haberse visto.
        if !hasBeenSaved, !isBlind, isPlaying() {
            isBlind = true
            Metrics.event("player.positionBlind")
        }
    }
}
