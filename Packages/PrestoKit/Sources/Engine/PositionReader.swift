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
    private let mark: () -> AnyObject?
    private let clock: EngineClock

    private var last: TimeInterval = 0
    /// Por dónde iba al dar la última orden.
    private var before: (position: TimeInterval, at: ContinuousClock.Instant)?
    /// Esa orden no se ha cumplido. La posición la ha borrado igual, y el servicio puede no mandar otra.
    private var isLost = false
    /// Desde cuándo falta la posición. Las esperas cuentan desde aquí: una emisora que no la mandara, o un servicio
    /// colgado, cuesta una espera por orden y no una por lectura.
    private var missingSince: ContinuousClock.Instant?
    private var hasBeenSaved = false
    /// El servicio ha contestado a algo después de la última orden.
    private var hasAnswered = false
    /// Suena y nunca se ha visto guardada: Apple ha dejado de usar esa propiedad, y se lee sin mirarla. En cuanto se vea
    /// una vez, sí la usa: solo tardaba, y no se vuelve a dudar.
    private(set) var isBlind = false
    /// La posición guardada puede ser aún la de la canción de antes: ponerle otra cola al sistema no la borra.
    private var isFromOldQueue = false
    private(set) var queueCount = 0
    /// El sistema se ha quejado de esta cola (`PlayerError.isTransient`), aunque la cargue.
    var hasComplaint = false
    /// La que había guardada al poner la última cola.
    private var oldMark: AnyObject?
    /// La cola ha cargado con la orden de sonar ya dada, que no ha borrado la posición: mientras sea `oldMark`, no vale.
    private var mayBeStale = false

    /// - Parameters:
    ///   - isSaved: el sistema tiene la posición, y leerla no es preguntarla.
    ///   - read: la posición del sistema. Bloquea si `isSaved` es falso.
    ///   - mark: lo que tiene guardado, para saber si ha llegado otra.
    init(
        isSaved: @escaping () -> Bool, isPlaying: @escaping () -> Bool, read: @escaping () -> TimeInterval, mark: @escaping () -> AnyObject? = { nil },
        clock: EngineClock = EngineClock()
    ) {
        (self.isSaved, self.isPlaying, self.read, self.mark, self.clock) = (isSaved, isPlaying, read, mark, clock)
    }

    /// La del sistema si la tiene; si no, la última que se sabe. No espera nunca.
    var time: TimeInterval {
        guard isKnown else {
            guard isLost, let before else { return last }
            return before.position + (isPlaying() ? (clock.now - before.at).seconds : 0)
        }
        let saved = read()
        // En las emisoras en directo es NaN.
        let time = saved.isFinite ? saved : 0
        if !isFromOldQueue { last = time }
        return time
    }

    /// La de verdad: después de una orden, espera a que llegue.
    func sample() async -> (position: TimeInterval, at: ContinuousClock.Instant) {
        await wait(for: Self.patience) { isKnown }
        return (time, clock.now)
    }

    /// Se va a dar una orden, que borra lo que tenga guardado el sistema.
    /// - Parameter position: dónde deja la canción. Sin decirlo, donde esté.
    func willOrder(from position: TimeInterval? = nil) {
        // Una cola de la que el sistema se ha quejado sigue contando como sin cargar aunque suene.
        let now = isFromOldQueue && !isSaved() ? last : time
        (before, isLost) = ((now, clock.now), false)
        last = position ?? (isFromOldQueue ? last : now)
        missingSince = nil
        hasAnswered = false
        (isFromOldQueue, mayBeStale, oldMark) = (false, false, nil)
    }

    /// Se va a poner otra cola. Si se pausa mientras carga, el servicio no manda ninguna posición, y la última que se sabe
    /// tiene que ser el principio de la nueva.
    func willChangeQueue() {
        willOrder(from: 0)
        oldMark = mark()
        isFromOldQueue = true
        queueCount += 1
        hasComplaint = false
    }

    /// Ha acabado de cargar una cola. Si no es la última que se ha puesto (`queueCount`), solo dice que el servicio contesta.
    /// - Parameter isPlaying: llevaba detrás la orden de sonar.
    func didLoad(_ queue: Int, isPlaying: Bool = false) {
        serviceAnswered()
        guard queue == queueCount, isFromOldQueue else { return }
        (isFromOldQueue, mayBeStale) = (false, isPlaying)
    }

    func serviceAnswered() { hasAnswered = true }

    /// La última orden no se ha cumplido: la canción sigue por donde iba.
    func orderWasLost() { isLost = true }

    /// Antes de una orden que para el hilo principal hasta que el servicio conteste: espera a tener noticias suyas
    /// desde la orden anterior. Lanza `serviceInterrupted` si no contesta, y entonces la orden no se puede dar.
    func waitForService() async throws {
        await wait(for: hasBeenSaved ? Self.serviceTimeout : Self.patience) { isKnown || hasAnswered }
        try Task.checkCancellation()
        // Si no se ha visto nunca, que falte no dice nada del servicio.
        guard isKnown || hasAnswered || !hasBeenSaved else { throw PlayerError.serviceInterrupted }
    }

    private var isKnown: Bool {
        guard isSaved() else { return isBlind }
        if mayBeStale, let oldMark {
            guard mark() !== oldMark else { return false }
            (mayBeStale, self.oldMark) = (false, nil)
        }
        (hasBeenSaved, isBlind, missingSince, isLost) = (true, false, nil, false)
        // Aunque luego la borre una orden de fuera, que puede no traer otra: pausar lo que ya está en pausa.
        hasAnswered = true
        return true
    }

    private func wait(for limit: Duration, until isDone: () -> Bool) async {
        while !isDone() {
            let now = clock.now, since = missingSince ?? now
            missingSince = since
            guard now - since < limit else { return giveUp() }
            do { try await clock.sleep(for: .milliseconds(3)) } catch { return }
        }
    }

    private func giveUp() {
        // MusicKit no dice que suena hasta que le llega la posición: tendría que haberse visto.
        guard !hasBeenSaved, isPlaying() else { return }
        isBlind = true
        Metrics.event("player.positionBlind")
    }
}
