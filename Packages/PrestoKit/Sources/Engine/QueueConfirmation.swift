/// Si las entradas que enseña el sistema son ya las del servicio. Cambiar la cola apoyándose en una que no tiene lo cierra.
///
/// No lo son las que hace Presto, que el servicio devuelve con otro identificador al aceptarlas, ni las de colas anteriores,
/// que se pueden seguir viendo un momento, ni las quitadas.
struct QueueConfirmation {
    /// Con la misma cola puesta dos veces, el servicio se queda con la primera, y sus entradas vuelven con el identificador
    /// que ya tenían (visto en su registro). Pasado este rato ya no queda nada por llegar de antes.
    static let resendTime = Duration.seconds(3)

    private var unconfirmed: Set<String> = []
    /// Las que tenía la misma cola la primera vez.
    private var resent: Set<String> = []
    private var setAt: ContinuousClock.Instant?
    /// Lo último que se ha puesto, si no se ha retocado después.
    private var last: (tracks: [PlayableTrack], index: Int)?

    /// - Parameters:
    ///   - old: las entradas que enseña el sistema antes de ponerla.
    ///   - new: las que ha hecho Presto.
    mutating func set(_ tracks: [PlayableTrack], startingAt index: Int, old: [String], new: [String], at now: ContinuousClock.Instant) {
        // Con la anterior confirmada, lo de antes de ella ya no puede volver.
        if isConfirmed(old, at: now) { unconfirmed = [] }
        let isSame = last.map { $0.tracks == tracks && $0.index == index } ?? false
        // Las que hizo Presto para la primera siguen sin valer.
        resent = isSame ? resent.union(old.filter { !unconfirmed.contains($0) }) : []
        unconfirmed.formUnion(old + new)
        (last, setAt) = ((tracks, index), now)
    }

    mutating func edit(removed: [String], added: [String]) {
        unconfirmed.formUnion(removed + added)
        resent.subtract(removed)
        last = nil
    }

    func isConfirmed(_ entries: [String], at now: ContinuousClock.Instant) -> Bool {
        let trustsResent = setAt.map { now - $0 >= Self.resendTime } ?? false
        return entries.allSatisfy { !unconfirmed.contains($0) || trustsResent && resent.contains($0) }
    }
}
