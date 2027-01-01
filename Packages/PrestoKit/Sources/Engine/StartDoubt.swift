import Foundation

/// El sistema se ha quejado de la canción que acaba de poner (`PlayerError.isTransient`), y puede que aun así suene.
///
/// Que diga «suena» no basta: cambiando de canción lo sigue diciendo unos milisegundos por la de antes. Lo que cuenta es
/// que corra el reloj de la nueva, que no puede llevar más tiempo del que hace que se pidió.
struct StartDoubt {
    /// Más que el mayor adelanto falso del reloj (ver `StartDetector`).
    static let provingTime = 0.5

    let failure: PlayerError
    let cause: any Error
    /// Cuándo se ha quejado, en segundos desde la orden.
    let since: Double
    /// Se ha callado después de quejarse: lo que suene desde entonces ya no es lo de antes.
    private(set) var wasSilent = false
    /// La última vez que ha corrido el reloj de la nueva.
    private(set) var ranAt: Double?
    /// Ha sonado de verdad: si ahora no suena, es que alguien la ha parado.
    private(set) var hasSounded = false
    private var runningSince: Double?
    private var last: Double?

    init(_ failure: PlayerError, cause: any Error, since: Double) { (self.failure, self.cause, self.since) = (failure, cause, since) }

    /// - Parameter base: por dónde tenía que empezar. También vale que empiece por el principio: ya se la llevará a su sitio.
    mutating func feed(elapsed: Double, position: Double, base: Double, isPlaying: Bool) {
        guard isPlaying else {
            (wasSilent, runningSince, last) = (true, nil, nil)
            return
        }
        defer { last = position }
        guard let last, position != last else { return }
        let isOwn = [0, base].contains { position - $0 > -0.25 && position - $0 <= elapsed + StartDetector.tolerance }
        guard position > last, isOwn else { return runningSince = nil }
        runningSince = runningSince ?? elapsed
        ranAt = elapsed
        if wasSilent || elapsed - runningSince! > Self.provingTime { hasSounded = true }
    }

    /// Lleva ese rato sin dar señales de que vaya a sonar.
    func isSettled(at elapsed: Double, after wait: Double) -> Bool { !hasSounded && elapsed - max(since, ranAt ?? since) >= wait }
}
