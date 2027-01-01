/// El reloj de la canción pedida. El de la anterior, que el sistema puede seguir dando un momento, no cuenta: el de la
/// nueva no puede llevar más tiempo del que hace que se pidió.
struct OwnClock {
    /// Más que el mayor adelanto falso del reloj (ver `StartDetector`): si corre este rato seguido, suena.
    static let provingTime = 0.5

    /// La última vez que ha corrido, en segundos desde la orden.
    private(set) var ranAt: Double?
    private var runningSince: Double?
    private var last: Double?

    var isRunning: Bool { runningSince != nil }
    /// Lo que lleva corriendo seguido.
    var runTime: Double { if let runningSince, let ranAt { ranAt - runningSince } else { 0 } }

    /// - Parameter base: por dónde tenía que empezar. También vale que empiece por el principio: ya se la llevará a su sitio.
    mutating func feed(elapsed: Double, position: Double, base: Double) {
        defer { last = position }
        guard let last, position != last else { return }
        let isOwn = [0, base].contains { position - $0 > -0.25 && position - $0 <= elapsed + StartDetector.tolerance }
        guard position > last, isOwn else { return runningSince = nil }
        runningSince = runningSince ?? elapsed
        ranAt = elapsed
    }

    /// Ya no suena nada.
    mutating func stop() { (runningSince, last) = (nil, nil) }
}

/// El sistema se ha quejado de la canción que acaba de poner (`PlayerError.isTransient`), y puede que aun así suene.
///
/// Que diga «suena» no basta: cambiando de canción lo sigue diciendo unos milisegundos por la de antes. Cuenta el reloj de
/// la nueva (`OwnClock`).
struct StartDoubt {
    let failure: PlayerError
    let cause: any Error
    /// Cuándo se ha quejado, en segundos desde la orden.
    let since: Double
    /// Se ha callado después de quejarse: lo que suene desde entonces ya no es lo de antes.
    private(set) var wasSilent = false
    private(set) var song = OwnClock()
    /// Ha sonado de verdad: si ahora no suena, es que alguien la ha parado.
    private(set) var hasSounded = false

    init(_ failure: PlayerError, cause: any Error, since: Double) { (self.failure, self.cause, self.since) = (failure, cause, since) }

    mutating func feed(elapsed: Double, position: Double, base: Double, isPlaying: Bool) {
        guard isPlaying else {
            wasSilent = true
            return song.stop()
        }
        song.feed(elapsed: elapsed, position: position, base: base)
        if song.isRunning, wasSilent || song.runTime > OwnClock.provingTime { hasSounded = true }
    }

    /// Lleva ese rato sin dar señales de que vaya a sonar.
    func isSettled(at elapsed: Double, after wait: Double) -> Bool { !hasSounded && elapsed - max(since, song.ranAt ?? since) >= wait }
}
