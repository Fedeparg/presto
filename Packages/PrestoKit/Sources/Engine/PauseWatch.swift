/// Se ha pausado con una orden de sonar sin volver. No se puede parar: cuando la canción cargue, sonará. Y hasta entonces
/// el sistema puede seguir diciendo que suena, por la de antes. Ni lo uno ni lo otro es que hayan reproducido desde fuera.
///
/// La orden se calla al volver, así que hay que distinguir lo que suena por ella de lo que se pide con las teclas, los
/// auriculares o el Centro de Control: la orden vuelve a la vez que empieza a sonar, y lo de fuera sigue ahí después.
public struct PauseWatch {
    /// Lo que puede haber entre que el sistema dice que suena y que vuelve la orden, o surte efecto callarla.
    public static let ownTime = Duration.milliseconds(300)

    /// Cuándo se ha callado por última vez.
    let since: ContinuousClock.Instant
    /// Ha dicho que no suena: si lo dice después, ya no es por la canción de antes.
    private var wasSilent: Bool
    private var soundsSince: ContinuousClock.Instant?

    init(since: ContinuousClock.Instant, isPlaying: Bool) { (self.since, wasSilent) = (since, !isPlaying) }

    enum Answer: Equatable {
        /// Lo que dice el sistema vale.
        case believe
        /// Todavía no. Con el tiempo que falta, o hasta que vuelva la orden.
        case wait(Duration?)
    }

    /// - Parameter isPending: queda alguna orden sin volver.
    mutating func feed(isPlaying: Bool, isPending: Bool, now: ContinuousClock.Instant) -> Answer {
        guard isPlaying else {
            (wasSilent, soundsSince) = (true, nil)
            return .believe
        }
        guard wasSilent else {
            if isPending { return .wait(nil) }
            return now - since < PlayerEngine.silenceTime ? .wait(PlayerEngine.silenceTime - (now - since)) : .believe
        }
        let start = soundsSince ?? now
        soundsSince = start
        return now - start < Self.ownTime ? .wait(Self.ownTime - (now - start)) : .believe
    }

    /// Ya no puede sonar nada por su cuenta.
    func isOver(isPending: Bool, now: ContinuousClock.Instant) -> Bool { !isPending && now - since >= PlayerEngine.silenceTime }
}
